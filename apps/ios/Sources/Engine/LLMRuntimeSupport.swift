import Foundation
import Darwin
import os

// MARK: - Runtime tuning

/// Tunable limits that keep on-device llama.cpp inference from starving the UI.
public enum LLMRuntimeConfig {
    /// Upper bound for the llama.cpp context. Correction chunks (~550 chars) and the clipped
    /// summary input (<= 2200 chars) plus prompts fit comfortably; larger contexts only grow the KV cache.
    public static let maxContextSize: UInt32 = 3072
    /// Logical prefill batch. Smaller batches shorten each GPU submission so CoreAnimation can interleave.
    public static let batchSize: UInt32 = 256
    /// Physical micro-batch.
    public static let microBatchSize: UInt32 = 128
    /// Prefill is submitted in slices no larger than this, checking cancellation between slices.
    public static let prefillSliceTokens: Int = 128
    /// Yield the CPU briefly every N generated tokens.
    public static let yieldEveryTokens: Int = 4
    /// Minimum spacing between streaming UI updates pushed to the main actor.
    public static let uiUpdateInterval: TimeInterval = 0.35

    /// Threads handed to llama.cpp. Always leaves at least two cores (or half the cores on tiny devices)
    /// for the main thread and the system compositor, and never uses more than 4.
    public static func recommendedThreadCount(processorCount: Int) -> Int {
        let cores = max(1, processorCount)
        let reserved = cores >= 3 ? 2 : (cores == 2 ? 1 : 0)
        let available = max(1, cores - reserved)
        return max(1, min(4, available))
    }

    /// Clamps a requested context size into a mobile-safe range.
    public static func resolvedContextSize(requested: UInt32) -> UInt32 {
        if requested == 0 { return maxContextSize }
        return min(max(requested, 512), maxContextSize)
    }
}

// MARK: - Dedicated inference queue

/// Serial, low-priority queue that owns every synchronous llama.cpp call.
/// Running these on the Swift cooperative thread pool would block the limited pool threads and starve UI work.
public enum LLMInferenceQueue {
    public static let queue = DispatchQueue(
        label: "com.doctoroyy.tinyscribe.llm",
        qos: .utility
    )

    private static let queueKey = DispatchSpecificKey<UInt8>()
    private static let registerOnce: Void = {
        queue.setSpecific(key: queueKey, value: 1)
    }()

    public static var isCurrent: Bool {
        _ = registerOnce
        return DispatchQueue.getSpecific(key: queueKey) != nil
    }

    /// Runs `body` on the inference queue and suspends the caller (without blocking any thread) until it finishes.
    public static func run<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        _ = registerOnce
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            queue.async {
                // Keep llama.cpp worker threads at utility priority as well.
                pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0)
                do {
                    continuation.resume(returning: try body())
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}

// MARK: - Cancellation

/// Thread-safe cancellation flag shared between Swift tasks and the llama.cpp inference loop.
public final class LLMCancellationToken: @unchecked Sendable {
    private let cancelled = OSAllocatedUnfairLock<Bool>(initialState: false)

    public init() {}

    public var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    public func cancel() {
        cancelled.withLock { $0 = true }
    }

    public func reset() {
        cancelled.withLock { $0 = false }
    }

    public func checkCancellation() throws {
        if isCancelled { throw CancellationError() }
    }
}

/// Cooperative loop used by the decode path (and by tests) that stops promptly once the token is cancelled.
public enum LLMCancellableLoop {
    /// Executes `step` up to `iterations` times. Returns the number of completed steps.
    /// Throws `CancellationError` as soon as the token is cancelled or the surrounding task is cancelled.
    @discardableResult
    public static func run(
        iterations: Int,
        token: LLMCancellationToken,
        checkTaskCancellation: Bool = true,
        step: (Int) throws -> Void
    ) throws -> Int {
        var completed = 0
        for index in 0..<max(0, iterations) {
            try token.checkCancellation()
            if checkTaskCancellation { try Task.checkCancellation() }
            try step(index)
            completed += 1
        }
        try token.checkCancellation()
        return completed
    }
}

// MARK: - UI update throttling

/// Coalesces high-frequency progress callbacks so the main actor receives at most one update per interval.
public final class LLMProgressThrottle: @unchecked Sendable {
    private struct State {
        var lastEmission: TimeInterval?
        var suppressed = 0
    }

    public let minimumInterval: TimeInterval
    private let state = OSAllocatedUnfairLock<State>(initialState: State())
    private let clock: @Sendable () -> TimeInterval

    public init(
        minimumInterval: TimeInterval = LLMRuntimeConfig.uiUpdateInterval,
        clock: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.minimumInterval = max(0, minimumInterval)
        self.clock = clock
    }

    /// Returns true when the caller should forward this update to the UI.
    /// `force` (completion, failure, cancellation, chunk boundaries) always returns true.
    public func shouldEmit(force: Bool = false) -> Bool {
        let now = clock()
        return state.withLock { s in
            if force {
                s.lastEmission = now
                s.suppressed = 0
                return true
            }
            if let last = s.lastEmission, now - last < minimumInterval {
                s.suppressed += 1
                return false
            }
            s.lastEmission = now
            s.suppressed = 0
            return true
        }
    }

    public var suppressedCount: Int {
        state.withLock { $0.suppressed }
    }
}

/// Guards streaming preview updates so a late, throttled update can never overwrite the final result.
public final class LLMPreviewSession: @unchecked Sendable {
    private let open = OSAllocatedUnfairLock<Bool>(initialState: true)
    public let throttle: LLMProgressThrottle

    public init(throttle: LLMProgressThrottle = LLMProgressThrottle()) {
        self.throttle = throttle
    }

    public var isOpen: Bool { open.withLock { $0 } }

    /// Call on the main actor once the final result (or failure) has been applied.
    public func close() {
        open.withLock { $0 = false }
    }

    /// True if a streaming update should be published now.
    public func shouldPublishStreamingUpdate() -> Bool {
        isOpen && throttle.shouldEmit()
    }
}
