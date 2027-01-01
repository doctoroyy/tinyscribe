import SwiftUI
import Observation
import UniformTypeIdentifiers

/// App 级导入会话：导入队列与进度独立于导入 Sheet 的生命周期，
/// 因此导入过程中关闭 Sheet，转录仍在后台继续，首页底部状态条可以显示进度并重新打开。
@MainActor
@Observable
final class ImportSessionController {
    let engine: TinyASREngine
    let modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    let entitlementManager: EntitlementManager
    let actionBus: AppActionBus

    private(set) var isProcessing = false
    private(set) var statusText = ""
    private(set) var progress: Double = 0
    private(set) var batchIndex = 0
    private(set) var batchTotal = 0
    private(set) var decodedPosition: Double = 0
    private(set) var detectedLanguageInfo: String?
    var errorMessage: String?
    /// 付费墙请求（批量导入非 Pro）。
    var paywallFeature: ProFeature?

    /// 当前这一轮导入（含进行中追加的文件）已完成的记录。
    private(set) var completedRecords: [TranscriptRecord] = []
    /// 一轮导入结束时递增，供主屏决定跳转。
    private(set) var finishSerial = 0
    private(set) var lastFinishCancelled = false
    /// 导入 Sheet 当前是否展示。
    var isSheetPresented = false

    @ObservationIgnored private let importQueue = ImportQueue()
    @ObservationIgnored private var correctionTasks: [UUID: Task<Void, Never>] = [:]

    // 导入选项：记住上次选择。
    var useAutoDetect: Bool = UserDefaults.standard.bool(forKey: "tinyscribe.import.autoDetect") {
        didSet { UserDefaults.standard.set(useAutoDetect, forKey: "tinyscribe.import.autoDetect") }
    }
    var destinationFolderID: UUID? = (UserDefaults.standard.string(forKey: "tinyscribe.import.folder")).flatMap(UUID.init(uuidString:)) {
        didSet { UserDefaults.standard.set(destinationFolderID?.uuidString, forKey: "tinyscribe.import.folder") }
    }
    var destinationTags: String = UserDefaults.standard.string(forKey: "tinyscribe.import.tags") ?? "" {
        didSet { UserDefaults.standard.set(destinationTags, forKey: "tinyscribe.import.tags") }
    }
    var autoDiarize: Bool = UserDefaults.standard.bool(forKey: "tinyscribe.import.diarize") {
        didSet { UserDefaults.standard.set(autoDiarize, forKey: "tinyscribe.import.diarize") }
    }

    init(
        engine: TinyASREngine,
        modelManager: ModelManager,
        transcriptStore: TranscriptStore,
        correctionService: TranscriptCorrectionService,
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager,
        actionBus: AppActionBus
    ) {
        self.engine = engine
        self.modelManager = modelManager
        self.transcriptStore = transcriptStore
        self.correctionService = correctionService
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
        self.actionBus = actionBus
    }

    var progressLabel: String {
        if batchTotal > 1 {
            return "导入中 \(min(batchIndex, batchTotal))/\(batchTotal)"
        }
        return "导入中 \(Int((progress * 100).rounded()))%"
    }

    var optionsSummary: String {
        var parts: [String] = []
        if useAutoDetect && modelManager.hasLID {
            parts.append("自动检测语种")
        } else {
            parts.append(ModelCatalog.languageLabel(for: modelManager.selectedLanguageCode))
        }
        if modelManager.activeLLMModel != nil {
            parts.append(modelManager.autoCorrectionEnabled ? "自动修正开" : "自动修正关")
        }
        if let folder = transcriptStore.folder(id: destinationFolderID) {
            parts.append(folder.name)
        }
        let tags = TranscriptOrganization.parseTags(destinationTags)
        if !tags.isEmpty {
            parts.append(tags.map { "#\($0)" }.joined(separator: " "))
        }
        if autoDiarize { parts.append("区分说话人") }
        return parts.joined(separator: " · ")
    }

    func cancel() {
        importQueue.cancel()
    }

    // MARK: - Entry points

