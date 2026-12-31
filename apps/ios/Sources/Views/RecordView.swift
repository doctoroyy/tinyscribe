import SwiftUI

struct RecordView: View {
    let engine: TinyASREngine
    @Bindable var modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let openModelsTab: () -> Void

    @State private var captureService = AudioCaptureService()
    @State private var isRecording = false
    @State private var isPreparing = false
    @State private var elapsedSeconds: Double = 0
    @State private var timer: Timer?
    @State private var levelHistory: [Float] = Array(repeating: 0.06, count: 32)
    @State private var committedWords: [TimedWord] = []
    @State private var partialWords: [TimedWord] = []
    @State private var currentRecordingFileName: String?
    @State private var errorMessage: String?
    @State private var savedRecord: TranscriptRecord?
    @State private var chunkQueue: AsyncStream<[Float]>.Continuation?
    @State private var consumerTask: Task<Void, Never>?
    @State private var postCorrectionTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if !modelManager.isReady(for: modelManager.selectedLanguageCode) {
                    missingModelBanner
                }

                // Language & Engine status bar
                HStack {
                    if !modelManager.installedLanguages.isEmpty {
                        Menu {
                            ForEach(modelManager.installedLanguages, id: \.self) { code in
                                Button {
                                    modelManager.selectedLanguageCode = code
                                } label: {
                                    HStack {
                                        Text("\(ModelCatalog.languageLabel(for: code)) (\(code))")
                                        if code == modelManager.selectedLanguageCode {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "globe")
                                Text(ModelCatalog.languageLabel(for: modelManager.selectedLanguageCode))
                                    .fontWeight(.medium)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.ultraThinMaterial, in: Capsule())
                        }
                        .disabled(isRecording || isPreparing || correctionService.isCorrecting)
                    } else {
                        Label("未安装语音模型", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    if let llm = modelManager.activeLLMModel {
                        Button {
                            modelManager.autoCorrectionEnabled.toggle()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "sparkles")
                                Text(modelManager.autoCorrectionEnabled ? "自动修正: \(llm.shortName)" : "自动修正已关")
                                    .lineLimit(1)
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                modelManager.autoCorrectionEnabled ? Color.indigo.opacity(0.16) : Color(.tertiarySystemFill),
                                in: Capsule()
                            )
                            .foregroundStyle(modelManager.autoCorrectionEnabled ? .indigo : .secondary)
                        }
                        .disabled(isRecording || isPreparing || correctionService.isCorrecting)
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(isRecording ? Color.red : Color.green.opacity(0.8))
                                .frame(width: 8, height: 8)
                            Text(isRecording ? TranscriptExporter.formatClock(elapsedSeconds) : "端侧离线")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal)

                // Live AI post-correction banner
                if correctionService.isCorrecting {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Label(correctionService.statusMessage, systemImage: "sparkles")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.indigo)
                            Spacer()
                            Button("跳过") {
                                postCorrectionTask?.cancel()
                            }
                            .font(.caption.weight(.semibold))
                        }
                        ProgressView(value: correctionService.progress)
                        if !correctionService.streamingPreview.isEmpty {
                            Text(correctionService.streamingPreview)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .lineLimit(4)
                        }
                    }
                    .padding(12)
                    .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 14))
                    .padding(.horizontal)
                }

                // Live transcript canvas
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if committedWords.isEmpty && partialWords.isEmpty {
                                VStack(spacing: 12) {
                                    Image(systemName: "waveform.and.mic")
                                        .font(.system(size: 44))
                                        .foregroundStyle(.secondary.opacity(0.6))
                                    Text(isRecording ? "正在聆听，请开始说话…" : "点击下方按钮开始离线实时语音转录")
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                    if !modelManager.hasAnyLLMInstalled {
                                        Button {
                                            openModelsTab()
                                        } label: {
                                            Label("下载本地 Qwen 模型开启 AI 纠错", systemImage: "sparkles")
                                                .font(.caption.weight(.medium))
                                        }
                                        .buttonStyle(.bordered)
                                        .tint(.indigo)
                                        .padding(.top, 4)
                                    }
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.top, 80)
                            } else {
                                let committedText = WordAssembler.assembleText(from: committedWords)
                                let partialText = WordAssembler.assembleText(from: partialWords)
                                Text(committedText)
                                    .font(.title3)
                                    .foregroundStyle(.primary)
                                    .textSelection(.enabled)
                                + Text(partialText.isEmpty ? "" : (committedText.isEmpty ? partialText : " " + partialText))
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Color.clear.frame(height: 1).id("bottom")
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                    .padding(.horizontal)
                    .onChange(of: committedWords.count) { _, _ in
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                    .onChange(of: partialWords.count) { _, _ in
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }

                // Waveform + timer
                VStack(spacing: 6) {
                    WaveformView(levels: levelHistory, isActive: isRecording)
                        .frame(height: 44)
                        .padding(.horizontal, 24)
                    if isRecording {
                        Text(TranscriptExporter.formatClock(elapsedSeconds))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.red)
                    }
                }

                // Record / Stop button
                HStack(spacing: 24) {
                    Button {
                        Task {
                            if isRecording {
                                await stopRecording()
                            } else {
                                await startRecording()
                            }
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .fill(isRecording ? Color.red : Color.accentColor)
                                .frame(width: 74, height: 74)
                                .shadow(color: (isRecording ? Color.red : Color.accentColor).opacity(0.35), radius: 10, y: 4)
                            if isPreparing {
                                ProgressView()
                                    .tint(.white)
                            } else if isRecording {
                                RoundedRectangle(cornerRadius: 6)
                                    .fill(.white)
                                    .frame(width: 24, height: 24)
                            } else {
                                Image(systemName: "mic.fill")
                                    .font(.system(size: 30, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                    }
                    .disabled(isPreparing || correctionService.isCorrecting || !modelManager.isReady(for: modelManager.selectedLanguageCode))
                }
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("声记 TinyScribe")
            .navigationBarTitleDisplayMode(.inline)
            .alert("录音失败", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .navigationDestination(item: $savedRecord) { record in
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

    private var missingModelBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("请先下载语音识别模型")
                    .font(.subheadline.weight(.semibold))
                Text("首次使用请在「模型与设置」下载中文或其他语言包（约 35 MB）。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("去下载") { openModelsTab() }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
        }
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
        .padding(.horizontal)
    }

    private func startRecording() async {
        guard let spec = modelManager.modelSpec(supporting: modelManager.selectedLanguageCode),
              modelManager.hasVAD else {
            openModelsTab()
            return
        }

        isPreparing = true
        defer { isPreparing = false }

        do {
            let granted = await captureService.requestMicrophonePermission()
            guard granted else {
                errorMessage = "未获得麦克风权限，请在系统设置中允许「声记 TinyScribe」访问麦克风。"
                return
            }

            let paraURL = (modelManager.autoParagraphEnabled && modelManager.hasPara) ? modelManager.paraURL : nil
            try await engine.loadModel(
                asrURL: modelManager.modelURL(for: spec),
                vadURL: modelManager.vadURL,
                paraURL: paraURL
            )
            try await engine.startLiveSession(
                language: modelManager.selectedLanguageCode,
                beam: UInt32(modelManager.beamWidth),
                context: modelManager.currentContextBias
            )

            committedWords = []
            partialWords = []
            elapsedSeconds = 0

            let (fileName, fileURL) = transcriptStore.newRecordingURL(extension: "m4a")
            currentRecordingFileName = fileName

            let (stream, continuation) = AsyncStream<[Float]>.makeStream()
            chunkQueue = continuation
            consumerTask = Task {
                for await samples in stream {
                    let update = await engine.pushAudio(samples: samples)
                    await MainActor.run {
                        if !update.committed.isEmpty {
                            self.committedWords = update.committed
                        }
                        self.partialWords = update.partial
                    }
                }
            }

            try captureService.start(
                recordingFileURL: fileURL,
                onPCMChunk: { samples in
                    continuation.yield(samples)
                },
                onLevel: { level in
                    Task { @MainActor in
                        self.levelHistory.removeFirst()
                        self.levelHistory.append(level)
                    }
                }
            )

            isRecording = true
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
                Task { @MainActor in
                    self.elapsedSeconds += 0.25
                }
            }
        } catch {
            errorMessage = error.localizedDescription
            chunkQueue?.finish()
            chunkQueue = nil
            consumerTask?.cancel()
            consumerTask = nil
        }
    }

    private func stopRecording() async {
        timer?.invalidate()
        timer = nil
        captureService.stop()
        isRecording = false
        isPreparing = true

        chunkQueue?.finish()
        chunkQueue = nil
        if let task = consumerTask {
            await task.value
            consumerTask = nil
        }

        let finalWords = await engine.finishLiveSession()
        committedWords = finalWords
        partialWords = []
        levelHistory = Array(repeating: 0.06, count: 32)
        isPreparing = false

        let assembled = WordAssembler.assembleText(from: finalWords)
        guard !assembled.isEmpty || elapsedSeconds >= 0.5 else { return }

        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        let title = assembled.isEmpty
            ? "录音 \(df.string(from: Date()))"
            : String(assembled.prefix(24)).replacingOccurrences(of: "\n", with: " ")

        var record = TranscriptRecord(
            title: title,
            duration: max(elapsedSeconds, finalWords.last?.end ?? 0),
            languageCode: modelManager.selectedLanguageCode,
            sourceType: .microphone,
            audioFileName: currentRecordingFileName,
            words: finalWords
        )
        transcriptStore.save(record)

        // Optional automatic on-device LLM correction right after recording stops
        if modelManager.autoCorrectionEnabled,
           !assembled.isEmpty,
           let llm = modelManager.activeLLMModel,
           let llmURL = modelManager.activeLLMModelURL {
            let mode = modelManager.defaultCorrectionMode
            let task = Task {
                do {
                    let result = try await correctionService.correct(
                        text: assembled,
                        mode: mode,
                        model: llm,
                        modelURL: llmURL
                    )
                    record.applyCorrection(result)
                    transcriptStore.save(record)
                } catch is CancellationError {
                    // User skipped correction; raw record is already saved
                } catch {
                    // Keep raw record intact even if LLM fails
                    errorMessage = "原始转写已保存，但 AI 自动修正失败：\(error.localizedDescription)"
                }
            }
            postCorrectionTask = task
            await task.value
            postCorrectionTask = nil
        }

        savedRecord = record
    }
}

struct WaveformView: View {
    let levels: [Float]
    let isActive: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(isActive ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: 4, height: max(6, CGFloat(level) * 42))
                    .animation(.easeOut(duration: 0.1), value: level)
            }
        }
    }
}
