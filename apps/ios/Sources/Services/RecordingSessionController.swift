import Foundation
import Observation
import UIKit

/// App 级录音会话。
///
/// 录音引擎、音频采集、计时、实时电平、实时文字、Live Activity 与停止后的后台自动 AI 修正
/// 都由这个对象持有，而不是放在 `RecordView` 的 `@State` 里。因此录音台可以下拉最小化、
/// 用户可以回到列表查看其他记录，录音与实时转写都不会中断。
@MainActor
@Observable
final class RecordingSessionController {
    enum Phase: Equatable {
        case idle
        case preparing
        case recording
        case finishing
    }

    /// 停止录音后的结果，由主屏消费并导航。
    enum Outcome: Equatable {
        /// 已保存，直接进入该记录详情。
        case saved(UUID)
        /// 录音太短且没有文字，未保存。
        case tooShort
        /// 用户主动丢弃。
        case discarded
    }

    private(set) var phase: Phase = .idle
    /// 录音台（全屏）是否正在展示。为 false 且正在录音时，首页底部显示「录音中」状态条。
    var isStagePresented = false
    private(set) var isUserPaused = false
    private(set) var captureState: AudioCaptureState = .idle
    private(set) var elapsedSeconds: Double = 0
    /// 0...1 的实时电平，末尾为最新。
    private(set) var levelHistory: [Float] = []
    private(set) var committedWords: [TimedWord] = []
    private(set) var partialWords: [TimedWord] = []
    /// 正在后台进行 AI 整理的记录 ID 集合（供首页卡片与详情页实时展示「整理中」状态）。
    private(set) var backgroundCorrectionIDs: Set<UUID> = []
    /// 正在后台进行 Apple 高精度语音精转的记录 ID 集合。
    private(set) var backgroundRefinementIDs: Set<UUID> = []
    var errorMessage: String?
    /// 非错误的轻提示（例如「录音太短，未保存」）。
    var noticeMessage: String?
    private(set) var outcome: Outcome?
    /// 每次产生新结果时递增，便于视图用 onChange 观察。
    private(set) var outcomeSerial = 0
    /// 缺少语音模型时置为 true，主屏弹出就地一键下载引导弹层。
    var missingModelPrompt = false

    @ObservationIgnored private let engine: TinyASREngine
    @ObservationIgnored private let modelManager: ModelManager
    @ObservationIgnored private let transcriptStore: TranscriptStore
    @ObservationIgnored private let correctionService: TranscriptCorrectionService
    @ObservationIgnored private let vocabularyStore: CustomVocabularyStore
    @ObservationIgnored private let promptStore: CustomPromptStore
    @ObservationIgnored private let entitlementManager: EntitlementManager

    @ObservationIgnored private let captureService = AudioCaptureService()
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var currentRecordingFileName: String?
    @ObservationIgnored private var currentRecordingURL: URL?
    @ObservationIgnored private var chunkQueue: AsyncStream<[Float]>.Continuation?
    @ObservationIgnored private var consumerTask: Task<Void, Never>?
    @ObservationIgnored private var recordingClock = RecordingClock()
    @ObservationIgnored private var prepareGeneration = 0
    @ObservationIgnored private var backgroundCorrectionTasks: [UUID: Task<Void, Never>] = [:]
    @ObservationIgnored private var backgroundRefinementTasks: [UUID: Task<Void, Never>] = [:]

    static let levelCapacity = 90

    init(
        engine: TinyASREngine,
        modelManager: ModelManager,
        transcriptStore: TranscriptStore,
        correctionService: TranscriptCorrectionService,
        vocabularyStore: CustomVocabularyStore,
        promptStore: CustomPromptStore,
        entitlementManager: EntitlementManager
    ) {
        self.engine = engine
        self.modelManager = modelManager
        self.transcriptStore = transcriptStore
        self.correctionService = correctionService
        self.vocabularyStore = vocabularyStore
        self.promptStore = promptStore
        self.entitlementManager = entitlementManager
    }

