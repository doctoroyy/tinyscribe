import SwiftUI
import UniformTypeIdentifiers

struct ImportView: View {
    let engine: TinyASREngine
    @Bindable var modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let openModelsTab: () -> Void

    @State private var showPicker = false
    @State private var useAutoDetect = false
    @State private var isProcessing = false
    @State private var statusText = ""
    @State private var progress: Double = 0
    @State private var decodedPosition: Double = 0
    @State private var detectedLanguageInfo: String?
    @State private var errorMessage: String?
    @State private var completedRecord: TranscriptRecord?
    @State private var activeTask: Task<Void, Never>?

    private let supportedTypes: [UTType] = [.audio, .movie, .mpeg4Audio, .mp3, .wav, .mpeg4Movie, .quickTimeMovie]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if modelManager.installedLanguages.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(.blue)
                            Text("尚未安装语音模型")
                                .font(.headline)
                            Text("请先在「模型与设置」页下载至少一个语言模型。")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Button("前往下载模型") { openModelsTab() }
                                .buttonStyle(.borderedProminent)
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    } else {
                        // Language & AI correction options card
                        VStack(alignment: .leading, spacing: 14) {
                            Text("识别与修正设置")
                                .font(.headline)

                            if modelManager.hasLID && modelManager.installedLanguages.count > 1 {
                                Toggle("自动检测语种 (TinyLID)", isOn: $useAutoDetect)
                                    .disabled(isProcessing)
                            }

                            if !useAutoDetect {
                                Picker("识别语言", selection: $modelManager.selectedLanguageCode) {
                                    ForEach(modelManager.installedLanguages, id: .self) { code in
                                        Text("\(ModelCatalog.languageLabel(for: code)) (\(code))").tag(code)
                                    }
                                }
                                .pickerStyle(.menu)
                                .disabled(isProcessing)
                            }

                            Divider()

                            if let llm = modelManager.activeLLMModel {
                                Toggle("转录后自动 AI 修正（\(llm.shortName)）", isOn: $modelManager.autoCorrectionEnabled)
                                    .disabled(isProcessing)
                                if modelManager.autoCorrectionEnabled {
                                    Picker("修正模式", selection: $modelManager.defaultCorrectionMode) {
                                        ForEach(CorrectionMode.allCases) { mode in
                                            Text(mode.titleZH).tag(mode)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .disabled(isProcessing)
                                }
                            } else {
                                HStack {
                                    Label("下载本地大模型可自动修正错别字", systemImage: "sparkles")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Button("去下载") { openModelsTab() }
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                        .padding()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))

                        // Import trigger card
                        VStack(spacing: 16) {
                            if isProcessing {
                                ProgressView(value: progress)
                                    .progressViewStyle(.linear)
                                Text(statusText)
                                    .font(.subheadline.weight(.medium))
                                if decodedPosition > 0 && !correctionService.isCorrecting {
                                    Text("已转录至 \(TranscriptExporter.formatClock(decodedPosition))")
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if let info = detectedLanguageInfo {
                                    Text(info)
                                        .font(.caption)
                                        .foregroundStyle(.blue)
                                }
                                Button("取消", role: .destructive) {
                                    activeTask?.cancel()
                                    isProcessing = false
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Image(systemName: "waveform.badge.plus")
                                    .font(.system(size: 46))
                                    .foregroundStyle(Color.accentColor)
                                Text("导入音频或视频文件")
                                    .font(.title3.weight(.semibold))
                                Text("支持 M4A、MP3、WAV、MP4、MOV 等常见格式，采用有界内存分段离线转录，长录音同样流畅。")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                Button {
                                    showPicker = true
                                } label: {
                                    Label("选择文件", systemImage: "folder.fill")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.large)
                            }
                        }
                        .padding(24)
                        .frame(maxWidth: .infinity)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("文件导入转录")
            .fileImporter(
                isPresented: $showPicker,
                allowedContentTypes: supportedTypes,
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let url = urls.first {
                        activeTask = Task { await processImportedFile(url) }
                    }
                case .failure(let err):
                    errorMessage = err.localizedDescription
                }
            }
            .alert("导入失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .navigationDestination(item: $completedRecord) { record in
                TranscriptDetailView(
                    record: record,
                    transcriptStore: transcriptStore,
                    modelManager: modelManager,
                    correctionService: correctionService,
                    openModelsTab: openModelsTab
                )
            }
        }
    }

    private func processImportedFile(_ sourceURL: URL) async {
        isProcessing = true
        progress = 0.02
        decodedPosition = 0
        detectedLanguageInfo = nil
        statusText = "正在解码音频为 16 kHz PCM…"

        let secured = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if secured { sourceURL.stopAccessingSecurityScopedResource() }
            isProcessing = false
            activeTask = nil
        }

        do {
            let ext = sourceURL.pathExtension.isEmpty ? "m4a" : sourceURL.pathExtension
            let (savedName, savedURL) = transcriptStore.newRecordingURL(extension: ext)
            try? FileManager.default.copyItem(at: sourceURL, to: savedURL)

            let decoded = try await AudioFileImporter.decodeTo16kMonoPCM(url: sourceURL)
            try Task.checkCancellation()
            progress = 0.12

            var targetLang = modelManager.selectedLanguageCode
            if useAutoDetect && modelManager.hasLID && modelManager.installedLanguages.count > 1 {
                statusText = "正在自动检测语种…"
                try await engine.loadLanguageID(lidURL: modelManager.lidURL, vadURL: modelManager.hasVAD ? modelManager.vadURL : nil)
                if let detected = await engine.detectLanguage(pcm16k: decoded.samples16k, candidates: modelManager.installedLanguages) {
                    targetLang = detected.language
                    let pct = Int((detected.probability * 100).rounded())
                    detectedLanguageInfo = "检测到语种：\(ModelCatalog.languageLabel(for: targetLang)) (\(pct)%)"
                }
            }

            guard let spec = modelManager.modelSpec(supporting: targetLang), modelManager.hasVAD else {
                throw TinyASRError.modelNotLoaded
            }

            statusText = "正在加载 \(ModelCatalog.languageLabel(for: targetLang)) 模型…"
            let paraURL = (modelManager.autoParagraphEnabled && modelManager.hasPara) ? modelManager.paraURL : nil
            try await engine.loadModel(
                asrURL: modelManager.modelURL(for: spec),
                vadURL: modelManager.vadURL,
                paraURL: paraURL
            )

            let willAutoCorrect = modelManager.autoCorrectionEnabled && modelManager.activeLLMModel != nil
            let asrWeight = willAutoCorrect ? 0.65 : 0.85

            statusText = "正在端侧离线转录…"
            let words = try await engine.transcribeFile(
                pcm16k: decoded.samples16k,
                language: targetLang,
                beam: UInt32(modelManager.beamWidth),
                context: modelManager.currentContextBias
            ) { fraction, pos in
                Task { @MainActor in
                    self.progress = 0.15 + asrWeight * fraction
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
            transcriptStore.save(record)

            if willAutoCorrect,
               !record.fullText.isEmpty,
               let llm = modelManager.activeLLMModel,
               let llmURL = modelManager.activeLLMModelURL {
                let mode = modelManager.defaultCorrectionMode
                let result = try await correctionService.correct(
                    text: record.fullText,
                    mode: mode,
                    model: llm,
                    modelURL: llmURL
                ) { frac, msg in
                    self.progress = 0.80 + 0.20 * frac
                    self.statusText = msg
                }
                record.applyCorrection(result)
                transcriptStore.save(record)
            }

            completedRecord = record
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
