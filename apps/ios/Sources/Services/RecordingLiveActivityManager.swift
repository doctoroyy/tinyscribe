import ActivityKit
import Foundation

@MainActor
final class RecordingLiveActivityManager {
    static let shared = RecordingLiveActivityManager()

    private var current: Activity<RecordingActivityAttributes>?
    private var lastState: RecordingActivityAttributes.ContentState?
    private var queue: Task<Void, Never>?

    private init() {}

    func start(elapsed: Double = 0) {
        let state = RecordingActivityAttributes.ContentState(isPaused: false, elapsedSeconds: elapsed)
        lastState = state
        enqueue { [weak self] in
            guard let self else { return }
            await self.endAll()
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            do {
                self.current = try Activity.request(
                    attributes: RecordingActivityAttributes(),
                    content: ActivityContent(state: state, staleDate: nil),
                    pushType: nil
                )
            } catch {
                // Recording continues even if the system cannot start a Live Activity.
                self.current = nil
            }
        }
    }

    func update(isPaused: Bool, elapsed: Double) {
        if let lastState, lastState.isPaused == isPaused { return }
        guard lastState != nil else { return }
        let state = RecordingActivityAttributes.ContentState(isPaused: isPaused, elapsedSeconds: elapsed)
        lastState = state
        enqueue { [weak self] in
            guard let self, let activity = self.current else { return }
            await activity.update(ActivityContent(state: state, staleDate: nil))
        }
    }

    func end() {
        lastState = nil
        enqueue { [weak self] in
            await self?.endAll()
        }
    }

    private func endAll() async {
        for activity in Activity<RecordingActivityAttributes>.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
        current = nil
    }

    private func enqueue(_ operation: @escaping @MainActor () async -> Void) {
        let previous = queue
        queue = Task { @MainActor in
            await previous?.value
            await operation()
        }
    }
}
