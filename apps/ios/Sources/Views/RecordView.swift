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
    @State private var levelHistory: [Float] = Array(repeating: 0.06, count: 60)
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
    @State private var pulseActive = false
    @Environment(\.scenePhase) private var scenePhase

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = modelManager.selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private var activeCorrectionLabel: String {
        activeCustomPrompt?.name ?? modelManager.defaultCorrectionMode.titleZH
    }

    private var formattedTimer: String {
        let total = max(0, elapsedSeconds)
        let mins = Int(total) / 60
        let secs = Int(total) % 60
        let tenths = Int((total.truncatingRemainder(dividingBy: 1)) * 10)
        return String(format: "%02d:%02d.%d", mins, secs, tenths)
    }

    private var stageStatusText: String {
        if !isRecording {
            return "端侧离线就绪"
        }
        if isUserPaused {
            return "录音已暂停 · 点击继续恢复"
        }
        switch captureState {
        case .interrupted:
            return "系统中断中 · 结束后自动恢复"
        case .recovering:
            return "正在恢复麦克风…"
        case .recording, .idle:
            return "离线转写中 · 后台录音就绪"
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                stageBackground
                    .ignoresSafeArea()
                    .animation(.easeInOut(duration: 0.35), value: isRecording)

                VStack(spacing: 14) {
                    topControlStrip

                    if !modelManager.isReady(for: modelManager.selectedLanguageCode) {
                        missingModelBanner
                    }

                    if correctionService.isCorrecting {
                        postCorrectionBanner
                    }

                    // Hero Timer + Status Pill
                    VStack(spacing: 8) {
                        statusPill

                        Text(formattedTimer)
                            .font(.system(size: 48, weight: .light, design: .rounded).monospacedDigit())
                            .foregroundStyle(isRecording ? Color.white : TSTheme.inkPrimary)
                            .contentTransition(.numericText())
                    }
                    .padding(.top, 2)

                    // 60-Bar Symmetrical Studio Waveform
                    WaveformView(
                        levels: levelHistory,
                        isActive: isRecording && !isUserPaused && captureState != .interrupted,
                        isDarkStage: isRecording
                    )
                    .frame(height: 58)
                    .padding(.horizontal, 18)

                    // Live Scrolling Transcript Card
                    liveTranscriptCard

                    // Tactile Record Control Deck
                    controlDeck
                        .padding(.bottom, 86)
                }
                .padding(.top, 8)
            }
            .toolbar(.hidden, for: .navigationBar)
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
            .onChange(of: isRecording) { _, active in
                if active {
                    withAnimation(.easeInOut(duration: 1.15).repeatForever(autoreverses: true)) {
                        pulseActive = true
                    }
                } else {
                    pulseActive = false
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

    // MARK: - Studio Background

    @ViewBuilder
    private var stageBackground: some View {
        if isRecording {
            ZStack {
                TSTheme.studioCanvas
                RadialGradient(
                    colors: [
                        TSTheme.recordRed.opacity(isUserPaused ? 0.08 : 0.20),
                        Color.clear
                    ],
                    center: .bottom,
                    startRadius: 20,
                    endRadius: 360
                )
            }
        } else {
            TSTheme.canvas
        }
    }

    // MARK: - Top Control Strip

    private var topControlStrip: some View {
        HStack(spacing: 8) {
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
                    HStack(spacing: 5) {
                        Image(systemName: "globe")
                            .font(.caption.weight(.semibold))
                        Text(ModelCatalog.languageLabel(for: modelManager.selectedLanguageCode))
                            .font(.caption.weight(.semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .bold))
                    }
                    .foregroundStyle(isRecording ? .white.opacity(0.9) : TSTheme.inkPrimary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isRecording ? TSTheme.studioCard : TSTheme.surface)
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isRecording ? TSTheme.studioBorder : TSTheme.border, lineWidth: 0.8)
                    )
                }
                .disabled(isRecording || isPreparing)
            } else {
                TSBadge(text: "未安装语音模型", systemImage: "exclamationmark.triangle.fill", tint: TSTheme.warmAmber)
            }

            autoCorrectionChip

            Spacer()

            Button {
                TSHaptics.impact(.light)
                showToolsSheet = true
            } label: {
                Image(systemName: "character.book.closed")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isRecording ? .white.opacity(0.88) : TSTheme.inkPrimary)
                    .frame(width: 34, height: 34)
                    .background(isRecording ? TSTheme.studioCard : TSTheme.surface, in: Circle())
                    .overlay(
                        Circle().strokeBorder(isRecording ? TSTheme.studioBorder : TSTheme.border, lineWidth: 0.8)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("词库与提示词")
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder
    private var autoCorrectionChip: some View {
        if modelManager.activeLLMModel != nil {
            Menu {
                Toggle("结束后自动 AI 修正", isOn: $modelManager.autoCorrectionEnabled)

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
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                    Text(modelManager.autoCorrectionEnabled ? activeCorrectionLabel : "已关 AI 修正")
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(modelManager.autoCorrectionEnabled ? TSTheme.aiViolet : (isRecording ? .white.opacity(0.6) : TSTheme.inkSecondary))
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(
                    Capsule(style: .continuous)
                        .fill(modelManager.autoCorrectionEnabled ? TSTheme.aiIndigo.opacity(isRecording ? 0.22 : 0.12) : (isRecording ? TSTheme.studioCard : TSTheme.surface))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(modelManager.autoCorrectionEnabled ? TSTheme.aiIndigo.opacity(0.35) : (isRecording ? TSTheme.studioBorder : TSTheme.border), lineWidth: 0.8)
                )
            }
        } else {
            Button {
                openModelsTab()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                    Text("下载本地 AI")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(TSTheme.aiIndigo)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(TSTheme.aiIndigo.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: - Status Pill

    private var statusPill: some View {
        let dotColor: Color = {
            if !isRecording { return TSTheme.privacyGreen }
            if isUserPaused || captureState == .interrupted { return TSTheme.warmAmber }
            return TSTheme.recordRedBright
        }()

        return HStack(spacing: 7) {
            Circle()
                .fill(dotColor)
                .frame(width: 8, height: 8)
                .scaleEffect(isRecording && !isUserPaused && pulseActive ? 1.25 : 0.9)
            Text(stageStatusText)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isRecording ? Color.white.opacity(0.84) : TSTheme.inkSecondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule(style: .continuous)
                .fill(isRecording ? TSTheme.studioCard : TSTheme.surface)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(isRecording ? TSTheme.studioBorder : TSTheme.border, lineWidth: 0.8)
        )
    }

    // MARK: - Live Transcript Card

    private var liveTranscriptCard: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if committedWords.isEmpty && partialWords.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(isRecording ? "正在聆听，请开始说话…" : "准备好开始实时离线转写")
                                .font(.headline)
                                .foregroundStyle(isRecording ? Color.white.opacity(0.92) : TSTheme.inkPrimary)
                            Text(
                                isRecording
                                    ? "语音会在本机实时转化为文字，支持切后台与锁屏持续录制。"
                                    : "点击下方朱红录音键即可开始，所有语音与文本均 100% 留在本机，永不上传云端。"
                            )
                            .font(.subheadline)
                            .foregroundStyle(isRecording ? Color.white.opacity(0.56) : TSTheme.inkSecondary)
                            .lineSpacing(4)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 12)
                    } else {
                        liveTranscriptText
                            .font(.system(size: 18, weight: .regular))
                            .lineSpacing(7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(18)
            }
            .background(
                RoundedRectangle(cornerRadius: TSTheme.radiusLarge, style: .continuous)
                    .fill(isRecording ? AnyShapeStyle(TSTheme.studioCard) : AnyShapeStyle(TSTheme.cardSurfaceGradient))
            )
            .overlay(
                RoundedRectangle(cornerRadius: TSTheme.radiusLarge, style: .continuous)
                    .strokeBorder(isRecording ? TSTheme.studioBorder : TSTheme.border, lineWidth: 0.9)
            )
            .padding(.horizontal, 16)
            .onChange(of: committedWords.count) { _, _ in
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            .onChange(of: partialWords.count) { _, _ in
                withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
    }

    private var liveTranscriptText: Text {
        let committedStr = WordAssembler.assembleText(from: committedWords)
        let partialStr = WordAssembler.assembleText(from: partialWords)
        let mainColor: Color = isRecording ? .white : TSTheme.inkPrimary
        let partialColor: Color = isRecording ? TSTheme.aiViolet.opacity(0.95) : TSTheme.aiIndigo

        if committedStr.isEmpty {
            return Text(partialStr).foregroundColor(partialColor).italic()
        } else if partialStr.isEmpty {
            return Text(committedStr).foregroundColor(mainColor)
        } else {
            return Text(committedStr).foregroundColor(mainColor)
                + Text(" ")
                + Text(partialStr).foregroundColor(partialColor).italic()
        }
    }

    // MARK: - Tactile Control Deck

    private var controlDeck: some View {
        VStack(spacing: 10) {
            HStack(spacing: 28) {
                if isRecording {
                    Button {
                        TSHaptics.impact(.light)
                        if isUserPaused {
                            captureService.resumeByUser()
                        } else {
                            captureService.pauseByUser()
                        }
                        isUserPaused = captureService.isUserPaused
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: isUserPaused ? "play.fill" : "pause.fill")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 50, height: 50)
                                .background(TSTheme.studioCard, in: Circle())
                                .overlay(Circle().strokeBorder(TSTheme.studioBorder, lineWidth: 1))
                            Text(isUserPaused ? "继续" : "暂停")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.white.opacity(0.7))
                        }
                    }
                    .buttonStyle(.plain)
                }

                // Main Vermilion Record / Stop Button
                Button {
                    TSHaptics.impact(.medium)
                    if isRecording {
                        Task { await stopRecording() }
                    } else {
                        Task { await startRecording() }
                    }
                } label: {
                    ZStack {
                        if isRecording && !isUserPaused {
                            Circle()
                                .stroke(TSTheme.recordRedBright.opacity(pulseActive ? 0.14 : 0.34), lineWidth: 2)
                                .frame(width: pulseActive ? 104 : 90, height: pulseActive ? 104 : 90)
                            Circle()
                                .stroke(TSTheme.recordRedBright.opacity(pulseActive ? 0.25 : 0.50), lineWidth: 3)
                                .frame(width: 88, height: 88)
                        } else {
                            Circle()
                                .stroke(TSTheme.recordRed.opacity(0.24), lineWidth: 3.5)
                                .frame(width: 86, height: 86)
                        }

                        if isPreparing {
                            Circle()
                                .fill(TSTheme.recordRed.opacity(0.2))
                                .frame(width: 72, height: 72)
                            ProgressView()
                                .tint(isRecording ? .white : TSTheme.recordRed)
                        } else if isRecording {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(TSTheme.recordGradient)
                                .frame(width: 30, height: 30)
                                .shadow(color: TSTheme.recordRed.opacity(0.55), radius: 12, x: 0, y: 4)
                        } else {
                            Circle()
                                .fill(TSTheme.recordGradient)
                                .frame(width: 70, height: 70)
                                .shadow(color: TSTheme.recordRed.opacity(0.38), radius: 14, x: 0, y: 6)
                                .overlay(
                                    Image(systemName: "mic.fill")
                                        .font(.system(size: 26, weight: .semibold))
                                        .foregroundStyle(.white)
                                )
                        }
                    }
                    .frame(width: 106, height: 106)
                    .animation(.spring(response: 0.3, dampingFraction: 0.72), value: isRecording)
                }
                .buttonStyle(.plain)
                .disabled(isPreparing || (!isRecording && !modelManager.isReady(for: modelManager.selectedLanguageCode)))
                .accessibilityLabel(isRecording ? "停止录制" : "开始录制")

                if isRecording {
                    // Balancing spacer so main button stays dead-center
                    Color.clear.frame(width: 50, height: 50)
                }
            }

            Text(isRecording ? "点击红色方块停止并保存" : "点击开始端侧离线实时录制")
                .font(.caption.weight(.medium))
                .foregroundStyle(isRecording ? Color.white.opacity(0.56) : TSTheme.inkSecondary)
        }
    }

    // MARK: - Banners

    private var postCorrectionBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                ProgressView()
                    .scaleEffect(0.8)
                    .tint(TSTheme.aiIndigo)
                Text(correctionService.statusMessage)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(TSTheme.aiIndigo)
                Spacer()
                Button("跳过") {
                    postCorrectionTask?.cancel()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(TSTheme.recordRed)
            }
            ProgressView(value: correctionService.progress)
                .tint(TSTheme.aiIndigo)
            if !correctionService.streamingPreview.isEmpty {
                Text(correctionService.streamingPreview)
                    .font(.footnote)
                    .foregroundStyle(TSTheme.inkPrimary)
                    .lineLimit(3)
            }
        }
        .tsCardStyle(cornerRadius: 16, padding: 12, accentBorder: TSTheme.aiIndigo.opacity(0.35))
        .padding(.horizontal, 16)
    }

    private var missingModelBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(TSTheme.aiIndigo.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.title3)
                    .foregroundStyle(TSTheme.aiIndigo)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("请先下载离线语音模型")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(TSTheme.inkPrimary)
                Text("中文模型约 35 MB，下载后全程离线运行")
                    .font(.caption)
                    .foregroundStyle(TSTheme.inkSecondary)
            }
            Spacer()
            Button("去下载") {
                openModelsTab()
            }
            .buttonStyle(TSGradientButtonStyle(cornerRadius: 10))
        }
        .tsCardStyle(cornerRadius: 16, padding: 12, accentBorder: TSTheme.aiIndigo.opacity(0.28))
        .padding(.horizontal, 16)
    }

    // MARK: - Recording Logic (Preserved)

    private func consumePendingIntentIfNeeded() {
        guard let token = actionBus.pendingStartRecordingToken else { return }
        actionBus.consumeStartRecordingToken(token)
        guard !isRecording, !isPreparing else { return }
        Task { await startRecording() }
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
                        if levelHistory.count >= 60 { levelHistory.removeFirst() }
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
            let recordingTimer = Timer(timeInterval: 0.1, repeats: true) { _ in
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
        levelHistory = Array(repeating: 0.06, count: 60)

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

        TSHaptics.notify(.success)
        savedRecord = record
    }
}

