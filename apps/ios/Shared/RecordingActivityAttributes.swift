import ActivityKit
import Foundation

public struct RecordingActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        public var isPaused: Bool
        public var elapsedSeconds: Double
        public var timerStartDate: Date

        public init(isPaused: Bool, elapsedSeconds: Double, now: Date = Date()) {
            let elapsed = elapsedSeconds.isFinite ? max(0, elapsedSeconds) : 0
            self.isPaused = isPaused
            self.elapsedSeconds = elapsed
            self.timerStartDate = now.addingTimeInterval(-elapsed)
        }

        public var statusText: String {
            isPaused ? "已暂停" : "录音中"
        }

        public var formattedElapsed: String {
            let total = Int(elapsedSeconds)
            let hours = total / 3600
            let minutes = (total % 3600) / 60
            let seconds = total % 60
            if hours > 0 {
                return String(format: "%d:%02d:%02d", hours, minutes, seconds)
            }
            return String(format: "%02d:%02d", minutes, seconds)
        }
    }

    public var sessionID: String

    public init(sessionID: String = UUID().uuidString) {
        self.sessionID = sessionID
    }

    public static let recordingURL = URL(string: "tinyscribe://recording")!

    public static func isRecordingURL(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "tinyscribe" && url.host?.lowercased() == "recording"
    }
}
