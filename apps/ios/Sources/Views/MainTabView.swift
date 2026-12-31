import SwiftUI

/// 单主屏容器。保留 `MainTabView` 类型名以兼容既有引用，
/// 内部不再有 Tab 和自定义悬浮 Dock：首页就是「记录」，
/// 录音台以全屏呈现，导入与设置以 Sheet 呈现。
struct MainTabView: View {
    let engine: TinyASREngine
    let modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    let actionBus: AppActionBus
    /// 兼容保留：外部入口（快捷指令、Live Activity、Open-In）通过它发出请求，处理后回到 .library。
    @Binding var selectedTab: AppTab

    @State private var recordingSession: RecordingSessionController
    @State private var importSession: ImportSessionController
    @State private var path: [UUID] = []
    @State private var showImport = false
    @State private var showSettings = false
    @State private var pendingDetailAfterStage: UUID?
    @Environment(\.scenePhase) private var scenePhase

    init(
        engine: TinyASREngine,
        modelManager: ModelManager,
        transcriptStore: TranscriptStore,
        correctionService: TranscriptCorrectionService,
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager,
        actionBus: AppActionBus,
        selectedTab: Binding<AppTab>
    ) {
        self.engine = engine
        self.modelManager = modelManager
        self.transcriptStore = transcriptStore
        self.correctionService = correctionService
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
        self.actionBus = actionBus
        self._selectedTab = selectedTab
        self._recordingSession = State(initialValue: RecordingSessionController(
            engine: engine,
            modelManager: modelManager,
            transcriptStore: transcriptStore,
            correctionService: correctionService,
            vocabularyStore: vocabularyStore,
            promptStore: promptStore,
            entitlementManager: entitlementManager
        ))
        self._importSession = State(initialValue: ImportSessionController(
            engine: engine,
            modelManager: modelManager,
            transcriptStore: transcriptStore,
            correctionService: correctionService,
            vocabularyStore: vocabularyStore,
            promptStore: promptStore,
            entitlementManager: entitlementManager,
            actionBus: actionBus
        ))
    }

    var body: some View {
        LibraryView(
            transcriptStore: transcriptStore,
            modelManager: modelManager,
            correctionService: correctionService,
            vocabularyStore: vocabularyStore,
            promptStore: promptStore,
            entitlementManager: entitlementManager,
            recordingSession: recordingSession,
            importSession: importSession,
            path: $path,
            openImport: { presentImport() },
            openSettings: { presentSettings() }
        )
        .tint(TSTheme.aiIndigo)
        .fullScreenCover(isPresented: stageBinding, onDismiss: handleStageDismissed) {
            RecordView(
                session: recordingSession,
                modelManager: modelManager,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                openModels: { presentSettings() }
            )
        }
        .sheet(isPresented: $showImport) {
            ImportView(
                session: importSession,
                openModels: { presentSettings() }
            )
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showSettings) {
            ModelsView(
                modelManager: modelManager,
                correctionService: correctionService,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager
            )
            .presentationDragIndicator(.visible)
        }
        .alert("需要离线语音模型", isPresented: Binding(
            get: { recordingSession.missingModelPrompt },
            set: { recordingSession.missingModelPrompt = $0 }
        )) {
            Button("去下载") { presentSettings() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("当前语言的语音模型尚未下载，请先在「设置」中下载后再录音。")
        }
        .alert("提示", isPresented: Binding(
            get: { recordingSession.errorMessage != nil && !recordingSession.isStagePresented },
            set: { if !$0 { recordingSession.errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(recordingSession.errorMessage ?? "")
        }
        .alert("提示", isPresented: Binding(
            get: { recordingSession.noticeMessage != nil },
            set: { if !$0 { recordingSession.noticeMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(recordingSession.noticeMessage ?? "")
        }
        .alert("导入提示", isPresented: Binding(
            get: { importSession.errorMessage != nil && !importSession.isSheetPresented },
            set: { if !$0 { importSession.errorMessage = nil } }
        )) {
            Button("确定", role: .cancel) {}
        } message: {
            Text(importSession.errorMessage ?? "")
        }
        .onChange(of: recordingSession.outcomeSerial) { _, _ in
            handleRecordingOutcome()
        }
        .onChange(of: importSession.finishSerial) { _, _ in
            handleImportFinished()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                recordingSession.handleSceneBecameActive()
            }
        }
        // 外部入口
        .onAppear {
            handleSelectedTabRequest()
            consumeStartRecordingIfNeeded()
            consumeIncomingImportsIfNeeded()
        }
        .onChange(of: selectedTab) { _, _ in
            handleSelectedTabRequest()
        }
        .onChange(of: actionBus.pendingStartRecordingToken) { _, _ in
            consumeStartRecordingIfNeeded()
        }
        .onChange(of: actionBus.pendingImportURLs) { _, _ in
            consumeIncomingImportsIfNeeded()
        }
    }

    private var stageBinding: Binding<Bool> {
        Binding(
            get: { recordingSession.isStagePresented },
            set: { recordingSession.isStagePresented = $0 }
        )
    }

    // MARK: - Presentation

    private func presentImport() {
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showSettings = false
        showImport = true
    }

    private func presentSettings() {
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showImport = false
        showSettings = true
    }

    // MARK: - Recording results

    private func handleRecordingOutcome() {
        guard let outcome = recordingSession.consumeOutcome() else { return }
        switch outcome {
        case .saved(let id):
            // 等全屏录音台关闭动画结束后再 push，避免转场冲突。
            pendingDetailAfterStage = id
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 450_000_000)
                if pendingDetailAfterStage == id {
                    pendingDetailAfterStage = nil
                    openDetail(id)
                }
            }
        case .tooShort, .discarded:
            break
        }
    }

    private func handleStageDismissed() {
        if let id = pendingDetailAfterStage {
            pendingDetailAfterStage = nil
            openDetail(id)
        }
    }

    private func openDetail(_ id: UUID) {
        showImport = false
        showSettings = false
        if path.last == id { return }
        path = [id]
    }

    // MARK: - Import results

    private func handleImportFinished() {
        let completed = importSession.completedRecords
        guard !importSession.lastFinishCancelled || !completed.isEmpty else { return }
        guard importSession.isSheetPresented else { return }
        if completed.count == 1, importSession.batchTotal <= 1 {
            showImport = false
            let id = completed[0].id
            // 等 Sheet 关闭动画结束后再 push。
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 350_000_000)
                openDetail(id)
            }
        } else if !completed.isEmpty {
            showImport = false
            path = []
        }
    }

    // MARK: - External entries

    private func handleSelectedTabRequest() {
        switch selectedTab {
        case .library:
            return
        case .record:
            recordingSession.expandIfActive()
        case .importFile:
            presentImport()
        case .models:
            presentSettings()
        }
        selectedTab = .library
    }

    /// 快捷指令 / 操作按钮 / Siri：立即开始录音并弹出录音台。
    private func consumeStartRecordingIfNeeded() {
        guard let token = actionBus.pendingStartRecordingToken else { return }
        actionBus.consumeStartRecordingToken(token)
        showImport = false
        showSettings = false
        recordingSession.startOrExpand()
    }

    /// Open-In / 分享文件：弹出导入 Sheet 并开始队列。
    private func consumeIncomingImportsIfNeeded() {
        guard !actionBus.pendingImportURLs.isEmpty else { return }
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showSettings = false
        showImport = true
        // Sheet 出现时 ImportView 会 drain；若 Sheet 已经打开，onChange 也会处理。
        if importSession.isSheetPresented {
            importSession.consumeIncomingSharedFilesIfNeeded()
        }
    }
}