    // MARK: - Derived state

    var isRecording: Bool { phase == .recording }
    var isActive: Bool { phase != .idle }
    var isPreparing: Bool { phase == .preparing }
    var isFinishing: Bool { phase == .finishing }
    /// 正在采集且未被暂停 / 中断。
    var isCapturingAudio: Bool {
        phase == .recording && !isUserPaused && captureState != .interrupted
    }
    /// 录音已最小化：仍在录音（或正在收尾），但录音台没有展示。
    var isMinimized: Bool { isActive && !isStagePresented }

    func isBackgroundCorrecting(_ id: UUID) -> Bool {
        backgroundCorrectionIDs.contains(id)
    }

    var statusText: String {
        switch phase {
        case .idle:
            return "准备录音"
        case .preparing:
            return "正在准备麦克风…"
        case .finishing:
            return "正在保存…"
        case .recording:
            if isUserPaused { return "已暂停" }
            switch captureState {
            case .interrupted: return "系统中断中 · 结束后自动恢复"
            case .recovering: return "正在恢复麦克风…"
            case .recording, .idle: return "录音中"
            }
        }
    }

    var formattedElapsed: String {
        Self.formatElapsed(elapsedSeconds)
    }

    static func formatElapsed(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%02d:%02d", m, s)
    }

    // MARK: - Entry points

    /// 首页录音键 / 快捷指令 / 操作按钮 / Siri：未录音则立即开始并弹出录音台；已在录音则只展开录音台。
    func startOrExpand() {
        if isActive {
            isStagePresented = true
            return
        }
        let lang = resolvedLanguageCode()
        guard modelManager.modelSpec(supporting: lang) != nil, modelManager.hasVAD else {
            missingModelPrompt = true
            return
        }
        isStagePresented = true
        Task { await start() }
    }

    /// Live Activity / 灵动岛点击：录音中则展开录音台，否则停留在首页。
    func expandIfActive() {
        if isActive { isStagePresented = true }
    }

    func minimize() {
        isStagePresented = false
    }

    func consumeOutcome() -> Outcome? {
        let value = outcome
        outcome = nil
        return value
    }

    func handleSceneBecameActive() {
        guard phase == .recording else { return }
        captureService.recoverIfNeeded()
        elapsedSeconds = recordingClock.elapsed()
    }

    // MARK: - Recording

    func start() async {
        guard phase == .idle else { return }
        errorMessage = nil
        noticeMessage = nil
        let lang = resolvedLanguageCode()
        guard let spec = modelManager.modelSpec(supporting: lang), modelManager.hasVAD else {
            missingModelPrompt = true
            isStagePresented = false
            return
        }

        phase = .preparing
        prepareGeneration += 1
        let generation = prepareGeneration

        let granted = await AudioCaptureService.requestPermission()
        guard phase == .preparing, generation == prepareGeneration else { return }
        guard granted else {
            phase = .idle
            isStagePresented = false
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

            if generation != prepareGeneration {
                _ = await engine.finishLiveSession()
                return
            }

            let (fileName, fileURL) = transcriptStore.newRecordingURL(extension: "m4a")
            currentRecordingFileName = fileName
            currentRecordingURL = fileURL
            committedWords = []
            partialWords = []
            elapsedSeconds = 0
            levelHistory = []

            let (stream, continuation) = AsyncStream<[Float]>.makeStream()
            chunkQueue = continuation
            consumerTask = Task { [weak self] in
                for await samples in stream {
                    guard let self else { return }
                    let update = await self.engine.pushAudioChunk(samples)
                    self.committedWords = update.committedWords
                    self.partialWords = update.partialWords
                }
            }

            try captureService.start(
                recordingURL: fileURL,
                onPCMChunk: { chunk in
                    continuation.yield(chunk)
                },
                onLevel: { [weak self] level in
                    Task { @MainActor [weak self] in
                        guard let self, self.phase == .recording else { return }
                        guard UIApplication.shared.applicationState != .background else { return }
                        if self.levelHistory.count >= Self.levelCapacity { self.levelHistory.removeFirst() }
                        self.levelHistory.append(max(0.04, level))
                    }
                }
            )

            phase = .recording
            isUserPaused = false
            captureState = .recording
            recordingClock = RecordingClock()
            recordingClock.resume()
            RecordingLiveActivityManager.shared.start()
            captureService.onStateChange = { [weak self] state, message in
                guard let self, self.phase == .recording else { return }
                self.captureState = state
                if state == .recording && !self.isUserPaused {
                    self.recordingClock.resume()
                } else {
                    self.recordingClock.pause()
                }
                self.elapsedSeconds = self.recordingClock.elapsed()
                RecordingLiveActivityManager.shared.update(isPaused: state != .recording || self.isUserPaused, elapsed: self.elapsedSeconds)
                if let message { self.errorMessage = message }
            }
            let recordingTimer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, self.phase == .recording else { return }
                    self.elapsedSeconds = self.recordingClock.elapsed()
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
            captureService.stop()
            phase = .idle
            isStagePresented = false
            removeTemporaryAudio()
        }
    }

