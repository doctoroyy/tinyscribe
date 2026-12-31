import SwiftUI

@main
struct TinyScribeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var modelManager = ModelManager()
    @State private var transcriptStore = TranscriptStore()
    @State private var correctionService = TranscriptCorrectionService()
    @State private var vocabularyStore = CustomVocabularyStore()
    @State private var promptStore = CustomPromptStore()
    @State private var entitlementManager = EntitlementManager()
    @State private var actionBus = AppActionBus.shared
    /// 外部入口请求通道：MainTabView 处理后会重置为 .library。
    @State private var selectedTab: AppTab = .library
    private let engine = TinyASREngine()

    init() {
        // Register before any view can start local-model inference.
        LLMForegroundGate.shared.observeApplicationLifecycle()
        RecordingLiveActivityManager.shared.end()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                actionBus: actionBus,
                selectedTab: $selectedTab
            )
            .tint(TSTheme.aiIndigo)
            .onChange(of: scenePhase) { _, phase in
                // Recording is intentionally independent of scene changes.
                switch phase {
                case .active:
                    LLMForegroundGate.shared.allow()
                case .background:
                    LLMForegroundGate.shared.suspend()
                case .inactive:
                    break
                @unknown default:
                    break
                }
            }
            .onChange(of: actionBus.pendingStartRecordingToken) { _, token in
                if token != nil {
                    selectedTab = .record
                }
            }
            .onOpenURL { incomingURL in
                handleIncomingURL(incomingURL)
            }
        }
    }

    private func handleIncomingURL(_ url: URL) {
        if RecordingActivityAttributes.isRecordingURL(url) {
            // 录音中则展开录音台；已结束则停留在首页。
            selectedTab = .record
            return
        }
        guard url.isFileURL else { return }
        let didAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didAccess { url.stopAccessingSecurityScopedResource() }
        }

        let inboxDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TinyScribeInbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: inboxDir, withIntermediateDirectories: true)

        let ext = url.pathExtension.isEmpty ? "m4a" : url.pathExtension
        let baseName = url.deletingPathExtension().lastPathComponent
        let safeBase = baseName.isEmpty ? "shared-audio" : baseName
        let targetURL = inboxDir.appendingPathComponent("\(UUID().uuidString.prefix(8))-\(safeBase).\(ext)")

        do {
            if FileManager.default.fileExists(atPath: targetURL.path) {
                try FileManager.default.removeItem(at: targetURL)
            }
            try FileManager.default.copyItem(at: url, to: targetURL)
            actionBus.enqueueIncomingFiles([targetURL])
            selectedTab = .importFile
        } catch {
            // Fallback: still attempt to pass the URL directly if copying failed.
            actionBus.enqueueIncomingFiles([url])
            selectedTab = .importFile
        }
    }
}

enum AppTab: Hashable {
    case record
    case importFile
    case library
    case models
}