    func handlePickedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            if urls.count > 1 && !entitlementManager.hasAccess(to: .batchImport) {
                paywallFeature = .batchImport
                return
            }
            startBatch(urls: urls, needsSecurityScope: true)
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    /// Open-In / 分享进来的文件。
    func consumeIncomingSharedFilesIfNeeded() {
        guard !actionBus.pendingImportURLs.isEmpty else { return }
        let urls = actionBus.drainIncomingFiles()
        guard !urls.isEmpty else { return }
        if modelManager.installedLanguages.isEmpty {
            errorMessage = "请先在「设置」下载至少一个语音语言包，再导入音频。"
            return
        }
        startBatch(urls: urls, needsSecurityScope: false)
    }

    private func startBatch(urls: [URL], needsSecurityScope: Bool) {
        let destination = ImportDestination(
            folderID: transcriptStore.folder(id: destinationFolderID)?.id,
            tags: TranscriptOrganization.parseTags(destinationTags),
            diarize: autoDiarize
        )
        importQueue.enqueue(
            urls,
            needsSecurityScope: needsSecurityScope,
            destination: destination,
            onStart: { [weak self] in
                guard let self else { return }
                self.isProcessing = true
                self.completedRecords = []
                self.batchIndex = 0
                self.progress = 0
                self.errorMessage = nil
                self.detectedLanguageInfo = nil
            },
            process: { [weak self] item, idx in
                guard let self else { return }
                self.batchTotal = self.importQueue.total
                self.batchIndex = idx + 1
                let fileBaseProgress = Double(idx) / Double(max(1, self.batchTotal))
                let fileSpan = 1.0 / Double(max(1, self.batchTotal))
                if let record = await self.processSingleFile(
                    sourceURL: item.url,
                    needsSecurityScope: item.needsSecurityScope,
                    progressBase: fileBaseProgress,
                    progressSpan: fileSpan,
                    destination: item.destination
                ) {
                    self.completedRecords.append(record)
                }
            },
            onFinish: { [weak self] cancelled in
                guard let self else { return }
                self.isProcessing = false
                if cancelled {
                    self.statusText = "已取消导入"
                } else {
                    self.progress = 1.0
                    self.statusText = "全部导入完成"
                    TSHaptics.notify(.success)
                }
                self.lastFinishCancelled = cancelled
                self.finishSerial += 1
            }
        )
        batchTotal = importQueue.total
    }

    // MARK: - Pipeline