    func togglePause() {
        guard phase == .recording else { return }
        if isUserPaused {
            captureService.resumeByUser()
        } else {
            captureService.pauseByUser()
        }
        isUserPaused = captureService.isUserPaused
        if isUserPaused {
            recordingClock.pause()
        } else if captureState == .recording {
            recordingClock.resume()
        }
        elapsedSeconds = recordingClock.elapsed()
        RecordingLiveActivityManager.shared.update(isPaused: isUserPaused || captureState != .recording, elapsed: elapsedSeconds)
    }

    /// 停止录音：结束采集、保存原始记录，并先发布导航结果再关闭录音台，无缝直达详情页。
    /// 自动 AI 修正放到后台异步执行，不阻塞跳转。
    func stopAndSave() async {
        guard phase == .recording else { return }
        let saveLease = BackgroundTaskLease(name: "TinyScribe.FinalizeRecording")
        var leaseHandedOff = false
        defer {
            if !leaseHandedOff { saveLease.end() }
        }

        let finalWords = await finishCapture()
        let assembled = WordAssembler.assembleText(from: finalWords)
        phase = .idle

        guard !assembled.isEmpty || elapsedSeconds >= 0.5 else {
            isStagePresented = false
            removeTemporaryAudio()
            noticeMessage = "录音太短，未保存"
            publish(.tooShort)
            return
        }

        let now = Date()
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm"
        let title = "录音 \(df.string(from: now))"

        let savedAudioURL = currentRecordingURL
        let langCode = modelManager.selectedLanguageCode
        let record = TranscriptRecord(
            title: title,
            createdAt: now,
            updatedAt: now,
            duration: max(elapsedSeconds, finalWords.last?.end ?? 0),
            languageCode: langCode,
            sourceType: .microphone,
            audioFileName: currentRecordingFileName,
            words: finalWords,
            asrEngine: AppleSpeechTranscriberService.tinyASREngineID
        )
        transcriptStore.save(record)
        currentRecordingFileName = nil
        currentRecordingURL = nil
        TSHaptics.notify(.success)

        // 先发布结果让底层 NavigationStack 同步推入详情页，再收起全屏录音台，消除回到列表的闪屏。
        publish(.saved(record.id))
        isStagePresented = false

        if AppleSpeechTranscriberService.isEnabledAndSupported,
           let audioURL = savedAudioURL,
           FileManager.default.fileExists(atPath: audioURL.path) {
            leaseHandedOff = true
            startBackgroundRefinement(
                record: record,
                audioURL: audioURL,
                languageCode: langCode,
                fallbackAssembledText: assembled,
                lease: saveLease
            )
            return
        }

        scheduleAutoCorrectionIfNeeded(record: record, text: assembled, lease: saveLease, leaseHandedOff: &leaseHandedOff)
    }

