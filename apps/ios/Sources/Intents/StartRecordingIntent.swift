import AppIntents
import Foundation
import Observation

@MainActor
@Observable
public final class AppActionBus {
    public static let shared = AppActionBus()

    public var pendingStartRecordingToken: UUID?
    public var pendingImportURLs: [URL] = []

    private init() {}

    public func triggerStartRecording() {
        pendingStartRecordingToken = UUID()
    }

    public func consumeStartRecordingToken(_ token: UUID) {
        if pendingStartRecordingToken == token {
            pendingStartRecordingToken = nil
        }
    }

    public func enqueueIncomingFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pendingImportURLs.append(contentsOf: urls)
    }

    public func drainIncomingFiles() -> [URL] {
        let items = pendingImportURLs
        pendingImportURLs.removeAll()
        return items
    }
}

public struct StartRecordingIntent: AppIntent {
    public static var title: LocalizedStringResource = "开始语音转写"
    public static var description = IntentDescription("立即打开声记 TinyScribe 并开始端侧离线实时语音转录。")
    public static var openAppWhenRun: Bool = true

    public init() {}

    public func perform() async throws -> some IntentResult {
        await MainActor.run {
            AppActionBus.shared.triggerStartRecording()
        }
        return .result()
    }
}

public struct TinyScribeAppShortcuts: AppShortcutsProvider {
    public static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartRecordingIntent(),
            phrases: [
                "用 \(.applicationName) 开始语音转写",
                "用 \(.applicationName) 录音",
                "Start voice transcription in \(.applicationName)"
            ],
            shortTitle: "开始语音转写",
            systemImageName: "mic.fill"
        )
    }
}
