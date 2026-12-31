import Foundation
import UIKit

// MARK: - Background execution lease

@MainActor
protocol BackgroundTaskProviding: AnyObject {
    func begin(name: String, expiration: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier
    func end(_ identifier: UIBackgroundTaskIdentifier)
}

@MainActor
final class UIKitBackgroundTaskProvider: BackgroundTaskProviding {
    static let shared = UIKitBackgroundTaskProvider()

    func begin(name: String, expiration: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        UIApplication.shared.beginBackgroundTask(withName: name) {
            if Thread.isMainThread {
                MainActor.assumeIsolated { expiration() }
            } else {
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { expiration() }
                }
            }
        }
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// Idempotent background-time assertion. Always ends exactly once on completion or expiration.
@MainActor
public final class BackgroundTaskLease {
    private let name: String
    private let provider: BackgroundTaskProviding
    private var identifier: UIBackgroundTaskIdentifier = .invalid
    private var generation = 0
    var onExpiration: (@MainActor () -> Void)?

    public convenience init(name: String, beginImmediately: Bool = true) {
        self.init(name: name, provider: UIKitBackgroundTaskProvider.shared, beginImmediately: beginImmediately)
    }

    init(name: String, provider: BackgroundTaskProviding, beginImmediately: Bool = true) {
        self.name = name
        self.provider = provider
        if beginImmediately { begin() }
    }

    public var isActive: Bool { identifier != .invalid }

    public func begin() {
        guard identifier == .invalid else { return }
        generation += 1
        let current = generation
        identifier = provider.begin(name: name) { [weak self] in
            guard let self, self.generation == current else { return }
            self.onExpiration?()
            self.end()
        }
    }

    public func end() {
        generation += 1
        let current = identifier
        identifier = .invalid
        if current != .invalid {
            provider.end(current)
        }
    }
}

// MARK: - Foreground gate for Metal inference

/// Prevents llama.cpp from submitting Metal work while iOS has the app in the background.
/// Each GPU operation is registered atomically, so entering the background can wait for
/// the currently running operation to finish before the lifecycle callback returns.
final class LLMForegroundGate: @unchecked Sendable {
    static let shared = LLMForegroundGate(allowed: true)

    private let condition = NSCondition()
    private var allowed: Bool
    private var activeOperations = 0
    private var observers: [NSObjectProtocol] = []

    init(allowed: Bool = true) {
        self.allowed = allowed
    }

    deinit {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    var isAllowed: Bool {
        condition.lock()
        defer { condition.unlock() }
        return allowed
    }

    func allow() {
        condition.lock()
        allowed = true
        condition.broadcast()
        condition.unlock()
    }

    /// Closes the gate and waits a bounded time for in-flight GPU work to complete.
    @discardableResult
    func suspend(waitTimeout: TimeInterval = 0) -> Bool {
        condition.lock()
        defer { condition.unlock() }
        allowed = false
        if activeOperations == 0 { return true }
        let deadline = Date().addingTimeInterval(waitTimeout)
        while activeOperations > 0 {
            if !condition.wait(until: deadline) { break }
        }
        return activeOperations == 0
    }

    func perform<T>(_ operation: () throws -> T) throws -> T {
        condition.lock()
        guard allowed else {
            condition.unlock()
            throw LocalLLMError.suspendedForBackground
        }
        activeOperations += 1
        condition.unlock()

        defer {
            condition.lock()
            activeOperations -= 1
            condition.broadcast()
            condition.unlock()
        }
        return try operation()
    }

    func waitUntilAllowed(onDeferred: @MainActor () -> Void = {}) async throws {
        var deferred = false
        while true {
            try Task.checkCancellation()
            if isAllowed { return }
            if !deferred {
                deferred = true
                await onDeferred()
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    @MainActor
    func observeApplicationLifecycle(center: NotificationCenter = .default) {
        guard observers.isEmpty else { return }
        allowedInitiallyFromApplication()

        // queue: nil delivers synchronously on the posting thread (main thread for UIKit lifecycle),
        // so the gate is closed before the app finishes transitioning to the background.
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: nil) { [weak self] _ in
            // Stop submitting new work as early as possible, before the background transition.
            self?.suspend(waitTimeout: 0)
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil) { [weak self] _ in
            self?.suspend(waitTimeout: 2.0)
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: nil) { [weak self] _ in
            self?.allow()
        })
    }

    @MainActor
    private func allowedInitiallyFromApplication() {
        if UIApplication.shared.applicationState == .background {
            suspend()
        } else {
            allow()
        }
    }

    @MainActor
    func synchronizeWithApplication() {
        if UIApplication.shared.applicationState == .background {
            suspend()
        } else if UIApplication.shared.applicationState == .active {
            allow()
        }
    }
}

// MARK: - Recording state

public enum AudioCaptureState: Equatable, Sendable {
    case idle
    case recording
    case interrupted
    case recovering
}

public enum AudioCaptureEvent: Equatable, Sendable {
    case started
    case stopped
    case interruptionBegan
    case interruptionEnded(shouldResume: Bool)
    case routeChanged
    case engineConfigurationChanged
    case mediaServicesLost
    case mediaServicesReset
    case becameActive
}

public enum AudioCaptureAction: Equatable, Sendable {
    case none
    case pause
    case restart
    case checkEngine
    case recreateEngine
}

/// Pure state machine. Only an explicit user stop ends an active recording session.
public struct AudioCaptureStateMachine: Equatable, Sendable {
    public private(set) var state: AudioCaptureState = .idle

    public init() {}

    public var wantsRecording: Bool { state != .idle }

    @discardableResult
    public mutating func handle(_ event: AudioCaptureEvent) -> AudioCaptureAction {
        switch event {
        case .started:
            state = .recording
            return .none
        case .stopped:
            state = .idle
            return .none
        default:
            break
        }
        guard wantsRecording else { return .none }

        switch event {
        case .interruptionBegan:
            state = .interrupted
            return .pause
        case .interruptionEnded:
            // The user has an ongoing recording, so resume even if iOS omits shouldResume.
            state = .recovering
            return .restart
        case .routeChanged, .engineConfigurationChanged:
            if state == .interrupted { return .none }
            return .checkEngine
        case .mediaServicesLost:
            state = .recovering
            return .pause
        case .mediaServicesReset:
            state = .recovering
            return .recreateEngine
        case .becameActive:
            // iOS does not always deliver an interruption-ended notification.
            return .checkEngine
        case .started, .stopped:
            return .none
        }
    }

    public mutating func markRecording() {
        if wantsRecording { state = .recording }
    }

    public mutating func markRecovering() {
        if wantsRecording { state = .recovering }
    }
}

/// Monotonic recording clock that excludes time spent paused by interruptions.
public struct RecordingClock: Equatable, Sendable {
    private var accumulated: TimeInterval = 0
    private var runningSince: TimeInterval?

    public init() {}

    public func elapsed(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> TimeInterval {
        accumulated + (runningSince.map { max(0, now - $0) } ?? 0)
    }

    public mutating func resume(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        if runningSince == nil { runningSince = now }
    }

    public mutating func pause(at now: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard runningSince != nil else { return }
        accumulated = elapsed(at: now)
        runningSince = nil
    }
}
