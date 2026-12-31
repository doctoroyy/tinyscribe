import SwiftUI

@main
struct TinyScribeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var modelManager = ModelManager()
    @State private var transcriptStore = TranscriptStore()
    @State private var correctionService = TranscriptCorrectionService()
    @State private var selectedTab: AppTab = .record
    private let engine = TinyASREngine()

    init() {
        // Register before any view can start local-model inference.
        LLMForegroundGate.shared.observeApplicationLifecycle()
    }

    var body: some Scene {
        WindowGroup {
            MainTabView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
                correctionService: correctionService,
                selectedTab: $selectedTab
            )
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
        }
    }
}

enum AppTab: Hashable {
    case record
    case importFile
    case library
    case models
}
