import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    let engine: TinyASREngine
    @Bindable var modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let actionBus: AppActionBus
    let openModelsTab: () -> Void

    @State private var showPicker = false
    @State private var useAutoDetect = false
    @State private var isProcessing = false
    @State private var statusText = ""
    @State private var progress: Double = 0
    @State private var batchIndex = 0
    @State private var batchTotal = 0
    @State private var decodedPosition: Double = 0
    @State private var detectedLanguageInfo: String?
    @State private var errorMessage: String?
    @State private var completedRecords: [TranscriptRecord] = []
    @State private var importQueue = ImportQueue()
    @State private var destinationFolderID: UUID?
    @State private var destinationTags = ""
    @State private var autoDiarize = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?

    private let supportedTypes: [UTType] = [.audio, .movie, .mpeg4Audio, .mp3, .wav, .mpeg4Movie, .quickTimeMovie]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if modelManager.installedLanguages.isEmpty {
                        emptyModelCard
                    } else {
                        optionsCard
                        importActionCard
                        if !completedRecords.isEmpty {
                            completedListCard
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("文件导入转录")
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: supportedTypes,
                allowsMultipleSelection: true
            ) { result in
                handlePickedFiles(result)
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(
                    entitlementManager: entitlementManager,
                    highlightFeature: paywallFeature
                )
            }
            .alert("导入失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .onAppear {
                consumeIncomingSharedFilesIfNeeded()
            }
            .onChange(of: actionBus.pendingImportURLs) { _, _ in
                consumeIncomingSharedFilesIfNeeded()
            }
        }
    }

    private func handlePickedFiles(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard !urls.isEmpty else { return }
            if urls.count > 1 && !entitlementManager.hasAccess(to: .batchImport) {
                paywallFeature = .batchImport
                showPaywall = true
                return
            }
            startBatch(urls: urls, needsSecurityScope: true)
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }

    private func consumeIncomingSharedFilesIfNeeded() {
        let urls = actionBus.drainIncomingFiles()
        guard !urls.isEmpty else { return }
        if modelManager.installedLanguages.isEmpty {
            errorMessage = "请先在「模型与设置」下载至少一个语音语言包，再导入音频。"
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
            onStart: {
                isProcessing = true
                completedRecords = []
                batchIndex = 0
                progress = 0
                errorMessage = nil
                detectedLanguageInfo = nil
            },
            process: { item, idx in
                batchTotal = importQueue.total
                batchIndex = idx + 1
                let fileBaseProgress = Double(idx) / Double(max(1, batchTotal))
                let fileSpan = 1.0 / Double(max(1, batchTotal))
                if let record = await processSingleFile(
                    sourceURL: item.url,
                    needsSecurityScope: item.needsSecurityScope,
                    progressBase: fileBaseProgress,
                    progressSpan: fileSpan,
                    destination: item.destination
                ) {
                    completedRecords.append(record)
                }
            },
            onFinish: { cancelled in
                isProcessing = false
                if cancelled {
                    statusText = "已取消导入"
                } else {
                    progress = 1.0
                    statusText = "全部导入完成"
                }
            }
        )
        batchTotal = importQueue.total
    }

    private var emptyModelCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.blue)
            Text("尚未安装离线语音模型")
                .font(.headline)
            Text("请先下载至少一个语音语言包，即可离线导入本地音视频或苹果语音备忘录。")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button("前往下载模型") { openModelsTab() }
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("导入选项")
                .font(.headline)

            HStack {
                Text("目标语言")
                Spacer()
                Picker("目标语言", selection: $modelManager.selectedLanguageCode) {
                    ForEach(modelManager.installedLanguages, id: \.self) { code in
                        Text(ModelCatalog.languageLabel(for: code)).tag(code)
                    }
                }
                .labelsHidden()
                .disabled(useAutoDetect || isProcessing)
            }

            if modelManager.hasLID {
                Toggle("自动检测语种 (TinyLID)", isOn: $useAutoDetect)
                    .disabled(isProcessing)
            }

            if modelManager.activeLLMModel != nil {
                Toggle("导入完成后自动本地 AI 修正", isOn: $modelManager.autoCorrectionEnabled)
                    .disabled(isProcessing)
            }

            Divider()
            Picker("保存到文件夹", selection: $destinationFolderID) {
                Text("未归档").tag(UUID?.none)
                ForEach(transcriptStore.folders) { folder in
                    Text(folder.name).tag(Optional(folder.id))
                }
            }
            HStack {
                Text("标签")
                Spacer()
                TextField("多个标签用逗号分隔", text: $destinationTags)
                    .multilineTextAlignment(.trailing)
            }
            Toggle("导入后离线区分说话人", isOn: $autoDiarize)

            Text("提示：也支持在「语音备忘录」「文件」或微信中点击分享 → 打开方式 → 选择「声记」直接导入。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var importActionCard: some View {
        VStack(spacing: 16) {
            if isProcessing {
                VStack(spacing: 10) {
                    if batchTotal > 1 {
                        Text("正在处理第 \(batchIndex) / \(batchTotal) 个文件")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.indigo)
                    }
                    ProgressView(value: progress)
                    HStack {
                        Text(statusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    if let langInfo = detectedLanguageInfo {
                        Text(langInfo)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Button("取消导入", role: .destructive) {
                        importQueue.cancel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 38))
                    .foregroundStyle(Color.accentColor)

                Text("支持 M4A / MP3 / WAV / MP4 / MOV")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)

                Button {
                    showPicker = true
                } label: {
                    Label(
                        entitlementManager.isPro ? "选择单个或多个音视频文件" : "选择音视频文件（Pro 支持批量）",
                        systemImage: "folder.badge.plus"
                    )
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private var completedListCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("本次已完成（\(completedRecords.count)）")
                .font(.headline)
            ForEach(completedRecords) { record in
                NavigationLink {
                    TranscriptDetailView(
                        record: transcriptStore.records.first(where: { $0.id == record.id }) ?? record,
                        transcriptStore: transcriptStore,
                        modelManager: modelManager,
                        correctionService: correctionService,
                        vocabularyStore: vocabularyStore,
                        promptStore: promptStore,
                        entitlementManager: entitlementManager,
                        openModelsTab: openModelsTab
                    )
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(record.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(TranscriptExporter.formatClock(record.duration)) · \(ModelCatalog.languageLabel(for: record.languageCode))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
    }

    private func processSingleFile(
        sourceURL: URL,
        needsSecurityScope: Bool,
        progressBase: Double,
        progressSpan: Double,
        destination: ImportDestination = ImportDestination()
    ) async -> TranscriptRecord? {
        let didAccess = needsSecurityScope ? sourceURL.startAccessingSecurityScopedResource() : false
        let backgroundLease = BackgroundTaskLease(name: "TinyScribe.ImportFile")
        defer {
            backgroundLease.end()
            if didAccess { sourceURL.stopAccessingSecurityScopedResource() }
        }

        do {
            statusText = "正在解码音频：\(sourceURL.lastPathComponent)…"
            progress = progressBase + progressSpan * 0.05

            let decoded = try await AudioFileImporter.decodeTo16kMonoPCM(url: sourceURL)

            // Copy original media into app storage so playback works later.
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

            guard let spec = modelManager.modelSpec(supporting: targetLang), modelManager.hasVAD else {
                errorMessage = "未找到 \(ModelCatalog.languageLabel(for: targetLang)) 的离线语言模型。"
                return nil
            }

            let paraURL = (modelManager.autoParagraphEnabled && modelManager.hasPara) ? modelManager.paraURL : nil
            try await engine.loadModel(
                asrURL: modelManager.modelURL(for: spec),
                vadURL: modelManager.vadURL,
                paraURL: paraURL
            )

            let canCorrect = modelManager.autoCorrectionEnabled
                && modelManager.activeLLMModel != nil
                && entitlementManager.hasAccess(to: .unlimitedCorrections)
            let asrWeight = canCorrect ? 0.65 : 0.85

            statusText = "正在端侧离线转录…"
            let bias = modelManager.contextBias(incorporating: vocabularyStore, isPro: entitlementManager.isPro)
            let words = try await engine.transcribeFile(
                pcm16k: decoded.samples16k,
                language: targetLang,
                beam: UInt32(modelManager.beamWidth),
                context: bias
            ) { fraction, pos in
                Task { @MainActor in
                    self.progress = progressBase + progressSpan * (0.15 + asrWeight * fraction)
                    self.decodedPosition = pos
                }
            }

            let baseTitle = sourceURL.deletingPathExtension().lastPathComponent
            var record = TranscriptRecord(
                title: baseTitle.isEmpty ? "导入录音" : baseTitle,
                duration: decoded.durationSeconds,
                languageCode: targetLang,
                sourceType: .importedFile,
                audioFileName: FileManager.default.fileExists(atPath: savedURL.path) ? savedName : nil,
                words: words
            )
            destination.apply(to: &record, existingFolders: transcriptStore.folders)
            transcriptStore.save(record)

            if destination.diarize && !record.segments.isEmpty {
                statusText = "正在本机区分说话人…"
                do {
                    record.segments = try await speakerDiarizationForImport(samples: decoded.samples16k, segments: record.segments)
                    mergeOrganization(into: &record)
                    transcriptStore.save(record)
                } catch is CancellationError {
                    return record
                } catch {
                    // Keep the completed transcript if diarization cannot find usable speech.
                    statusText = "转录已保存，未能区分说话人：\(error.localizedDescription)"
                }
            }
            backgroundLease.end()

            if canCorrect,
               !record.fullText.isEmpty,
               let llm = modelManager.activeLLMModel,
               let llmURL = modelManager.activeLLMModelURL {
                let mode = modelManager.defaultCorrectionMode
                let customPrompt: CustomPrompt? = entitlementManager.isPro
                    ? modelManager.selectedCustomPromptID.flatMap { promptStore.prompt(id: $0) }
                    : nil
                let vocab = entitlementManager.isPro ? vocabularyStore : nil
                let result = try await correctionService.correct(
                    text: record.fullText,
                    mode: mode,
                    model: llm,
                    modelURL: llmURL,
                    customPrompt: customPrompt,
                    vocabulary: vocab
                ) { frac, msg in
                    self.progress = progressBase + progressSpan * (0.80 + 0.20 * frac)
                    self.statusText = msg
                }
                entitlementManager.consumeCorrectionQuotaIfNeeded()
                mergeOrganization(into: &record)
                record.applyCorrection(result)
                transcriptStore.save(record)
            }

            return record
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func mergeOrganization(into record: inout TranscriptRecord) {
        if let latest = transcriptStore.records.first(where: { $0.id == record.id }) {
            record.folderID = latest.folderID
            record.tags = latest.tags
            record.isPinned = latest.isPinned
        }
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