    private func processSingleFile(
        sourceURL: URL,
        needsSecurityScope: Bool,
        progressBase: Double,
        progressSpan: Double,
        destination: ImportDestination = ImportDestination()
    ) async -> TranscriptRecord? {
        // 队列在入队时已申请安全作用域，这里不再重复申请。
        _ = needsSecurityScope
        let backgroundLease = BackgroundTaskLease(name: "TinyScribe.ImportFile")
        defer { backgroundLease.end() }

        do {
            statusText = "正在解码音频：\(sourceURL.lastPathComponent)…"
            progress = progressBase + progressSpan * 0.05

            let decoded = try await AudioFileImporter.decodeTo16kMonoPCM(url: sourceURL)

            let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension
            let (savedName, savedURL) = transcriptStore.newRecordingURL(extension: ext)
            try? FileManager.default.copyItem(at: sourceURL, to: savedURL)

            var targetLang = modelManager.selectedLanguageCode
            if useAutoDetect && modelManager.hasLID {
                statusText = "正在自动检测语种…"
                if let detected = try await engine.loadAndDetectLanguage(
                    pcm16k: decoded.samples16k,
                    candidates: modelManager.installedLanguages,
                    lidURL: modelManager.lidURL,
                    vadURL: modelManager.hasVAD ? modelManager.vadURL : nil
                ), modelManager.modelSpec(supporting: detected.language) != nil {
                    targetLang = detected.language
                    let pct = Int((detected.probability * 100).rounded())
                    detectedLanguageInfo = "检测到语种：\(ModelCatalog.languageLabel(for: targetLang)) (\(pct)%)"
                }
            }

            let hotwords = modelManager.hotwordsList(incorporating: vocabularyStore, isPro: entitlementManager.isPro)
            let audioForASR = FileManager.default.fileExists(atPath: savedURL.path) ? savedURL : sourceURL
            statusText = AppleSpeechTranscriberService.isEnabledAndSupported ? "正在本机高精度转录…" : "正在端侧离线转录…"

            let transcription = try await AudioFileImporter.transcribeAudioFile(
                url: audioForASR,
                languageCode: targetLang,
                hotwords: hotwords
            ) { [weak self] in
                guard let self else {
                    throw CancellationError()
                }
                guard let spec = self.modelManager.modelSpec(supporting: targetLang), self.modelManager.hasVAD else {
                    throw NSError(
                        domain: "TinyScribe.Import",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "未找到 \(ModelCatalog.languageLabel(for: targetLang)) 的离线语言模型。"]
                    )
                }
                let paraURL = (self.modelManager.autoParagraphEnabled && self.modelManager.hasPara) ? self.modelManager.paraURL : nil
                try await self.engine.loadModel(
                    asrURL: self.modelManager.modelURL(for: spec),
                    vadURL: self.modelManager.vadURL,
                    paraURL: paraURL
                )
                self.statusText = "正在端侧离线转录…"
                let bias = self.modelManager.contextBias(incorporating: self.vocabularyStore, isPro: self.entitlementManager.isPro)
                let fallbackWords = try await self.engine.transcribeFile(
                    pcm16k: decoded.samples16k,
                    language: targetLang,
                    beam: UInt32(self.modelManager.beamWidth),
                    context: bias
                ) { [weak self] fraction, pos in
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        self.progress = progressBase + progressSpan * (0.15 + 0.8 * fraction)
                        self.decodedPosition = pos
                    }
                }
                return (words: fallbackWords, durationSeconds: decoded.durationSeconds)
            }
            self.progress = progressBase + progressSpan * 0.95

            let baseTitle = sourceURL.deletingPathExtension().lastPathComponent
            var record = TranscriptRecord(
                title: baseTitle.isEmpty ? "导入录音" : baseTitle,
                duration: max(transcription.durationSeconds, decoded.durationSeconds),
                languageCode: targetLang,
                sourceType: .importedFile,
                audioFileName: FileManager.default.fileExists(atPath: savedURL.path) ? savedName : nil,
                words: transcription.words,
                asrEngine: transcription.asrEngine
            )
            if record.fullText.isEmpty && !transcription.fullText.isEmpty {
                record.applyRefinedASR(
                    words: transcription.words,
                    segments: transcription.segments,
                    fullText: transcription.fullText,
                    asrEngine: transcription.asrEngine
                )
            }
            destination.apply(to: &record, existingFolders: transcriptStore.folders)
            transcriptStore.save(record)

            if destination.diarize && !record.segments.isEmpty {
                statusText = "正在本机区分说话人…"
                do {
                    let diarized = try await speakerDiarizationForImport(samples: decoded.samples16k, segments: record.segments)
                    // 区分说话人期间记录可能已被删除，或被编辑 / 后台修正更新；只把说话人写进仍存在的最新记录。
                    guard var latest = transcriptStore.records.first(where: { $0.id == record.id }) else {
                        return record
                    }
                    for item in diarized {
                        if let index = latest.segments.firstIndex(where: { $0.id == item.id }) {
                            latest.segments[index].speakerID = item.speakerID
                            latest.segments[index].speakerLabel = item.speakerLabel
                        }
                    }
                    transcriptStore.saveIfPresent(latest)
                    record = latest
                } catch is CancellationError {
                    return record
                } catch {
                    statusText = "转录已保存，未能区分说话人：\(error.localizedDescription)"
                }
            }

