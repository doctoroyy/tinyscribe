import AVFoundation
import Foundation

public enum AudioCaptureError: LocalizedError {
    case permissionDenied
    case converterFailed
    case invalidInputFormat

    public var errorDescription: String? {
        switch self {
        case .permissionDenied: return "未获得麦克风权限，请在系统「设置 > 声记」中开启麦克风权限。"
        case .converterFailed: return "音频格式转换器初始化失败。"
        case .invalidInputFormat: return "无法获取有效的麦克风音频输入格式。"
        }
    }
}

public final class AudioCaptureService: @unchecked Sendable {
    // Control state is confined to the main thread.
    private var engine = AVAudioEngine()
    private var machine = AudioCaptureStateMachine()
    private var observers: [NSObjectProtocol] = []
    private var pcmCallback: (@Sendable ([Float]) -> Void)?
    private var levelCallback: (@Sendable (Float) -> Void)?
    private var installedFormat: AVAudioFormat?
    private var pendingRecovery: DispatchWorkItem?
    private var recoveryAttempts = 0
    private var sessionID = 0
    private var mediaServicesLost = false
    public private(set) var isUserPaused = false

    // Shared with the realtime audio callback.
    private let dataLock = NSLock()
    private var audioFile: AVAudioFile?
    private var tapGeneration = 0

    private static let activeLock = NSLock()
    private static var activeServices = Set<ObjectIdentifier>()

    public static var isAnyRecordingActive: Bool {
        activeLock.lock()
        defer { activeLock.unlock() }
        return !activeServices.isEmpty
    }

    public var onStateChange: (@MainActor (AudioCaptureState, String?) -> Void)?

    public var state: AudioCaptureState { machine.state }

    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    public init() {}

    deinit {
        pendingRecovery?.cancel()
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        Self.setActive(ObjectIdentifier(self), false)
    }

    private static func setActive(_ id: ObjectIdentifier, _ active: Bool) {
        activeLock.lock()
        if active { activeServices.insert(id) } else { activeServices.remove(id) }
        activeLock.unlock()
    }

