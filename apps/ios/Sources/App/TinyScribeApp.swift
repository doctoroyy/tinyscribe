import SwiftUI

@main
struct TinyScribeApp: App {
    @State private var modelManager = ModelManager()
    @State private var transcriptStore = TranscriptStore()
    @State private var correctionService = TranscriptCorrectionService()
    @State private var selectedTab: AppTab = .record
    private let engine = TinyASREngine()

    var body: some Scene {
        WindowGroup {
            MainTabView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
                correctionService: correctionService,
                selectedTab: $selectedTab
            )
        }
    }
}

enum AppTab: Hashable {
    case record
    case importFile
    case library
    case models
}