            // 自动 AI 修正放到后台：转录完成即视为导入完成，记录立即出现在列表 / 详情。
            let isHighAccuracy = AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: record.asrEngine)
            let shouldAutoCorrect = TranscriptCorrectionService.shouldAutoCorrectAfterRecording(isHighAccuracyASR: isHighAccuracy)
            let resolvedLLM: (LLMModelSpec, URL)? = {
                if let llm = modelManager.activeLLMModel, let llmURL = modelManager.activeLLMModelURL {
                    return (llm, llmURL)
                }
                if CloudLLMSettingsStore.load().isReady || AppleFoundationModelsEngine.isAvailable,
                   let placeholder = LLMModelCatalog.allModels.first {
                    return (placeholder, modelManager.llmModelURL(for: placeholder))
                }
                return nil
            }()
            if shouldAutoCorrect,
               modelManager.autoCorrectionEnabled,
               !record.fullText.isEmpty,
               let (llm, llmURL) = resolvedLLM {
                if entitlementManager.hasAccess(to: .unlimitedCorrections) {
                    startBackgroundCorrection(record: record, model: llm, modelURL: llmURL)
                } else {
                    errorMessage = "转录已保存。今日免费本地 AI 修正次数（\(entitlementManager.quotaTracker.dailyLimit) 次）已用完，升级 Pro 可无限次修正。"
                }
            }

            return record
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func startBackgroundCorrection(record: TranscriptRecord, model: LLMModelSpec, modelURL: URL) {
        let mode = modelManager.defaultCorrectionMode
        let customPrompt: CustomPrompt? = entitlementManager.isPro
            ? modelManager.selectedCustomPromptID.flatMap { promptStore.prompt(id: $0) }
            : nil
        let vocab = entitlementManager.isPro ? vocabularyStore : nil
        let id = record.id
        let task = Task { [weak self] in
            guard let self else { return }
            defer { self.correctionTasks[id] = nil }
            do {
                let result = try await self.correctionService.correct(
                    text: record.fullText,
                    mode: mode,
                    model: model,
                    modelURL: modelURL,
                    customPrompt: customPrompt,
                    vocabulary: vocab
                )
                // 记录已删除或任务已取消时，不再写回后台修正结果。
                guard !Task.isCancelled else { return }
                guard let updated = TranscriptBackgroundWriteback.correctedRecord(
                    original: record,
                    latest: self.transcriptStore.records.first(where: { $0.id == id }),
                    result: result
                ) else { return }
                self.entitlementManager.consumeCorrectionQuotaIfNeeded()
                self.transcriptStore.saveIfPresent(updated)
            } catch is CancellationError {
                // 跳过修正，原始转写已保存。
            } catch {
                guard self.transcriptStore.records.contains(where: { $0.id == id }) else { return }
                self.errorMessage = "原始转写已保存，但 AI 自动修正失败：\(error.localizedDescription)"
            }
        }
        correctionTasks[id] = task
    }

    private func speakerDiarizationForImport(samples: [Float], segments: [TranscriptSegment]) async throws -> [TranscriptSegment] {
        let worker = Task.detached(priority: .userInitiated) {
            try SpeakerDiarizer.diarize(samples: samples, segments: segments)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}

// MARK: - 导入 Sheet

struct ImportView: View {
    @Bindable var session: ImportSessionController
    let openModels: () -> Void
    var autoOpenPickerOnAppear: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showPicker = false
    @State private var didAutoOpenPicker = false
    @State private var showOptions = false
    @State private var showPaywall = false

    private let supportedTypes: [UTType] = [.audio, .movie, .mpeg4Audio, .mp3, .wav, .mpeg4Movie, .quickTimeMovie]

    private var modelManager: ModelManager { session.modelManager }
    private var transcriptStore: TranscriptStore { session.transcriptStore }
    private var entitlementManager: EntitlementManager { session.entitlementManager }

    private var defaultZhSpec: ASRModelSpec {
        ModelCatalog.allModels.first(where: { $0.id == "zh" }) ?? ModelCatalog.allModels[0]
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if modelManager.installedLanguages.isEmpty || !modelManager.hasVAD {
                        missingModel
                    } else if session.isProcessing {
                        progressSection
                    } else {
                        pickerSection
                    }

                    if !modelManager.installedLanguages.isEmpty && modelManager.hasVAD {
                        optionsSection
                    }

                    Text("也可以在「语音备忘录」「文件」或微信中点分享，选择「声记」直接导入。")
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkTertiary)
                        .frame(maxWidth: .infinity, alignment: .center)
                        .multilineTextAlignment(.center)
                        .padding(.top, 4)
                }
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 24)
            }
            .background(TSTheme.canvas.ignoresSafeArea())
            .navigationTitle("导入音视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(session.isProcessing ? "后台继续" : "关闭") {
                        dismiss()
                    }
                }
            }
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: supportedTypes,
                allowsMultipleSelection: true
            ) { result in
                session.handlePickedFiles(result)
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(
                    entitlementManager: session.entitlementManager,
                    highlightFeature: session.paywallFeature
                )
            }
            .onChange(of: session.paywallFeature) { _, feature in
                if feature != nil { showPaywall = true }
            }
            .alert("导入失败", isPresented: Binding(get: { session.errorMessage != nil && session.isSheetPresented }, set: { if !$0 { session.errorMessage = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(session.errorMessage ?? "")
            }
            .onAppear {
                session.isSheetPresented = true
                session.consumeIncomingSharedFilesIfNeeded()
                if autoOpenPickerOnAppear,
                   !didAutoOpenPicker,
                   !session.isProcessing,
                   !modelManager.installedLanguages.isEmpty,
                   modelManager.hasVAD {
                    didAutoOpenPicker = true
                    showPicker = true
                }
            }
            .onDisappear {
                session.isSheetPresented = false
            }
            .onChange(of: session.actionBus.pendingImportURLs) { _, _ in
                session.consumeIncomingSharedFilesIfNeeded()
            }
        }
    }

    // MARK: - Sections

    private var pickerSection: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.and.arrow.down")
                .font(.system(size: 32, weight: .regular))
                .foregroundStyle(TSTheme.record)
                .padding(.top, 10)
            Text("从文件中选择音频或视频")
                .font(.headline)
                .foregroundStyle(TSTheme.inkPrimary)
            Text(entitlementManager.isPro ? "支持单个或批量导入 · M4A、MP3、WAV、MP4、MOV" : "M4A、MP3、WAV、MP4、MOV（批量导入需 Pro）")
                .font(.footnote)
                .foregroundStyle(TSTheme.inkSecondary)
                .multilineTextAlignment(.center)
            Button {
                TSHaptics.impact(.light)
                showPicker = true
            } label: {
                Text("选择文件")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .background(TSTheme.record, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(16)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
    }

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(session.batchTotal > 1 ? "队列 \(session.batchIndex) / \(session.batchTotal)" : "正在转录")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                Text("\(Int((session.progress * 100).rounded()))%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(TSTheme.inkSecondary)
            }

            ProgressView(value: min(1, max(0, session.progress)))
                .tint(TSTheme.record)

            HStack {
                Text(session.statusText)
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineLimit(2)
                Spacer()
                if session.decodedPosition > 0 {
                    Text(TranscriptExporter.formatClock(session.decodedPosition))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(TSTheme.inkTertiary)
                }
            }

            if let langInfo = session.detectedLanguageInfo {
                Text(langInfo)
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkSecondary)
            }

            HStack {
                Text("关闭此页后导入会在后台继续")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkTertiary)
                Spacer()
                Button(role: .destructive) {
                    session.cancel()
                } label: {
                    Text("取消导入")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(TSTheme.destructive)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
    }

    private var optionsSection: some View {
        DisclosureGroup(isExpanded: $showOptions) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("目标语言")
                        .foregroundStyle(TSTheme.inkPrimary)
                    Spacer()
                    Picker("目标语言", selection: Bindable(modelManager).selectedLanguageCode) {
                        ForEach(modelManager.installedLanguages, id: \.self) { code in
                            Text(ModelCatalog.languageLabel(for: code)).tag(code)
                        }
                    }
                    .labelsHidden()
                    .disabled((session.useAutoDetect && modelManager.hasLID) || session.isProcessing)
                }

                if modelManager.hasLID {
                    Toggle("自动检测语种", isOn: $session.useAutoDetect)
                        .tint(TSTheme.record)
                        .disabled(session.isProcessing)
                }

                if modelManager.activeLLMModel != nil {
                    Toggle("导入后自动 AI 整理", isOn: Bindable(modelManager).autoCorrectionEnabled)
                        .tint(TSTheme.record)
                        .disabled(session.isProcessing)
                }

                Divider()

                HStack {
                    Text("保存到文件夹")
                        .foregroundStyle(TSTheme.inkPrimary)
                    Spacer()
                    Picker("保存到文件夹", selection: $session.destinationFolderID) {
                        Text("未归档").tag(UUID?.none)
                        ForEach(transcriptStore.folders) { folder in
                            Text(folder.name).tag(Optional(folder.id))
                        }
                    }
                    .labelsHidden()
                }

                HStack {
                    Text("预设标签")
                        .foregroundStyle(TSTheme.inkPrimary)
                    Spacer()
                    TextField("用逗号分隔", text: $session.destinationTags)
                        .multilineTextAlignment(.trailing)
                }

                Toggle("导入后区分说话人", isOn: $session.autoDiarize)
                    .tint(TSTheme.record)
            }
            .font(.subheadline)
            .padding(.top, 12)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("导入选项")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text(session.optionsSummary)
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkTertiary)
                    .lineLimit(1)
            }
        }
        .tint(TSTheme.inkSecondary)
        .padding(16)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
    }

    private var missingModel: some View {
        let state = modelManager.downloadStates[defaultZhSpec.id] ?? .idle
        let approxMB = Int((defaultZhSpec.approxSizeMB + ModelCatalog.sileroVAD.approxSizeMB + ModelCatalog.tinyPar.approxSizeMB).rounded())

        return VStack(spacing: 14) {
            Image(systemName: "waveform.badge.mic")
                .font(.system(size: 32))
                .foregroundStyle(TSTheme.record)
            Text("一键准备中文离线语音")
                .font(.headline)
                .foregroundStyle(TSTheme.inkPrimary)
            Text("约 \(approxMB) MB · 纯本地转写不上传，准备完成后即可直接导入。")
                .font(.subheadline)
                .foregroundStyle(TSTheme.inkSecondary)
                .multilineTextAlignment(.center)

            switch state {
            case .idle:
                Button {
                    TSHaptics.impact(.medium)
                    modelManager.downloadModel(defaultZhSpec)
                } label: {
                    Text("立即准备")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 28)
                        .padding(.vertical, 12)
                        .background(TSTheme.record, in: Capsule())
                }
                .buttonStyle(.plain)

            case .downloading(let progress):
                VStack(spacing: 6) {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(TSTheme.record)
                    HStack {
                        Text("正在下载… \(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(TSTheme.inkSecondary)
                        Spacer()
                        Button("取消") {
                            modelManager.cancelDownload(id: defaultZhSpec.id)
                        }
                        .font(.caption)
                        .foregroundStyle(TSTheme.inkTertiary)
                    }
                }
                .padding(.horizontal, 8)

            case .decompressing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(TSTheme.record)
                    Text("正在配置离线语音包…")
                        .font(.footnote)
                        .foregroundStyle(TSTheme.inkSecondary)
                }

            case .failed(let message):
                Text("下载失败：\(message)")
                    .font(.caption)
                    .foregroundStyle(TSTheme.destructive)
                    .multilineTextAlignment(.center)
                Button("重试") {
                    modelManager.downloadModel(defaultZhSpec)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(TSTheme.record)
            }

            Button("去设置选择其他语种") {
                dismiss()
                openModels()
            }
            .font(.footnote)
            .foregroundStyle(TSTheme.inkTertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(TSTheme.surface, in: RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: TSTheme.radiusMedium, style: .continuous)
                .strokeBorder(TSTheme.separator.opacity(scheme == .dark ? 0.8 : 0.65), lineWidth: 0.5)
        )
    }
}