    public static func requestPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { granted in
                cont.resume(returning: granted)
            }
        }
    }

    public func start(
        recordingURL: URL,
        onPCMChunk: @escaping @Sendable ([Float]) -> Void,
        onLevel: @escaping @Sendable (Float) -> Void
    ) throws {
        guard !machine.wantsRecording else { return }

        do {
            try activateAudioSession()
            // Write recorded audio as AAC .m4a for synchronized playback later
            let fileSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let file = try AVAudioFile(
                forWriting: recordingURL,
                settings: fileSettings,
                commonFormat: .pcmFormatFloat32,
                interleaved: false
            )
            dataLock.lock()
            audioFile = file
            dataLock.unlock()

            pcmCallback = onPCMChunk
            levelCallback = onLevel
            sessionID += 1
            recoveryAttempts = 0
            mediaServicesLost = false

            try installTapAndStartEngine()
            machine.handle(.started)
            Self.setActive(ObjectIdentifier(self), true)
            registerObservers()
        } catch {
            tearDownGraph()
            closeFile()
            pcmCallback = nil
            levelCallback = nil
            machine.handle(.stopped)
            Self.setActive(ObjectIdentifier(self), false)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            throw error
        }
    }

    public func stop() {
        guard machine.wantsRecording else { return }
        isUserPaused = false
        machine.handle(.stopped)
        sessionID += 1
        pendingRecovery?.cancel()
        pendingRecovery = nil
        removeObservers()

        if mediaServicesLost {
            invalidateTap()
            engine = AVAudioEngine()
        } else {
            tearDownGraph()
        }
        mediaServicesLost = false
        closeFile()
        pcmCallback = nil
        levelCallback = nil
        Self.setActive(ObjectIdentifier(self), false)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    public func pauseByUser() {
        guard machine.wantsRecording, !isUserPaused else { return }
        isUserPaused = true
        if machine.state == .interrupted {
            notify()
        } else {
            handle(.interruptionBegan)
        }
    }

    public func resumeByUser() {
        guard machine.wantsRecording, isUserPaused else { return }
        isUserPaused = false
        if mediaServicesLost { return }
        handle(.interruptionEnded(shouldResume: true))
    }

    /// Called when the app returns to the foreground. Never stops a recording.
    public func recoverIfNeeded() {
        guard machine.wantsRecording else { return }
        recoveryAttempts = 0
        handle(.becameActive)
    }

    private func activateAudioSession() throws {
        let session = AVAudioSession.sharedInstance()
        let options: AVAudioSession.CategoryOptions = [.defaultToSpeaker, .allowBluetoothHFP]
        if session.category != .playAndRecord || session.mode != .default || session.categoryOptions != options {
            try session.setCategory(.playAndRecord, mode: .default, options: options)
        }
        try session.setActive(true)
    }

    private func invalidateTap() {
        dataLock.lock()
        tapGeneration += 1
        dataLock.unlock()
    }

    private func tearDownGraph() {
        // Invalidate callbacks first. Do not hold dataLock while stopping the engine:
        // stopping may wait for an audio callback that needs the same lock.
        invalidateTap()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        installedFormat = nil
    }

    private func closeFile() {
        dataLock.lock()
        let file = audioFile
        audioFile = nil
        dataLock.unlock()
        // Release the AVAudioFile to finalize the .m4a container.
        if #available(iOS 18.0, *) {
            file?.close()
        }
    }

    private func installTapAndStartEngine() throws {
        guard let onPCMChunk = pcmCallback, let onLevel = levelCallback else { return }

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }
        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterFailed
        }

        dataLock.lock()
        tapGeneration += 1
        let generation = tapGeneration
        dataLock.unlock()

        let ratio = 16_000.0 / inputFormat.sampleRate
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
            guard buffer.frameLength > 0,
                  buffer.format.sampleRate == inputFormat.sampleRate,
                  buffer.format.channelCount == inputFormat.channelCount else { return }

            let outCapacity = AVAudioFrameCount(ceil(Double(buffer.frameLength) * ratio)) + 64
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: self.targetFormat, frameCapacity: outCapacity) else {
                return
            }

            var error: NSError?
            var consumed = false
            let status = converter.convert(to: outBuffer, error: &error) { _, outStatus in
                if consumed {
                    outStatus.pointee = .noDataNow
                    return nil
                }
                consumed = true
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, outBuffer.frameLength > 0,
                  let channelData = outBuffer.floatChannelData?[0] else { return }

            let count = Int(outBuffer.frameLength)
            var samples = [Float](repeating: 0, count: count)
            var sumSq: Float = 0
            for i in 0..<count {
                let s = max(-1.0, min(1.0, channelData[i]))
                samples[i] = s
                sumSq += s * s
            }
            let rms = sqrt(sumSq / Float(max(1, count)))
            let normalizedLevel = min(1.0, max(0.0, rms * 6.0))

            self.dataLock.lock()
            guard self.tapGeneration == generation, let file = self.audioFile else {
                self.dataLock.unlock()
                return
            }
            try? file.write(from: outBuffer)
            onPCMChunk(samples)
            self.dataLock.unlock()

            onLevel(normalizedLevel)
        }

        installedFormat = inputFormat
        engine.prepare()
        try engine.start()
    }

    // MARK: - System notifications

    private func observe(
        _ name: Notification.Name,
        _ transform: @escaping (Notification) -> AudioCaptureEvent?
    ) {
        let currentSession = sessionID
        let token = NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] note in
            guard let event = transform(note) else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.sessionID == currentSession, self.machine.wantsRecording else { return }
                self.handle(event)
            }
        }
        observers.append(token)
    }

    private func registerObservers() {
        removeObservers()

        observe(AVAudioSession.interruptionNotification) { note in
            AudioCaptureService.parseInterruption(note.userInfo)
        }
        observe(AVAudioSession.routeChangeNotification) { _ in
            .routeChanged
        }
        observe(AVAudioSession.mediaServicesWereLostNotification) { _ in
            .mediaServicesLost
        }
        observe(AVAudioSession.mediaServicesWereResetNotification) { _ in
            .mediaServicesReset
        }
        observe(.AVAudioEngineConfigurationChange) { [weak self] note in
            guard let sender = note.object as AnyObject? else { return nil }
            // The engine identity is checked on the main thread below.
            self?.enqueueConfigurationCheck(sender: sender)
            return nil
        }
    }

    private func enqueueConfigurationCheck(sender: AnyObject) {
        let currentEngineID = ObjectIdentifier(sender)
        DispatchQueue.main.async { [weak self] in
            guard let self, self.machine.wantsRecording,
                  ObjectIdentifier(self.engine) == currentEngineID else { return }
            self.handle(.engineConfigurationChanged)
        }
    }

    private func removeObservers() {
        for observer in observers {
            NotificationCenter.default.removeObserver(observer)
        }
        observers.removeAll()
    }

    static func parseInterruption(_ userInfo: [AnyHashable: Any]?) -> AudioCaptureEvent? {
        guard let raw = (userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber)?.uintValue,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return nil }
        switch type {
        case .began:
            return .interruptionBegan
        case .ended:
            let optionsRaw = (userInfo?[AVAudioSessionInterruptionOptionKey] as? NSNumber)?.uintValue ?? 0
            let options = AVAudioSession.InterruptionOptions(rawValue: optionsRaw)
            return .interruptionEnded(shouldResume: options.contains(.shouldResume))
        @unknown default:
            return nil
        }
    }

    private func handle(_ event: AudioCaptureEvent) {
        guard machine.wantsRecording else { return }

        if isUserPaused {
            if event == .mediaServicesLost {
                mediaServicesLost = true
                invalidateTap()
            } else if event == .mediaServicesReset {
                mediaServicesLost = false
                invalidateTap()
                engine = AVAudioEngine()
                installedFormat = nil
            }
            if event != .interruptionBegan { return }
        }

        if event == .mediaServicesLost {
            mediaServicesLost = true
        }
        if event == .mediaServicesReset {
            mediaServicesLost = false
        } else if mediaServicesLost {
            return
        }

        let action = machine.handle(event)
        switch action {
        case .none:
            break
        case .pause:
            pendingRecovery?.cancel()
            pendingRecovery = nil
            if mediaServicesLost {
                invalidateTap()
            } else {
                tearDownGraph()
            }
            notify()
        case .restart:
            recoveryAttempts = 0
            scheduleRestart(after: 0.1)
            notify()
        case .recreateEngine:
            recoverAfterMediaReset()
        case .checkEngine:
            if event == .becameActive {
                if machine.state == .recording && engineMatchesCurrentInput() {
                    return
                }
                recoveryAttempts = 0
                machine.markRecovering()
                scheduleRestart(after: 0.1)
            } else {
                if machine.state == .recording && engineMatchesCurrentInput() {
                    // Harmless route change (for example output-only); keep recording.
                    return
                }
                if pendingRecovery != nil { return }
                scheduleRestart(after: 0.15)
            }
        }
    }

    private func engineMatchesCurrentInput() -> Bool {
        guard engine.isRunning, let installed = installedFormat else { return false }
        let current = engine.inputNode.outputFormat(forBus: 0)
        return current.sampleRate == installed.sampleRate && current.channelCount == installed.channelCount
    }

    private func recoverAfterMediaReset() {
        pendingRecovery?.cancel()
        pendingRecovery = nil
        invalidateTap()
        // All audio objects are invalid after a media services reset.
        engine = AVAudioEngine()
        installedFormat = nil
        recoveryAttempts = 0
        notify()
        scheduleRestart(after: 0.2)
    }

    private func scheduleRestart(after delay: TimeInterval) {
        pendingRecovery?.cancel()
        let currentSession = sessionID
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingRecovery = nil
            guard self.sessionID == currentSession,
                  self.machine.wantsRecording,
                  self.machine.state != .interrupted,
                  !self.mediaServicesLost else { return }
            self.restartEngine()
        }
        pendingRecovery = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func restartEngine() {
        tearDownGraph()
        do {
            try activateAudioSession()
            try installTapAndStartEngine()
            recoveryAttempts = 0
            machine.markRecording()
            notify()
        } catch {
            tearDownGraph()
            machine.markRecovering()
            recoveryAttempts += 1
            let delays: [TimeInterval] = [0.3, 0.7, 1.5, 3.0, 5.0]
            if recoveryAttempts <= delays.count {
                scheduleRestart(after: delays[recoveryAttempts - 1])
                notify()
            } else {
                notify(message: "录音暂时无法恢复：\(error.localizedDescription)。已录制的内容仍会保留，可回到声记重试或停止并保存。")
            }
        }
    }

    private func notify(message: String? = nil) {
        guard let callback = onStateChange else { return }
        let current = machine.state
        if Thread.isMainThread {
            MainActor.assumeIsolated { callback(current, message) }
        } else {
            DispatchQueue.main.async {
                MainActor.assumeIsolated { callback(current, message) }
            }
        }
    }
}
