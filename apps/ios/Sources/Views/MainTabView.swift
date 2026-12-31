import SwiftUI

struct MainTabView: View {
    let engine: TinyASREngine
    let modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    let actionBus: AppActionBus
    @Binding var selectedTab: AppTab

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                actionBus: actionBus,
                openModelsTab: { selectedTab = .models }
            )
            .tabItem {
                Label("实时录制", systemImage: "mic.fill")
            }
            .tag(AppTab.record)

            ImportView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                actionBus: actionBus,
                openModelsTab: { selectedTab = .models }
            )
            .tabItem {
                Label("文件导入", systemImage: "doc.badge.plus")
            }
            .tag(AppTab.importFile)

            LibraryView(
                transcriptStore: transcriptStore,
                modelManager: modelManager,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                openModelsTab: { selectedTab = .models }
            )
            .tabItem {
                Label("转录记录", systemImage: "text.alignleft")
            }
            .tag(AppTab.library)

            ModelsView(
                modelManager: modelManager,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager
            )
            .tabItem {
                Label("模型与设置", systemImage: "cpu")
            }
            .tag(AppTab.models)
        }
    }
}
