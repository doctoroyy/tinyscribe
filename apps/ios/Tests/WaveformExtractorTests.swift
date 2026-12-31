import XCTest
@testable import TinyScribe

final class WaveformExtractorTests: XCTestCase {

    // MARK: - PCM bucketing & normalization

    func testEmptyPCMReturnsEmptyArray() {
        XCTAssertEqual(AudioWaveformExtractor.waveform(fromPCM: []), [])
        XCTAssertEqual(AudioWaveformExtractor.bucketize(windows: [], buckets: 160), [])
        XCTAssertEqual(AudioWaveformExtractor.normalize([]), [])
        XCTAssertEqual(AudioWaveformExtractor.waveform(fromPCM: [0.5, 0.2], buckets: 0), [])
    }

    func testSilenceProducesFlatMinimumLine() {
        let pcm = [Float](repeating: 0, count: 16_000 * 3)
        let values = AudioWaveformExtractor.waveform(fromPCM: pcm)
        XCTAssertEqual(values.count, 160)
        for v in values {
            XCTAssertEqual(v, 0.06, accuracy: 0.0001)
        }
    }

    func testFullScaleSignalNormalizesNearOne() {
        let pcm: [Float] = (0..<(16_000 * 2)).map { i in i % 2 == 0 ? 1.0 : -1.0 }
        let values = AudioWaveformExtractor.waveform(fromPCM: pcm)
        XCTAssertEqual(values.count, 160)
        for v in values {
            XCTAssertGreaterThan(v, 0.95)
            XCTAssertLessThanOrEqual(v, 1.0)
        }
    }

    func testValuesAlwaysWithinUnitRange() {
        var pcm = [Float](repeating: 0, count: 16_000 * 4)
        for i in 0..<pcm.count {
            let t = Float(i) / 16_000
            pcm[i] = 0.3 * sin(2 * .pi * 220 * t)
        }
        // 单点爆音 + 非有限值不应破坏归一化
        pcm[100] = 1.0
        pcm[200] = .nan
        pcm[300] = .infinity
        let values = AudioWaveformExtractor.waveform(fromPCM: pcm)
        XCTAssertEqual(values.count, 160)
        XCTAssertTrue(values.allSatisfy { $0.isFinite && $0 >= 0 && $0 <= 1 })
    }

    func testLoudAndQuietHalvesAreDistinguishable() {
        var pcm = [Float](repeating: 0, count: 16_000 * 4)
        for i in 0..<pcm.count {
            let amp: Float = i < pcm.count / 2 ? 0.02 : 0.8
            pcm[i] = amp * sin(Float(i) * 0.1)
        }
        let values = AudioWaveformExtractor.waveform(fromPCM: pcm)
        let quiet = values[10..<70].reduce(0, +) / 60
        let loud = values[90..<150].reduce(0, +) / 60
        XCTAssertGreaterThan(loud, quiet * 2)
    }

    func testShortAudioStillFillsAllBuckets() {
        // 0.1 秒音频：只有 2 个中间窗口，仍应输出完整 160 个桶
        let pcm: [Float] = (0..<1_600).map { i in 0.5 * sin(Float(i) * 0.2) }
        let values = AudioWaveformExtractor.waveform(fromPCM: pcm)
        XCTAssertEqual(values.count, 160)
        XCTAssertTrue(values.allSatisfy { $0 > 0.06 })
    }

    func testVeryShortAudioDoesNotCrash() {
        let values = AudioWaveformExtractor.waveform(fromPCM: [0.4])
        XCTAssertEqual(values.count, 160)
        XCTAssertTrue(values.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    func testCustomBucketCount() {
        let pcm = [Float](repeating: 0.3, count: 20_000)
        XCTAssertEqual(AudioWaveformExtractor.waveform(fromPCM: pcm, buckets: 64).count, 64)
    }

    // MARK: - Cache key

    func testCacheKeyIsStableAndSensitiveToSizeAndMTime() {
        let a = AudioWaveformExtractor.cacheKey(path: "/tmp/a.m4a", size: 100, modificationTime: 1_000)
        let b = AudioWaveformExtractor.cacheKey(path: "/tmp/a.m4a", size: 100, modificationTime: 1_000)
        XCTAssertEqual(a, b)
        XCTAssertEqual(a.count, 64)

        XCTAssertNotEqual(a, AudioWaveformExtractor.cacheKey(path: "/tmp/a.m4a", size: 101, modificationTime: 1_000))
        XCTAssertNotEqual(a, AudioWaveformExtractor.cacheKey(path: "/tmp/a.m4a", size: 100, modificationTime: 1_001))
        XCTAssertNotEqual(a, AudioWaveformExtractor.cacheKey(path: "/tmp/b.m4a", size: 100, modificationTime: 1_000))
    }

    func testCacheKeyForFileChangesWhenFileIsReplaced() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("clip.wav")

        try Data(repeating: 1, count: 64).write(to: url)
        let k1 = AudioWaveformExtractor.cacheKey(for: url)
        XCTAssertEqual(k1, AudioWaveformExtractor.cacheKey(for: url))

        try Data(repeating: 2, count: 128).write(to: url)
        let k2 = AudioWaveformExtractor.cacheKey(for: url)
        XCTAssertNotEqual(k1, k2)
    }

    // MARK: - File decoding & graceful degradation

    func testMissingAndCorruptFilesReturnEmptyArray() async throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        let missingResult = await AudioWaveformExtractor.waveform(for: missing)
        XCTAssertEqual(missingResult, [])

        let corrupt = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".m4a")
        try Data("not an audio file".utf8).write(to: corrupt)
        defer { try? FileManager.default.removeItem(at: corrupt) }
        let corruptResult = await AudioWaveformExtractor.waveform(for: corrupt)
        XCTAssertEqual(corruptResult, [])
    }

    func testRealWAVDecodesAndHitsCache() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("tone.wav")

        // 2 秒：前 1 秒静音，后 1 秒 440 Hz 正弦
        let sampleRate = 16_000
        var samples = [Int16](repeating: 0, count: sampleRate * 2)
        for i in sampleRate..<samples.count {
            samples[i] = Int16(sin(2 * Double.pi * 440 * Double(i) / Double(sampleRate)) * 20_000)
        }
        try Self.writeWAV(samples: samples, sampleRate: sampleRate, to: url)

        let values = await AudioWaveformExtractor.waveform(for: url)
        XCTAssertEqual(values.count, 160)
        let silent = values[5..<70].reduce(0, +) / 65
        let tone = values[90..<155].reduce(0, +) / 65
        XCTAssertLessThan(silent, 0.1)
        XCTAssertGreaterThan(tone, 0.8)

        let cached = await AudioWaveformExtractor.waveform(for: url)
        XCTAssertEqual(cached, values)
        await AudioWaveformExtractor.removeCache(for: url)
    }

    private static func writeWAV(samples: [Int16], sampleRate: Int, to url: URL) throws {
        var data = Data()
        func append(_ s: String) { data.append(contentsOf: Array(s.utf8)) }
        func append32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        func append16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
        let dataSize = UInt32(samples.count * 2)
        append("RIFF"); append32(36 + dataSize); append("WAVE")
        append("fmt "); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate * 2)); append16(2); append16(16)
        append("data"); append32(dataSize)
        for s in samples { withUnsafeBytes(of: s.littleEndian) { data.append(contentsOf: $0) } }
        try data.write(to: url)
    }
}