    /// 丢弃当前录音：停止采集，删除临时音频，不生成记录。
    func discard() async {
        guard phase == .recording || phase == .preparing else { return }
        if phase == .preparing {
            prepareGeneration += 1
            phase = .idle
            isStagePresented = false
            publish(.discarded)
            return
        }
        _ = await finishCapture()
        phase = .idle
        isStagePresented = false
        removeTemporaryAudio()
        publish(.discarded)
    }

    /// 取消某条记录仍在后台进行的自动修正（供详情页与首页直接调用）。
    func cancelBackgroundCorrection(for id: UUID) {
        backgroundCorrectionTasks[id]?.cancel()
        backgroundCorrectionTasks[id] = nil
        backgroundCorrectionIDs.remove(id)
    }

    /// 取消某条记录仍在后台进行的 Apple 高精度语音精转。
    func cancelBackgroundRefinement(for id: UUID) {
        backgroundRefinementTasks[id]?.cancel()
        backgroundRefinementTasks[id] = nil
        backgroundRefinementIDs.remove(id)
    }

    var isRefiningAudio: Bool {
        !backgroundRefinementIDs.isEmpty
    }

    // MARK: - Private

    private func resolvedLanguageCode() -> String {
        let current = modelManager.selectedLanguageCode
        if modelManager.modelSpec(supporting: current) != nil {
            return current
        }
        if let first = modelManager.installedLanguages.first {
            modelManager.selectedLanguageCode = first
            return first
        }
        return current
    }

    private func publish(_ value: Outcome) {
        outcome = value
        outcomeSerial += 1
    }

    private func finishCapture() async -> [TimedWord] {
        phase = .finishing
        timer?.invalidate()
        timer = nil
        recordingClock.pause()
        elapsedSeconds = recordingClock.elapsed()
        captureService.onStateChange = nil
        captureService.stop()
        isUserPaused = false
        captureState = .idle
        RecordingLiveActivityManager.shared.end()

        chunkQueue?.finish()
        chunkQueue = nil
        if let task = consumerTask {
            await task.value
            consumerTask = nil
        }

        let finalWords = await engine.finishLiveSession()
        committedWords = finalWords
        partialWords = []
        levelHistory = []
        return finalWords
    }

    private func removeTemporaryAudio() {
        if let url = currentRecordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        currentRecordingURL = nil
        currentRecordingFileName = nil
    }

    private var activeCustomPrompt: CustomPrompt? {
        guard entitlementManager.isPro, let id = modelManager.selectedCustomPromptID else { return nil }
        return promptStore.prompt(id: id)
    }

