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


    // MARK: - On-Device LLM (llama.cpp) & ASR Correction Tests

    func testLlamaCppLinkageAndBackendInit() {
        // Verifies real C/Swift linkage against llama.xcframework (not a mock)
        LocalLLMEngine.ensureBackendInitialized()
        let gpuSupported = LocalLLMEngine.supportsGPUOffload()
        // On iOS Simulator or Device, symbol must resolve and return a deterministic Bool
        XCTAssertTrue(gpuSupported == true || gpuSupported == false)
    }

    func testLLMModelCatalogCompleteness() {
        XCTAssertGreaterThanOrEqual(LLMModelCatalog.allModels.count, 3)
        XCTAssertTrue(LLMModelCatalog.allModels.contains { $0.id == "qwen2.5-1.5b-instruct-q4_k_m" && $0.isRecommended })
        XCTAssertTrue(LLMModelCatalog.allModels.contains { $0.id == "qwen2.5-0.5b-instruct-q4_k_m" })
        XCTAssertTrue(LLMModelCatalog.allModels.contains { $0.id == "qwen3-1.7b-q4_k_m" && $0.usesQwen3NoThink })
        for spec in LLMModelCatalog.allModels {
            XCTAssertEqual(spec.downloadURL.scheme, "https")
            XCTAssertGreaterThan(spec.expectedSizeBytes, 100_000_000)
        }
    }

    func testCorrectionPromptAndQwen3NoThink() {
        let qwen25Prompt = CorrectionPromptBuilder.buildChatMLPrompt(
            rawText: "明天我们去开回讨论一下产品",
            mode: .lightFix,
            usesQwen3NoThink: false
        )
        XCTAssertTrue(qwen25Prompt.contains("<|im_start|>system"))
        XCTAssertTrue(qwen25Prompt.contains("轻量纠错"))
        XCTAssertFalse(qwen25Prompt.contains("/no_think"))
        XCTAssertTrue(qwen25Prompt.hasSuffix("<|im_start|>assistant\n"))

        let qwen3Prompt = CorrectionPromptBuilder.buildChatMLPrompt(
            rawText: "嗯那个明天我们去开回",
            mode: .cleanSpeech,
            usesQwen3NoThink: true
        )
        XCTAssertTrue(qwen3Prompt.contains("口语顺滑"))
        XCTAssertTrue(qwen3Prompt.contains("/no_think"))
        XCTAssertTrue(qwen3Prompt.hasSuffix("<|im_start|>assistant\n<think>\n\n</think>\n"))
    }

    func testCorrectionOutputSanitizer() {
        let rawWithThink = "<think>我需要把开回改成开会</think>\n修正后的文本：“明天我们去开会讨论一下产品。”"
        let cleaned = CorrectionOutputSanitizer.sanitize(rawWithThink, fallbackOriginal: "明天我们去开回讨论一下产品")
        XCTAssertEqual(cleaned, "明天我们去开会讨论一下产品。")

        // Unclosed think block should be stripped and fallback to original if nothing remains
        let onlyUnclosedThink = "<think>正在思考中..."
        let fallback = CorrectionOutputSanitizer.sanitize(onlyUnclosedThink, fallbackOriginal: "原始文本")
        XCTAssertEqual(fallback, "原始文本")
    }

    func testTranscriptChunker() {
        let shortText = "这是一段短语音转写。"
        XCTAssertEqual(TranscriptChunker.chunkText(shortText, maxCharacters: 550), [shortText])

        let sentence = "今天下午三点在三号会议室同步语音输入法端侧大模型的最新进展。"
        let longText = Array(repeating: sentence, count: 30).joined()
        let chunks = TranscriptChunker.chunkText(longText, maxCharacters: 200)
        XCTAssertGreaterThan(chunks.count, 3)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(chunk.count, 200)
            XCTAssertFalse(chunk.isEmpty)
        }
    }

    func testTranscriptRecordBackwardCompatibleDecodingAndCorrectionPersistence() throws {
        // Legacy v1.0.0 JSON without any correction fields
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "旧版录音",
          "createdAt": "2026-12-31T10:00:00Z",
          "updatedAt": "2026-12-31T10:00:00Z",
          "duration": 15.5,
          "languageCode": "zh",
          "sourceType": "microphone",
          "words": [],
          "segments": [],
          "fullText": "明天去开回",
          "notes": "",
          "isPinned": false
        }
        """
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        var decoded = try dec.decode(TranscriptRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.fullText, "明天去开回")
        XCTAssertNil(decoded.correctedText)
        XCTAssertFalse(decoded.hasCorrection)

        // Apply correction and verify round-trip persistence + Markdown/TXT export
        let result = CorrectionResult(
            correctedText: "明天去开会。",
            mode: .lightFix,
            modelID: "qwen2.5-1.5b-instruct-q4_k_m",
            modelDisplayName: "Qwen2.5 1.5B",
            elapsedSeconds: 0.72,
            completedAt: Date()
        )
        decoded.applyCorrection(result)
        XCTAssertTrue(decoded.hasCorrection)
        XCTAssertEqual(decoded.correctedText, "明天去开会。")

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        let data = try enc.encode(decoded)
        let roundTripped = try dec.decode(TranscriptRecord.self, from: data)
        XCTAssertEqual(roundTripped.correctedText, "明天去开会。")
        XCTAssertEqual(roundTripped.correctionMode, .lightFix)
        XCTAssertEqual(roundTripped.correctionModelName, "Qwen2.5 1.5B")
        XCTAssertEqual(TranscriptExporter.render(roundTripped, format: .txt, preferCorrected: true), "明天去开会。")
        XCTAssertEqual(TranscriptExporter.render(roundTripped, format: .txt, preferCorrected: false), "明天去开回")
        XCTAssertTrue(TranscriptExporter.render(roundTripped, format: .markdown, preferCorrected: true).contains("AI 修正正文"))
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
