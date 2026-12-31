import AVFoundation
import Foundation

public struct DecodedAudioResult: Sendable {
    public let samples16k: [Float]
    public let durationSeconds: Double
}

public enum AudioImportError: LocalizedError {
    case noAudioTrack
    case readerFailed(String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .noAudioTrack: return "该文件中未找到可解码的音轨。"
        case .readerFailed(let msg): return "音频解码失败：\(msg)"
        case .emptyAudio: return "音频文件为空或时长为 0。"
        }
    }
}

public enum AudioFileImporter {
    /// Decodes any local audio or video file into 16 kHz mono float32 PCM in [-1, 1].
    public static func decodeTo16kMonoPCM(url: URL) async throws -> DecodedAudioResult {
        let asset = AVURLAsset(url: url)
        let audioTracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = audioTracks.first else {
            throw AudioImportError.noAudioTrack
        }

        let reader = try AVAssetReader(asset: asset)
        let outputSettings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: outputSettings)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else {
            throw AudioImportError.readerFailed("无法配置音频解码输出")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw AudioImportError.readerFailed(reader.error?.localizedDescription ?? "未知错误")
        }

        var samples: [Float] = []
        samples.reserveCapacity(16_000 * 30)

        while reader.status == .reading {
            try Task.checkCancellation()
            guard let sampleBuffer = output.copyNextSampleBuffer() else { break }
            guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { continue }
            let length = CMBlockBufferGetDataLength(blockBuffer)
            let floatCount = length / MemoryLayout<Float>.size
            guard floatCount > 0 else { continue }

            var chunk = [Float](repeating: 0, count: floatCount)
            chunk.withUnsafeMutableBytes { dst in
                if let base = dst.baseAddress {
                    CMBlockBufferCopyDataBytes(blockBuffer, atOffset: 0, dataLength: length, destination: base)
                }
            }
            for i in 0..<floatCount {
                chunk[i] = max(-1.0, min(1.0, chunk[i]))
            }
            samples.append(contentsOf: chunk)
        }

        if reader.status == .failed {
            throw AudioImportError.readerFailed(reader.error?.localizedDescription ?? "读取中断")
        }
        guard !samples.isEmpty else {
            throw AudioImportError.emptyAudio
        }
        return DecodedAudioResult(samples16k: samples, durationSeconds: Double(samples.count) / 16_000.0)
    }

    /// Writes a 16kHz mono PCM array to a WAV file (useful for tests and exporting audio).
    public static func writeWAV(samples: [Float], sampleRate: Double = 16_000, to url: URL) throws {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        if let dst = buffer.floatChannelData?[0] {
            for i in 0..<samples.count {
                dst[i] = samples[i]
            }
        }
        try file.write(from: buffer)
    }
}
