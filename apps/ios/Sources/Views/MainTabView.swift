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

    @State private var hideFloatingDock = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $selectedTab) {
                LibraryView(
                    transcriptStore: transcriptStore,
                    modelManager: modelManager,
                    correctionService: correctionService,
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager,
                    openModelsTab: { selectedTab = .models },
                    openRecordTab: { selectedTab = .record },
                    openImportTab: { selectedTab = .importFile }
                )
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.library)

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
                .toolbar(.hidden, for: .tabBar)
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
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.importFile)

                ModelsView(
                    modelManager: modelManager,
                    correctionService: correctionService,
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager
                )
                .toolbar(.hidden, for: .tabBar)
                .tag(AppTab.models)
            }
            .onPreferenceChange(TSHideDockPreferenceKey.self) { hidden in
                withAnimation(.easeInOut(duration: 0.2)) {
                    hideFloatingDock = hidden
                }
            }

            if !hideFloatingDock {
                floatingDock
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea(.keyboard, edges: .bottom)
    }

    private var floatingDock: some View {
        HStack(spacing: 4) {
            dockItem(tab: .library, title: "记录", icon: "text.alignleft")
            dockItem(tab: .importFile, title: "导入", icon: "square.and.arrow.down")

            Button {
                TSHaptics.impact(.medium)
                withAnimation(.spring(response: 0.32, dampingFraction: 0.8)) {
                    selectedTab = .record
                }
            } label: {
                ZStack {
                    Circle()
                        .fill(TSTheme.recordGradient)
                        .frame(width: 54, height: 54)
                        .shadow(color: TSTheme.recordRed.opacity(selectedTab == .record ? 0.50 : 0.32), radius: 12, x: 0, y: 5)
                    Image(systemName: selectedTab == .record ? "waveform" : "mic.fill")
                        .font(.system(size: 21, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .offset(y: -8)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("实时录制")
            .padding(.horizontal, 6)

            dockItem(tab: .models, title: "设置", icon: "cpu")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.12) : TSTheme.border,
                            lineWidth: 0.9
                        )
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0.45 : 0.10),
                    radius: 18,
                    x: 0,
                    y: 8
                )
        )
        .padding(.horizontal, 24)
        .padding(.bottom, 8)
    }

    private func dockItem(tab: AppTab, title: String, icon: String) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            TSHaptics.impact(.light)
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedTab = tab
            }
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                Text(title)
                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
            }
            .foregroundStyle(isSelected ? TSTheme.aiIndigo : TSTheme.inkSecondary)
            .frame(width: 62, height: 42)
            .background(
                Group {
                    if isSelected {
                        Capsule(style: .continuous)
                            .fill(TSTheme.aiIndigo.opacity(0.12))
                    }
                }
            )
        }
        .buttonStyle(.plain)
    }
}
