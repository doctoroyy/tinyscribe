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
                VStack(alignment: .leading, spacing: 16) {
                    headerSection

                    if modelManager.installedLanguages.isEmpty {
                        emptyModelCard
                    } else {
                        uploadHeroCard
                        optionsCard
                        if !completedRecords.isEmpty {
                            completedListCard
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 104)
            }
            .background(TSTheme.canvas.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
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

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("文件导入")
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(TSTheme.inkPrimary)
                TSBadge(text: "离线转写", systemImage: "bolt.shield.fill", tint: TSTheme.aiIndigo)
            }
            Text("支持从语音备忘录、文件 App 或微信分享直接导入")
                .font(.caption)
                .foregroundStyle(TSTheme.inkSecondary)
        }
        .padding(.top, 4)
    }

    // MARK: - Upload Hero Card

    private var uploadHeroCard: some View {
        VStack(spacing: 16) {
            if isProcessing {
                VStack(spacing: 12) {
                    HStack {
                        TSBadge(
                            text: batchTotal > 1 ? "队列 \(batchIndex) / \(batchTotal)" : "端侧转录中",
                            systemImage: "waveform",
                            tint: TSTheme.aiIndigo
                        )
                        Spacer()
                        Text("\(Int((progress * 100).rounded()))%")
                            .font(.subheadline.weight(.bold).monospacedDigit())
                            .foregroundStyle(TSTheme.aiIndigo)
                    }

                    ProgressView(value: progress)
                        .tint(TSTheme.aiIndigo)

                    HStack {
                        Text(statusText)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(TSTheme.inkSecondary)
                            .lineLimit(1)
                        Spacer()
                        if decodedPosition > 0 {
                            Text(TranscriptExporter.formatClock(decodedPosition))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                    }

                    if let langInfo = detectedLanguageInfo {
                        HStack {
                            TSBadge(text: langInfo, systemImage: "globe", tint: TSTheme.privacyGreen)
                            Spacer()
                        }
                    }

                    Button(role: .destructive) {
                        importQueue.cancel()
                    } label: {
                        Text("取消导入")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(TSTheme.recordRed.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
                .tsCardStyle(cornerRadius: TSTheme.radiusLarge, padding: 18, accentBorder: TSTheme.aiIndigo.opacity(0.35))
            } else {
                Button {
                    TSHaptics.impact(.light)
                    showPicker = true
                } label: {
                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(TSTheme.aiIndigo.opacity(0.12))
                                .frame(width: 64, height: 64)
                            Image(systemName: "arrow.up.doc.fill")
                                .font(.system(size: 26, weight: .semibold))
                                .foregroundStyle(TSTheme.aiIndigo)
                        }

                        VStack(spacing: 5) {
                            Text(entitlementManager.isPro ? "点击选择单个或多个音视频" : "点击选择本地音视频文件")
                                .font(.headline)
                                .foregroundStyle(TSTheme.inkPrimary)
                            Text("支持 M4A · MP3 · WAV · MP4 · MOV")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(TSTheme.inkSecondary)
                        }

                        HStack(spacing: 6) {
                            Image(systemName: "folder.badge.plus")
                            Text(entitlementManager.isPro ? "批量导入已解锁" : "Pro 支持多文件批量队列")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(TSTheme.aiGradient, in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .padding(.horizontal, 16)
                    .background(TSTheme.cardSurfaceGradient, in: RoundedRectangle(cornerRadius: TSTheme.radiusLarge, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: TSTheme.radiusLarge, style: .continuous)
                            .strokeBorder(
                                TSTheme.aiIndigo.opacity(0.45),
                                style: StrokeStyle(lineWidth: 1.4, dash: [7, 5])
                            )
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Options Card

    private var optionsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("转录与归档选项")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(TSTheme.inkPrimary)

            HStack {
                Label("目标语言", systemImage: "globe")
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkPrimary)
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
                    .font(.subheadline)
                    .tint(TSTheme.aiIndigo)
                    .disabled(isProcessing)
            }

            if modelManager.activeLLMModel != nil {
                Toggle("导入后自动本地 AI 修正", isOn: $modelManager.autoCorrectionEnabled)
                    .font(.subheadline)
                    .tint(TSTheme.aiIndigo)
                    .disabled(isProcessing)
            }

            Divider()

            HStack {
                Label("保存到文件夹", systemImage: "folder")
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                Picker("保存到文件夹", selection: $destinationFolderID) {
                    Text("未归档").tag(UUID?.none)
                    ForEach(transcriptStore.folders) { folder in
                        Text(folder.name).tag(Optional(folder.id))
                    }
                }
                .labelsHidden()
            }

            HStack {
                Label("预设标签", systemImage: "tag")
                    .font(.subheadline)
                    .foregroundStyle(TSTheme.inkPrimary)
                Spacer()
                TextField("用逗号分隔，如：会议, 产品", text: $destinationTags)
                    .font(.subheadline)
                    .multilineTextAlignment(.trailing)
            }

            Toggle("导入后离线区分说话人", isOn: $autoDiarize)
                .font(.subheadline)
                .tint(TSTheme.warmAmber)

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "info.circle.fill")
                    .font(.caption)
                    .foregroundStyle(TSTheme.aiIndigo)
                    .padding(.top, 2)
                Text("在「语音备忘录」「文件」或微信中点击分享 → 打开方式 → 选择「声记」即可直接送入转录队列。")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
                    .lineSpacing(3)
            }
            .padding(10)
            .background(TSTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 12))
        }
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16)
    }

    // MARK: - Completed Records Card

    private var completedListCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("本次已完成", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(TSTheme.privacyGreen)
                Spacer()
                Text("\(completedRecords.count) 条")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(TSTheme.inkSecondary)
            }

            VStack(spacing: 8) {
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
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(TSTheme.privacyGreen.opacity(0.12))
                                    .frame(width: 36, height: 36)
                                Image(systemName: "doc.text.fill")
                                    .font(.subheadline)
                                    .foregroundStyle(TSTheme.privacyGreen)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(record.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(TSTheme.inkPrimary)
                                    .lineLimit(1)
                                Text("\(TranscriptExporter.formatClock(record.duration)) · \(ModelCatalog.languageLabel(for: record.languageCode))")
                                    .font(.caption)
                                    .foregroundStyle(TSTheme.inkSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(TSTheme.inkTertiary)
                        }
                        .padding(10)
                        .background(TSTheme.surfaceSecondary.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .tsCardStyle(cornerRadius: TSTheme.radiusMedium, padding: 16)
    }

    private var emptyModelCard: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(TSTheme.aiIndigo.opacity(0.12))
                    .frame(width: 60, height: 60)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title)
                    .foregroundStyle(TSTheme.aiIndigo)
            }
            Text("尚未安装离线语音模型")
                .font(.headline)
                .foregroundStyle(TSTheme.inkPrimary)
            Text("请先下载至少一个语音语言包，即可离线导入本地音视频或苹果语音备忘录。")
                .font(.subheadline)
                .foregroundStyle(TSTheme.inkSecondary)
                .multilineTextAlignment(.center)
            Button("前往下载模型") { openModelsTab() }
                .buttonStyle(TSGradientButtonStyle())
        }
        .frame(maxWidth: .infinity)
        .tsCardStyle(cornerRadius: TSTheme.radiusLarge, padding: 24)
    }

    // MARK: - Import Pipeline (Preserved)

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
                    TSHaptics.notify(.success)
                }
            }
        )
        batchTotal = importQueue.total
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
