import XCTest
import zlib
@testable import TinyScribe

final class TinyScribeTests: XCTestCase {

    func testTinyASRLibraryLinkageAndVersion() {
        // Confirms real Rust libtinyasr.a C ABI is linked and callable on iOS!
        XCTAssertEqual(TinyASREngine.libraryVersion, 10)
    }

    func testWordAssemblerChineseAndEnglishSpacing() {
        let zhWords = [
            TimedWord(text: "你", start: 0.0, end: 0.2, join: false),
            TimedWord(text: "好", start: 0.2, end: 0.4, join: true),
            TimedWord(text: "，", start: 0.4, end: 0.45, join: true),
            TimedWord(text: "世", start: 0.5, end: 0.7, join: false),
            TimedWord(text: "界", start: 0.7, end: 0.9, join: true),
            TimedWord(text: "。", start: 0.9, end: 0.95, join: true),
            TimedWord(text: "\n\n", start: 1.0, end: 1.0, join: true),
            TimedWord(text: "Hello", start: 1.2, end: 1.5, join: false),
            TimedWord(text: "world!", start: 1.5, end: 1.9, join: false),
        ]
        let text = WordAssembler.assembleText(from: zhWords)
        XCTAssertEqual(text, "你好，世界。\n\nHello world!")

        let segments = WordAssembler.buildSegments(from: zhWords)
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].text, "你好，世界。")
        XCTAssertEqual(segments[1].text, "Hello world!")
    }

    func testTranscriptExporterFormats() throws {
        let words = [
            TimedWord(text: "测试", start: 0.5, end: 1.2, join: false),
            TimedWord(text: "语音", start: 1.2, end: 1.8, join: true),
            TimedWord(text: "。", start: 1.8, end: 1.9, join: true),
        ]
        let record = TranscriptRecord(
            title: "测试会议",
            duration: 2.5,
            languageCode: "zh",
            sourceType: .microphone,
            words: words
        )

        XCTAssertEqual(TranscriptExporter.render(record, format: .txt), "测试语音。")
        XCTAssertTrue(TranscriptExporter.render(record, format: .markdown).contains("# 测试会议"))

        let srt = TranscriptExporter.render(record, format: .srt)
        XCTAssertTrue(srt.contains("00:00:00,500 --> 00:00:01,900"))
        XCTAssertTrue(srt.contains("测试语音。"))

        let json = TranscriptExporter.render(record, format: .json)
        XCTAssertTrue(json.contains("\"languageCode\" : \"zh\""))

        let fileURL = try TranscriptExporter.writeTemporaryFile(for: record, format: .srt)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        try? FileManager.default.removeItem(at: fileURL)
    }

    func testGzipDecompressorRoundTrip() throws {
        let original = Data("TinyASR on-device offline speech recognition test payload — 声记测试".utf8)
        let compressed = try gzipCompress(original)
        let decompressed = try GzipDecompressor.decompress(data: compressed)
        XCTAssertEqual(decompressed, original)

        let tmpDir = FileManager.default.temporaryDirectory
        let gzURL = tmpDir.appendingPathComponent("test-\(UUID().uuidString).gz")
        let outURL = tmpDir.appendingPathComponent("test-\(UUID().uuidString).txt")
        defer {
            try? FileManager.default.removeItem(at: gzURL)
            try? FileManager.default.removeItem(at: outURL)
        }
        try compressed.write(to: gzURL)
        try GzipDecompressor.decompressFile(at: gzURL, to: outURL)
        XCTAssertEqual(try Data(contentsOf: outURL), original)
    }

    func testAudioFileImporterWAVRoundTrip() async throws {
        let sampleCount = 16_000 // 1 second of 440 Hz sine wave
        var sine = [Float](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            sine[i] = 0.25 * sin(2.0 * Float.pi * 440.0 * Float(i) / 16_000.0)
        }
        let wavURL = FileManager.default.temporaryDirectory.appendingPathComponent("sine-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wavURL) }
        try AudioFileImporter.writeWAV(samples: sine, sampleRate: 16_000, to: wavURL)

        let decoded = try await AudioFileImporter.decodeTo16kMonoPCM(url: wavURL)
        XCTAssertGreaterThanOrEqual(decoded.samples16k.count, 15_500)
        XCTAssertEqual(decoded.durationSeconds, 1.0, accuracy: 0.05)
    }

    @MainActor
    func testTranscriptStoreCRUDAndSearch() {
        let tempRoot = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let store = TranscriptStore(baseDirectory: tempRoot)
        let rec = TranscriptRecord(
            title: "产品周会",
            duration: 120,
            languageCode: "zh",
            sourceType: .microphone,
            words: [TimedWord(text: "发布TestFlight版本", start: 0, end: 2)]
        )
        store.save(rec)
        XCTAssertEqual(store.records.count, 1)
        XCTAssertEqual(store.filtered(query: "TestFlight").count, 1)
        XCTAssertEqual(store.filtered(query: "不存在").count, 0)

        store.togglePin(rec)
        XCTAssertTrue(store.records.first?.isPinned == true)

        store.delete(rec)
        XCTAssertEqual(store.records.count, 0)
    }

    func testModelCatalogCompleteness() {
        XCTAssertGreaterThanOrEqual(ModelCatalog.allModels.count, 38)
        XCTAssertTrue(ModelCatalog.allModels.contains { $0.id == "zh" })
        XCTAssertTrue(ModelCatalog.allModels.contains { $0.id == "en-es-it-pt" })
    }

    private func gzipCompress(_ input: Data) throws -> Data {
        var stream = z_stream()
        let status = deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, MAX_WBITS + 16, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        XCTAssertEqual(status, Z_OK)
        defer { deflateEnd(&stream) }

        let outCapacity = input.count + 64
        var output = Data(count: outCapacity)
        let outCount: Int = input.withUnsafeBytes { inRaw in
            output.withUnsafeMutableBytes { outRaw in
                stream.next_in = UnsafeMutablePointer<Bytef>(mutating: inRaw.bindMemory(to: Bytef.self).baseAddress!)
                stream.avail_in = uInt(input.count)
                stream.next_out = outRaw.bindMemory(to: Bytef.self).baseAddress!
                stream.avail_out = uInt(outCapacity)
                let res = deflate(&stream, Z_FINISH)
                XCTAssertEqual(res, Z_STREAM_END)
                return Int(stream.total_out)
            }
        }
        output.count = outCount
        return output
    }
}
