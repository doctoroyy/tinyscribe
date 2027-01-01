import SwiftUI
import UniformTypeIdentifiers

/// 单主屏容器。保留 `MainTabView` 类型名以兼容既有引用，
/// 首页即「声记」记录主屏，录音台全屏呈现，文件导入一步直达系统选择器，
/// 无语音模型时就地一键准备，不踢去设置迷路。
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

    private enum ModelSetupPurpose {
        case record
        case importFile
    }

    @State private var recordingSession: RecordingSessionController
    @State private var importSession: ImportSessionController
    @State private var path: [UUID] = []
    @State private var showImportSheet = false
    @State private var importSheetAutoPicker = false
    @State private var showDirectFilePicker = false
    @State private var showImportPaywall = false
    @State private var showSettings = false
    @State private var setupSheetPurpose: ModelSetupPurpose?
    @Environment(\.scenePhase) private var scenePhase

    private let supportedImportTypes: [UTType] = [
        .audio, .movie, .mpeg4Audio, .mp3, .wav, .mpeg4Movie, .quickTimeMovie
    ]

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
            openDirectImport: { triggerDirectImport() },
            openImportSheet: { presentImportSheet(autoOpenPicker: false) },
            openSettings: { presentSettings() }
        )
        .environment(recordingSession)
        .tint(TSTheme.accent)
        .fullScreenCover(isPresented: stageBinding) {
            RecordView(
                session: recordingSession,
                modelManager: modelManager,
                vocabularyStore: vocabularyStore,
                promptStore: promptStore,
                entitlementManager: entitlementManager,
                openModels: { presentSettings() }
            )
        }
        .fileImporter(
            isPresented: $showDirectFilePicker,
            allowedContentTypes: supportedImportTypes,
            allowsMultipleSelection: true
        ) { result in
            importSession.handlePickedFiles(result)
        }
        .sheet(isPresented: $showImportSheet, onDismiss: { importSheetAutoPicker = false }) {
            ImportView(
                session: importSession,
                openModels: { presentSettings() },
                autoOpenPickerOnAppear: importSheetAutoPicker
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
        .sheet(isPresented: quickSetupBinding) {
            QuickModelSetupSheet(
                modelManager: modelManager,
                actionTitle: setupSheetPurpose == .importFile ? "一键准备并选择文件" : "一键准备并开始录音",
                onReady: {
                    let purpose = setupSheetPurpose
                    setupSheetPurpose = nil
                    recordingSession.missingModelPrompt = false
                    switch purpose {
                    case .record, .none:
                        recordingSession.startOrExpand()
                    case .importFile:
                        showDirectFilePicker = true
                    }
                },
                onOpenSettings: {
                    setupSheetPurpose = nil
                    recordingSession.missingModelPrompt = false
                    presentSettings()
                }
            )
            .presentationDetents([.medium])
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showImportPaywall) {
            PaywallView(
                entitlementManager: entitlementManager,
                highlightFeature: importSession.paywallFeature
            )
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
        .onChange(of: recordingSession.missingModelPrompt) { _, missing in
            if missing {
                setupSheetPurpose = .record
            }
        }
        .onChange(of: importSession.paywallFeature) { _, feature in
            if feature != nil && !importSession.isSheetPresented {
                showImportPaywall = true
            }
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

    private var quickSetupBinding: Binding<Bool> {
        Binding(
            get: { setupSheetPurpose != nil },
            set: { presented in
                if !presented {
                    setupSheetPurpose = nil
                    recordingSession.missingModelPrompt = false
                }
            }
        )
    }

    // MARK: - Presentation

    /// 首页左侧「导入」一键直达：有模型且空闲时直接弹出系统文件选择器，无模型时就地准备，导入中则查看进度。
    private func triggerDirectImport() {
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showSettings = false
        if importSession.isProcessing {
            presentImportSheet(autoOpenPicker: false)
            return
        }
        if modelManager.installedLanguages.isEmpty || !modelManager.hasVAD {
            setupSheetPurpose = .importFile
            return
        }
        showDirectFilePicker = true
    }

    private func presentImportSheet(autoOpenPicker: Bool) {
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showSettings = false
        importSheetAutoPicker = autoOpenPicker
        showImportSheet = true
    }

    private func presentSettings() {
        if recordingSession.isStagePresented {
            recordingSession.minimize()
        }
        showImportSheet = false
        showSettings = true
    }

    // MARK: - Recording results

    private func handleRecordingOutcome() {
        guard let outcome = recordingSession.consumeOutcome() else { return }
        switch outcome {
        case .saved(let id):
            // 同步推入详情页，全屏录音台收起后直接呈现详情，不再闪现首页列表。
            openDetail(id)
        case .tooShort, .discarded:
            break
        }
    }

    private func openDetail(_ id: UUID) {
        showImportSheet = false
        showSettings = false
        if path.last == id { return }
        path = [id]
    }

    // MARK: - Import results

    private func handleImportFinished() {
        let completed = importSession.completedRecords
        guard !importSession.lastFinishCancelled || !completed.isEmpty else { return }
        if completed.count == 1, importSession.batchTotal <= 1 {
            let id = completed[0].id
            showImportSheet = false
            openDetail(id)
        } else if !completed.isEmpty {
            showImportSheet = false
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
            triggerDirectImport()
        case .models:
            presentSettings()
        }
        selectedTab = .library
    }

    /// 快捷指令 / 操作按钮 / Siri：立即开始录音并弹出录音台。
    private func consumeStartRecordingIfNeeded() {
        guard let token = actionBus.pendingStartRecordingToken else { return }
        actionBus.consumeStartRecordingToken(token)
        showImportSheet = false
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
        importSheetAutoPicker = false
        showImportSheet = true
        if importSession.isSheetPresented {
            importSession.consumeIncomingSharedFilesIfNeeded()
        }
    }
}

// MARK: - 就地一键准备中文离线语音弹层

/// 点击录音或导入时若尚无离线语音包，就地弹出本层直接一键下载，下完自动继续，绝不踢去设置迷路。
private struct QuickModelSetupSheet: View {
    @Bindable var modelManager: ModelManager
    let actionTitle: String
    let onReady: () -> Void
    let onOpenSettings: () -> Void

    @Environment(\.dismiss) private var dismiss

    private var defaultSpec: ASRModelSpec {
        ModelCatalog.allModels.first(where: { $0.id == "zh" }) ?? ModelCatalog.allModels[0]
    }

    private var downloadState: ModelDownloadState {
        modelManager.downloadStates[defaultSpec.id] ?? .idle
    }

    private var isReady: Bool {
        modelManager.hasVAD && !modelManager.installedLanguages.isEmpty
    }

    private var approxTotalMB: Int {
        Int((defaultSpec.approxSizeMB + ModelCatalog.sileroVAD.approxSizeMB + ModelCatalog.tinyPar.approxSizeMB).rounded())
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 4)

            ZStack {
                Circle()
                    .fill(TSTheme.record.opacity(0.12))
                    .frame(width: 60, height: 60)
                Image(systemName: "waveform.badge.mic")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(TSTheme.record)
            }

            VStack(spacing: 8) {
                Text("先准备中文离线语音包")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("约 \(approxTotalMB) MB · 纯本地识别，断网也能用，录音绝不上传")
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            stateActionArea
                .padding(.top, 4)

            Button {
                onOpenSettings()
            } label: {
                Text("需要英文或其他语种？去设置选择")
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkTertiary)
            }
            .buttonStyle(.plain)

            Spacer(minLength: 4)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(TSTheme.canvas.ignoresSafeArea())
        .onChange(of: isReady) { _, ready in
            if ready {
                TSHaptics.notify(.success)
                onReady()
            }
        }
    }

    @ViewBuilder
    private var stateActionArea: some View {
        switch downloadState {
        case .idle:
            Button {
                TSHaptics.impact(.medium)
                modelManager.downloadModel(defaultSpec)
            } label: {
                Text(actionTitle)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(TSTheme.record, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)

        case .downloading(let progress):
            VStack(spacing: 10) {
                ProgressView(value: min(1, max(0, progress)))
                    .tint(TSTheme.record)
                HStack {
                    Text("正在下载中文语音包… \(Int((progress * 100).rounded()))%")
                        .font(.footnote.weight(.medium).monospacedDigit())
                        .foregroundStyle(TSTheme.inkSecondary)
                    Spacer()
                    Button("取消") {
                        modelManager.cancelDownload(id: defaultSpec.id)
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(TSTheme.inkTertiary)
                }
            }
            .padding(16)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(TSTheme.separator.opacity(0.65), lineWidth: 0.5)
            )

        case .decompressing:
            HStack(spacing: 10) {
                ProgressView()
                    .tint(TSTheme.record)
                Text("正在配置离线语音包，马上就好…")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

        case .failed(let message):
            VStack(spacing: 10) {
                Text("下载未完成：\(message)")
                    .font(.footnote)
                    .foregroundStyle(TSTheme.destructive)
                    .multilineTextAlignment(.center)
                Button {
                    TSHaptics.impact(.medium)
                    modelManager.downloadModel(defaultSpec)
                } label: {
                    Text("重试下载")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(TSTheme.record, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }
}
