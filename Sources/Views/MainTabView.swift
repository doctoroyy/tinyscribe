import SwiftUI

struct MainTabView: View {
    let engine: TinyASREngine
    let modelManager: ModelManager
    let transcriptStore: TranscriptStore
    @Binding var selectedTab: AppTab

    var body: some View {
        TabView(selection: $selectedTab) {
            RecordView(
                engine: engine,
                modelManager: modelManager,
                transcriptStore: transcriptStore,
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
                openModelsTab: { selectedTab = .models }
            )
            .tabItem {
                Label("文件导入", systemImage: "doc.badge.plus")
            }
            .tag(AppTab.importFile)

            LibraryView(transcriptStore: transcriptStore)
                .tabItem {
                    Label("转录记录", systemImage: "text.alignleft")
                }
                .tag(AppTab.library)

            ModelsView(modelManager: modelManager)
                .tabItem {
                    Label("模型与设置", systemImage: "cpu")
                }
                .tag(AppTab.models)
        }
    }
}
