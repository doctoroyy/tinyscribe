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
    private let engine = AVAudioEngine()
    private var audioFile: AVAudioFile?
    private var isRunning = false
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: 16_000,
        channels: 1,
        interleaved: false
    )!

    public init() {}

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
        guard !isRunning else { return }

        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .measurement,
            options: [.defaultToSpeaker, .allowBluetoothHFP]
        )
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioCaptureError.invalidInputFormat
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            throw AudioCaptureError.converterFailed
        }

        // Write recorded audio as AAC .m4a for synchronized playback later
        let fileSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
        self.audioFile = try AVAudioFile(
            forWriting: recordingURL,
            settings: fileSettings,
            commonFormat: .pcmFormatFloat32,
            interleaved: false
        )

        let ratio = 16_000.0 / inputFormat.sampleRate
        inputNode.removeTap(onBus: 0)
        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self else { return }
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

            try? self.audioFile?.write(from: outBuffer)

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
            onLevel(normalizedLevel)
            onPCMChunk(samples)
        }

        engine.prepare()
        try engine.start()
        isRunning = true
    }

    public func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        audioFile = nil
        isRunning = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
