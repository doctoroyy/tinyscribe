import SwiftUI
import UIKit

struct RecordView: View {
    let engine: TinyASREngine
    @Bindable var modelManager: ModelManager
    let transcriptStore: TranscriptStore
    let correctionService: TranscriptCorrectionService
    let vocabularyStore: CustomVocabularyStore
    let promptStore: CustomPromptStore
    @Bindable var entitlementManager: EntitlementManager
    let actionBus: AppActionBus
    let openModelsTab: () -> Void

    @State private var captureService = AudioCaptureService()
    @State private var isRecording = false
    @State private var isUserPaused = false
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
    @State private var recordingClock = RecordingClock()
    @State private var captureState: AudioCaptureState = .idle
    @State private var showToolsSheet = false
    @State private var showPaywall = false
    @State private var paywallFeature: ProFeature?
    @Environment(\.scenePhase) private var scenePhase

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = modelManager.selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private var activeCorrectionLabel: String {
        activeCustomPrompt?.name ?? modelManager.defaultCorrectionMode.titleZH
    }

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
                        .disabled(isRecording || isPreparing)
                    } else {
                        Label("未安装语音模型", systemImage: "exclamationmark.triangle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.orange)
                    }

                    Spacer()

                    HStack(spacing: 6) {
                        Circle()
                            .fill(isRecording ? Color.red : Color.green.opacity(0.8))
                            .frame(width: 8, height: 8)
                        Text(isRecording ? TranscriptExporter.formatClock(elapsedSeconds) : "端侧离线")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal)

                autoCorrectionPill

                if isRecording {
                    recordingBackgroundStatus
                }

                if correctionService.isCorrecting {
                    postCorrectionBanner
                }

                // Live transcript display
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            if committedWords.isEmpty && partialWords.isEmpty {
                                Text(isRecording ? "正在聆听，请开始说话…" : "点击下方按钮开始端侧离线实时语音转录\n所有语音数据均在本地处理，不上传云端")
                                    .font(.body)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.top, 24)
                            } else {
                                liveTranscriptText
                                    .font(.title3)
                                    .lineSpacing(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .textSelection(.enabled)
                            }
                            Color.clear.frame(height: 1).id("bottom")
                        }
                        .padding()
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .padding(.horizontal)
                    .onChange(of: committedWords.count) { _, _ in
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                    .onChange(of: partialWords.count) { _, _ in
                        withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }

                // Live audio waveform bars
                WaveformView(levels: levelHistory, isActive: isRecording)
                    .frame(height: 44)
                    .padding(.horizontal, 24)

                // Record / Stop button
                VStack(spacing: 8) {
                    Button {
                        if isRecording {
                            Task { await stopRecording() }
                        } else {
                            Task { await startRecording() }
                        }
                    } label: {
                        ZStack {
                            Circle()
                                .stroke(isRecording ? Color.red.opacity(0.35) : Color.accentColor.opacity(0.25), lineWidth: 5)
                                .frame(width: 84, height: 84)
                            if isPreparing {
                                ProgressView()
                            } else if isRecording {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.red)
                                    .frame(width: 30, height: 30)
                            } else {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 66, height: 66)
                            }
                        }
                    }
                    .disabled(isPreparing || (!isRecording && !modelManager.isReady(for: modelManager.selectedLanguageCode)))
                    .accessibilityLabel(isRecording ? "停止录制" : "开始录制")

                    Text(isRecording ? "点击停止并保存" : "实时语音转录")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if isRecording {
                        Button {
                            if isUserPaused {
                                captureService.resumeByUser()
                            } else {
                                captureService.pauseByUser()
                            }
                            isUserPaused = captureService.isUserPaused
                        } label: {
                            Label(isUserPaused ? "继续录音" : "暂停录音", systemImage: isUserPaused ? "play.fill" : "pause.fill")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
                .padding(.bottom, 12)
            }
            .navigationTitle("声记 TinyScribe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showToolsSheet = true
                    } label: {
                        Image(systemName: "character.book.closed")
                    }
                    .accessibilityLabel("词库与提示词")
                }
            }
            .alert("提示", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("确定", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            .sheet(isPresented: $showToolsSheet) {
                NavigationStack {
                    VocabularyAndPromptsView(
                        vocabularyStore: vocabularyStore,
                        promptStore: promptStore,
                        entitlementManager: entitlementManager,
                        initialTab: .vocabulary,
                        isPresentedInSheet: true
                    )
                }
            }
            .sheet(isPresented: $showPaywall) {
                PaywallView(
                    entitlementManager: entitlementManager,
                    highlightFeature: paywallFeature
                )
            }
            .navigationDestination(item: $savedRecord) { record in
                TranscriptDetailView(
                    record: record,
                    transcriptStore: transcriptStore,
                    modelManager: modelManager,
                    correctionService: correctionService,
                    vocabularyStore: vocabularyStore,
                    promptStore: promptStore,
                    entitlementManager: entitlementManager,
                    openModelsTab: openModelsTab
                )
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, isRecording {
                    captureService.recoverIfNeeded()
                    elapsedSeconds = recordingClock.elapsed()
                }
            }
            .onAppear {
                consumePendingIntentIfNeeded()
            }
            .onChange(of: actionBus.pendingStartRecordingToken) { _, _ in
                consumePendingIntentIfNeeded()
            }
        }
    }

    private func consumePendingIntentIfNeeded() {
        guard let token = actionBus.pendingStartRecordingToken else { return }
        actionBus.consumeStartRecordingToken(token)
        guard !isRecording, !isPreparing else { return }
        Task { await startRecording() }
    }

    private var autoCorrectionPill: some View {
        HStack(spacing: 8) {
            if let llm = modelManager.activeLLMModel {
                Button {
                    modelManager.autoCorrectionEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: modelManager.autoCorrectionEnabled ? "sparkles" : "sparkles.rectangle.stack")
                        Text(modelManager.autoCorrectionEnabled ? "自动 AI 修正" : "已关自动修正")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        (modelManager.autoCorrectionEnabled ? Color.indigo : Color.secondary).opacity(0.14),
                        in: Capsule()
                    )
                    .foregroundStyle(modelManager.autoCorrectionEnabled ? .indigo : .secondary)
                }
                .buttonStyle(.plain)

                Menu {
                    Section("内置修正模式") {
                        ForEach(CorrectionMode.allCases) { mode in
                            Button {
                                modelManager.defaultCorrectionMode = mode
                                modelManager.selectedCustomPromptID = nil
                            } label: {
                                Label(mode.titleZH, systemImage: mode.systemImage)
                            }
                        }
                    }

                    if !promptStore.prompts.isEmpty {
                        Section(entitlementManager.isPro ? "自定义提示词" : "自定义提示词 (Pro)") {
                            ForEach(promptStore.prompts) { item in
                                Button {
                                    if entitlementManager.isPro {
                                        modelManager.selectedCustomPromptID = item.id
                                    } else {
                                        paywallFeature = .customPrompts
                                        showPaywall = true
                                    }
                                } label: {
                                    Label(item.name, systemImage: item.systemImage)
                                }
                            }
                        }
                    }

                    Divider()

                    Button {
                        showToolsSheet = true
                    } label: {
                        Label("管理词库与提示词…", systemImage: "slider.horizontal.3")
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(activeCorrectionLabel)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2)
                    }
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: Capsule())
                }

                Spacer()

                Text(llm.shortName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Button {
                    openModelsTab()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .foregroundStyle(.indigo)
                        Text("下载本地大模型，开启 AI 转写纠错")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary)
                        Spacer()
                        Text("去下载")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.indigo)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }

    private var recordingBackgroundStatus: some View {
        let message: String = {
            if isUserPaused {
                return "录音已暂停，点击继续录音恢复录制"
            }
            switch captureState {
            case .interrupted:
                return "录音被系统中断，中断结束后将自动继续"
            case .recovering:
                return "正在恢复麦克风录音…"
            case .recording, .idle:
                return "支持切后台与锁屏持续录音转写"
            }
        }()
        return HStack(spacing: 6) {
            Image(systemName: captureState == .interrupted ? "pause.circle.fill" : "waveform.circle.fill")
                .foregroundStyle(captureState == .interrupted ? .orange : .red)
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal)
    }

    private var postCorrectionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView()
                    .scaleEffect(0.8)
                Text(correctionService.statusMessage)
                    .font(.caption.weight(.medium))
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

    private var liveTranscriptText: Text {
        let committedStr = WordAssembler.assembleText(from: committedWords)
        let partialStr = WordAssembler.assembleText(from: partialWords)
        if committedStr.isEmpty {
            return Text(partialStr).foregroundColor(.secondary).italic()
        } else if partialStr.isEmpty {
            return Text(committedStr).foregroundColor(.primary)
        } else {
            return Text(committedStr).foregroundColor(.primary)
                + Text(" ")
                + Text(partialStr).foregroundColor(.secondary).italic()
        }
    }

    private var missingModelBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.title2)
                .foregroundStyle(.blue)
            VStack(alignment: .leading, spacing: 2) {
                Text("请先下载离线语音模型")
                    .font(.subheadline.weight(.semibold))
                Text("中文模型约 35 MB，下载后全程离线运行")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("去下载") {
                openModelsTab()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(12)
        .background(Color.blue.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal)
    }

    private func startRecording() async {
        errorMessage = nil
        let lang = modelManager.selectedLanguageCode
        guard let spec = modelManager.modelSpec(supporting: lang), modelManager.hasVAD else {
            errorMessage = "当前语言模型尚未下载，请前往「模型与设置」页下载。"
            return
        }

        isPreparing = true
        defer { isPreparing = false }

        let granted = await AudioCaptureService.requestPermission()
        guard granted else {
            errorMessage = AudioCaptureError.permissionDenied.localizedDescription
            return
        }

        do {
            let paraURL = (modelManager.autoParagraphEnabled && modelManager.hasPara) ? modelManager.paraURL : nil
            try await engine.loadModel(
                asrURL: modelManager.modelURL(for: spec),
                vadURL: modelManager.vadURL,
                paraURL: paraURL
            )
            let bias = modelManager.contextBias(incorporating: vocabularyStore, isPro: entitlementManager.isPro)
            try await engine.startLiveSession(
                language: lang,
                beam: UInt32(modelManager.beamWidth),
                lowCPU: false,
                context: bias
            )

            let (fileName, fileURL) = transcriptStore.newRecordingURL(extension: "m4a")
            currentRecordingFileName = fileName
            committedWords = []
            partialWords = []
            elapsedSeconds = 0

            let (stream, continuation) = AsyncStream<[Float]>.makeStream()
            chunkQueue = continuation
            consumerTask = Task {
                for await samples in stream {
                    let update = await engine.pushAudioChunk(samples)
                    await MainActor.run {
                        self.committedWords = update.committedWords
                        self.partialWords = update.partialWords
                    }
                }
            }

            try captureService.start(
                recordingURL: fileURL,
                onPCMChunk: { chunk in
                    continuation.yield(chunk)
                },
                onLevel: { level in
                    Task { @MainActor in
                        guard UIApplication.shared.applicationState != .background else { return }
                        if levelHistory.count >= 32 { levelHistory.removeFirst() }
                        levelHistory.append(max(0.05, level))
                    }
                }
            )

            isRecording = true
            isUserPaused = false
            captureState = .recording
            recordingClock = RecordingClock()
            recordingClock.resume()
            RecordingLiveActivityManager.shared.start()
            captureService.onStateChange = { state, message in
                guard isRecording else { return }
                captureState = state
                if state == .recording {
                    recordingClock.resume()
                } else {
                    recordingClock.pause()
                }
                elapsedSeconds = recordingClock.elapsed()
                RecordingLiveActivityManager.shared.update(isPaused: state != .recording, elapsed: elapsedSeconds)
                if let message { errorMessage = message }
            }
            let recordingTimer = Timer(timeInterval: 0.2, repeats: true) { _ in
                Task { @MainActor in
                    guard isRecording else { return }
                    elapsedSeconds = recordingClock.elapsed()
                }
            }
            RunLoop.main.add(recordingTimer, forMode: .common)
            timer = recordingTimer
        } catch {
            _ = await engine.finishLiveSession()
            errorMessage = error.localizedDescription
            chunkQueue?.finish()
            chunkQueue = nil
            consumerTask?.cancel()
            consumerTask = nil
        }
    }

    private func stopRecording() async {
        guard isRecording else { return }
        let saveLease = BackgroundTaskLease(name: "TinyScribe.FinalizeRecording")
        defer { saveLease.end() }

        timer?.invalidate()
        timer = nil
        recordingClock.pause()
        elapsedSeconds = recordingClock.elapsed()
        captureService.onStateChange = nil
        captureService.stop()
        isRecording = false
        isUserPaused = false
        captureState = .idle
        RecordingLiveActivityManager.shared.end()
        isPreparing = true
        defer { isPreparing = false }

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

        // Optional automatic on-device LLM correction right after recording stops.
        if modelManager.autoCorrectionEnabled,
           !assembled.isEmpty,
           let llm = modelManager.activeLLMModel,
           let llmURL = modelManager.activeLLMModelURL {
            if entitlementManager.hasAccess(to: .unlimitedCorrections) {
                let mode = modelManager.defaultCorrectionMode
                let custom = activeCustomPrompt
                let vocab = entitlementManager.isPro ? vocabularyStore : nil
                correctionService.adoptFinalizationLease(saveLease)
                let task = Task {
                    do {
                        let result = try await correctionService.correct(
                            text: assembled,
                            mode: mode,
                            model: llm,
                            modelURL: llmURL,
                            customPrompt: custom,
                            vocabulary: vocab
                        )
                        entitlementManager.consumeCorrectionQuotaIfNeeded()
                        if let latest = transcriptStore.records.first(where: { $0.id == record.id }) {
                            record.folderID = latest.folderID
                            record.tags = latest.tags
                            record.isPinned = latest.isPinned
                            for previous in latest.segments {
                                if let index = record.segments.firstIndex(where: { $0.id == previous.id }) {
                                    record.segments[index].speakerID = previous.speakerID
                                    record.segments[index].speakerLabel = previous.speakerLabel
                                }
                            }
                        }
                        record.applyCorrection(result)
                        transcriptStore.save(record)
                    } catch is CancellationError {
                        // User skipped correction; raw record is already saved.
                    } catch {
                        errorMessage = "原始转写已保存，但 AI 自动修正失败：\(error.localizedDescription)"
                    }
                }
                postCorrectionTask = task
                await task.value
                postCorrectionTask = nil
                correctionService.adoptFinalizationLease(nil)
            } else {
                errorMessage = "原始转写已保存。今日免费本地 AI 修正次数（\(entitlementManager.quotaTracker.dailyLimit) 次）已用完，升级 Pro 可无限次修正。"
            }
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