    private func scheduleAutoCorrectionIfNeeded(
        record: TranscriptRecord,
        text: String,
        lease: BackgroundTaskLease,
        leaseHandedOff: inout Bool
    ) {
        let isHighAccuracy = AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: record.asrEngine)
        guard TranscriptCorrectionService.shouldAutoCorrectAfterRecording(isHighAccuracyASR: isHighAccuracy) else {
            return
        }
        guard modelManager.autoCorrectionEnabled, !text.isEmpty else {
            return
        }
        let resolvedModel: LLMModelSpec?
        let resolvedURL: URL?
        if let llm = modelManager.activeLLMModel, let llmURL = modelManager.activeLLMModelURL {
            resolvedModel = llm
            resolvedURL = llmURL
        } else if CloudLLMSettingsStore.load().isReady || AppleFoundationModelsEngine.isAvailable,
                  let placeholder = LLMModelCatalog.allModels.first {
            resolvedModel = placeholder
            resolvedURL = modelManager.llmModelURL(for: placeholder)
        } else {
            resolvedModel = nil
            resolvedURL = nil
        }
        guard let llm = resolvedModel, let llmURL = resolvedURL else {
            return
        }
        if entitlementManager.hasAccess(to: .unlimitedCorrections) {
            leaseHandedOff = true
            startBackgroundCorrection(record: record, text: text, model: llm, modelURL: llmURL, lease: lease)
        } else {
            noticeMessage = "原始转写已保存。今日免费本地 AI 修正次数（\(entitlementManager.quotaTracker.dailyLimit) 次）已用完，升级 Pro 可无限次修正。"
        }
    }

    private func startBackgroundRefinement(
        record: TranscriptRecord,
        audioURL: URL,
        languageCode: String,
        fallbackAssembledText: String,
        lease: BackgroundTaskLease
    ) {
        let id = record.id
        let hotwords = modelManager.hotwordsList(incorporating: vocabularyStore, isPro: entitlementManager.isPro)
        backgroundRefinementIDs.insert(id)
        noticeMessage = "正在高精度精转…"

        let task = Task { [weak self] in
            guard let self else {
                lease.end()
                return
            }
            var forwardedLeaseToCorrection = false
            defer {
                self.backgroundRefinementTasks[id] = nil
                self.backgroundRefinementIDs.remove(id)
                if self.noticeMessage == "正在高精度精转…" {
                    self.noticeMessage = nil
                }
                if !forwardedLeaseToCorrection {
                    lease.end()
                }
            }

            do {
                let refined = try await AppleSpeechTranscriberService.shared.transcribeAudioFile(
                    at: audioURL,
                    language: languageCode,
                    hotwords: hotwords
                )
                guard !Task.isCancelled else { return }
                // 遵循 1.5.1 已删除记录防护：若用户在精转期间删除了该记录，绝不写回复活。
                let latest = self.transcriptStore.records.first(where: { $0.id == id })
                guard let updated = AppleSpeechTranscriberService.refinedRecord(
                    original: record,
                    latest: latest,
                    result: refined
                ) else {
                    return
                }
                self.transcriptStore.saveIfPresent(updated)
                self.scheduleAutoCorrectionIfNeeded(
                    record: updated,
                    text: updated.fullText,
                    lease: lease,
                    leaseHandedOff: &forwardedLeaseToCorrection
                )
            } catch is CancellationError {
                return
            } catch {
                // Apple 高精度精转失败时静默保留 TinyASR 原文（已标记 asrEngine = "tinyasr"），
                // 并按原有设置决定是否回退执行后台 LLM 自动修正。
                guard !Task.isCancelled,
                      self.transcriptStore.records.contains(where: { $0.id == id }) else {
                    return
                }
                self.scheduleAutoCorrectionIfNeeded(
                    record: record,
                    text: fallbackAssembledText,
                    lease: lease,
                    leaseHandedOff: &forwardedLeaseToCorrection
                )
            }
        }
        backgroundRefinementTasks[id] = task
    }

    private func startBackgroundCorrection(
        record: TranscriptRecord,
        text: String,
        model: LLMModelSpec,
        modelURL: URL,
        lease: BackgroundTaskLease
    ) {
        let mode = modelManager.defaultCorrectionMode
        let custom = activeCustomPrompt
        let vocab = entitlementManager.isPro ? vocabularyStore : nil
        correctionService.adoptFinalizationLease(lease)
        let id = record.id
        backgroundCorrectionIDs.insert(id)
        let task = Task { [weak self] in
            guard let self else {
                lease.end()
                return
            }
            defer {
                lease.end()
                self.backgroundCorrectionTasks[id] = nil
                self.backgroundCorrectionIDs.remove(id)
                self.correctionService.adoptFinalizationLease(nil)
            }
            do {
                let result = try await self.correctionService.correct(
                    text: text,
                    mode: mode,
                    model: model,
                    modelURL: modelURL,
                    customPrompt: custom,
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
                // 用户跳过修正；原始记录已保存。
            } catch {
                guard self.transcriptStore.records.contains(where: { $0.id == id }) else { return }
                self.errorMessage = "原始转写已保存，但 AI 自动修正失败：\(error.localizedDescription)"
            }
        }
        backgroundCorrectionTasks[id] = task
    }
}