// MARK: - 60-Bar Canvas Symmetrical Waveform

struct WaveformView: View {
    let levels: [Float]
    let isActive: Bool
    var isDarkStage: Bool = false

    var body: some View {
        Canvas { context, size in
            let count = max(1, levels.count)
            let gap: CGFloat = 2.6
            let barWidth = max(2.2, (size.width - gap * CGFloat(count - 1)) / CGFloat(count))
            let midY = size.height / 2

            for index in 0..<count {
                let raw = CGFloat(levels[index])
                let clamped = min(1.0, max(0.05, raw))
                // Subtle center-weighted envelope for studio elegance
                let normX = (CGFloat(index) / CGFloat(max(1, count - 1))) * 2 - 1
                let envelope = 0.55 + 0.45 * cos(normX * .pi * 0.5)
                let barHeight: CGFloat = isActive
                    ? max(5, clamped * size.height * envelope)
                    : 4.0

                let x = CGFloat(index) * (barWidth + gap)
                let rect = CGRect(
                    x: x,
                    y: midY - barHeight / 2,
                    width: barWidth,
                    height: barHeight
                )
                let path = Path(roundedRect: rect, cornerRadius: barWidth / 2)

                if isActive {
                    let progress = CGFloat(index) / CGFloat(max(1, count - 1))
                    let color = Color(
                        red: 0.96,
                        green: 0.24 + 0.24 * progress,
                        blue: 0.22 + 0.08 * progress
                    )
                    context.fill(path, with: .color(color.opacity(0.6 + 0.4 * Double(clamped))))
                } else {
                    let idleColor = isDarkStage ? Color.white.opacity(0.18) : TSTheme.inkTertiary.opacity(0.35)
                    context.fill(path, with: .color(idleColor))
                }
            }
        }
    }
}
