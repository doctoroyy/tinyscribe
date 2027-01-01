import XCTest
@testable import TinyScribe

@MainActor
final class HighAccuracyASRTests: XCTestCase {

    private func makeDefaultsSuite() -> (defaults: UserDefaults, suiteName: String) {
        let suite = "tinyscribe.tests.asr.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return (defaults, suite)
    }

    // MARK: - 1. Hotwords Formatting & Sanitization

    func testChineseHotwordsJoinedWithSpacesWithoutDunhao() {
        let (defaults, suite) = makeDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = CustomVocabularyStore(defaults: defaults, storageKey: "vocab.test")
        store.add(term: "声记")
        store.add(term: "千问")
        store.add(term: "TinyScribe")
        store.add(term: "简丹")

        let bias = store.asrBiasString
        XCTAssertFalse(bias.contains("、"), "TinyASR 热词不得使用中文顿号拼接，否则按空格分词时会 100% 失效")
        XCTAssertTrue(bias.contains(" "), "多个热词应使用空格分隔")
        let tokens = Set(bias.split(separator: " ").map(String.init))
        XCTAssertEqual(tokens, Set(["声记", "千问", "TinyScribe", "简丹"]))
        XCTAssertEqual(Set(store.termsList), Set(["声记", "千问", "TinyScribe", "简丹"]))
    }

    func testHotwordsDeduplicationWhitespaceAndTruncation() {
        let longTerm = String(repeating: "字", count: 40)
        let formatted = CustomVocabularyStore.formatTinyASRBiasString(
            terms: ["  声记 ", "声记", "Qwen、OpenAI，Swift", "qwen", "   ", longTerm],
            maxTerms: 40,
            maxTermLength: 24
        )
        XCTAssertFalse(formatted.contains("、"))
        XCTAssertFalse(formatted.contains("，"))
        let tokens = formatted.split(separator: " ").map(String.init)
        XCTAssertEqual(tokens.count, 5)
        XCTAssertEqual(tokens[0], "声记")
        XCTAssertEqual(tokens[1], "Qwen")
        XCTAssertEqual(tokens[2], "OpenAI")
        XCTAssertEqual(tokens[3], "Swift")
        XCTAssertEqual(tokens[4].count, 24)
    }

    func testModelManagerContextBiasMergesWithSpaceAndBuildsHotwordsList() {
        let (defaults, suite) = makeDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suite) }

        let vocab = CustomVocabularyStore(defaults: defaults, storageKey: "vocab.mm.test")
        vocab.add(term: "声记")
        vocab.add(term: "千问")

        let mm = ModelManager()
        let prevTitle = mm.contextBiasTitle
        let prevNotes = mm.contextBiasNotes
        defer {
            mm.contextBiasTitle = prevTitle
            mm.contextBiasNotes = prevNotes
        }

        mm.contextBiasTitle = "项目周会"
        mm.contextBiasNotes = "产品评审、排期"

        let bias = mm.contextBias(incorporating: vocab, isPro: true)
        XCTAssertFalse(bias.description.contains("、"), "ModelManager 合并后的 contextBias.description 不应含顿号")
        XCTAssertTrue(bias.description.contains("产品评审"))
        XCTAssertTrue(bias.description.contains("排期"))
        XCTAssertTrue(bias.description.contains("声记"))
        XCTAssertTrue(bias.description.contains("千问"))

        let hotwords = mm.hotwordsList(incorporating: vocab, isPro: true)
        XCTAssertTrue(hotwords.contains("声记"))
        XCTAssertTrue(hotwords.contains("千问"))
        XCTAssertTrue(hotwords.contains("项目周会"))
        XCTAssertTrue(hotwords.contains("产品评审"))
    }

    // MARK: - 2. TranscriptRecord Backward Compatibility & asrEngine

    func testTranscriptRecordDecodesLegacyJSONWithoutASREngine() throws {
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "title": "旧版录音",
          "createdAt": 1000,
          "updatedAt": 1000,
          "duration": 12.5,
          "languageCode": "zh",
          "sourceType": "microphone",
          "words": [],
          "segments": [],
          "fullText": "这是一条旧版本保存的录音",
          "notes": "",
          "isPinned": false
        }
        """
        let data = Data(legacyJSON.utf8)
        let decoded = try JSONDecoder().decode(TranscriptRecord.self, from: data)
        XCTAssertEqual(decoded.title, "旧版录音")
        XCTAssertEqual(decoded.fullText, "这是一条旧版本保存的录音")
        XCTAssertNil(decoded.asrEngine, "旧 JSON 无 asrEngine 字段时应解码为 nil")
    }

    func testTranscriptRecordRoundTripsASREngineAndApplyRefinedASR() throws {
        var record = TranscriptRecord(
            title: "测试",
            duration: 5.0,
            languageCode: "zh",
            sourceType: .microphone,
            words: [TimedWord(text: "升级很好用", start: 0, end: 2)],
            asrEngine: AppleSpeechTranscriberService.tinyASREngineID
        )
        XCTAssertEqual(record.asrEngine, "tinyasr")
        XCTAssertFalse(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: record.asrEngine))

        let refinedWords = [
            TimedWord(text: "声记", start: 0.0, end: 0.8),
            TimedWord(text: "很好用。", start: 0.8, end: 2.0)
        ]
        record.applyRefinedASR(
            words: refinedWords,
            asrEngine: AppleSpeechTranscriberService.engineID
        )
        XCTAssertEqual(record.asrEngine, "apple_speech_analyzer")
        XCTAssertEqual(record.fullText, "声记很好用。")
        XCTAssertEqual(record.segments.count, 1)
        XCTAssertTrue(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: record.asrEngine))

        let encoded = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(TranscriptRecord.self, from: encoded)
        XCTAssertEqual(decoded.asrEngine, "apple_speech_analyzer")
        XCTAssertEqual(decoded.fullText, "声记很好用。")
    }

    // MARK: - 3. AppleSpeechTranscriberService Helpers & Writeback Protection

    func testPreferAppleSpeechDefaultsToTrueAndRespectsOverride() {
        let (defaults, suite) = makeDefaultsSuite()
        defer { defaults.removePersistentDomain(forName: suite) }

        XCTAssertTrue(AppleSpeechTranscriberService.preferAppleSpeech(defaults: defaults))
        AppleSpeechTranscriberService.setPreferAppleSpeech(false, defaults: defaults)
        XCTAssertFalse(AppleSpeechTranscriberService.preferAppleSpeech(defaults: defaults))
        AppleSpeechTranscriberService.setPreferAppleSpeech(true, defaults: defaults)
        XCTAssertTrue(AppleSpeechTranscriberService.preferAppleSpeech(defaults: defaults))
    }

    func testLanguageMappingAndHighAccuracyEngineCheck() {
        XCTAssertEqual(AppleSpeechTranscriberService.locale(for: "zh").identifier, "zh-CN")
        XCTAssertEqual(AppleSpeechTranscriberService.locale(for: "en").identifier, "en-US")
        XCTAssertEqual(AppleSpeechTranscriberService.locale(for: "auto").identifier, "zh-CN")

        XCTAssertTrue(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: "apple_speech_analyzer"))
        XCTAssertFalse(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: "tinyasr"))
        XCTAssertFalse(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: nil))
        XCTAssertFalse(AppleSpeechTranscriberService.isHighAccuracyEngine(asrEngine: ""))
    }

    func testRefinedRecordWritebackProtectsDeletedAndUserEditedRecords() {
        let original = TranscriptRecord(
            title: "会议录音",
            duration: 10,
            languageCode: "zh",
            sourceType: .microphone,
            words: [TimedWord(text: "原始草稿", start: 0, end: 2)],
            asrEngine: "tinyasr"
        )
        let refined = AppleTranscriptionResult(
            fullText: "高精度精转正文。",
            words: [TimedWord(text: "高精度精转正文。", start: 0, end: 2)],
            segments: [TranscriptSegment(startTime: 0, endTime: 2, text: "高精度精转正文。", words: [TimedWord(text: "高精度精转正文。", start: 0, end: 2)])],
            elapsedSeconds: 0.4,
            asrEngine: AppleSpeechTranscriberService.engineID
        )

        // 记录已删除：绝不复活
        XCTAssertNil(AppleSpeechTranscriberService.refinedRecord(original: original, latest: nil, result: refined))

        // 精转期间用户手动改过正文：保留用户修改
        var edited = original
        edited.fullText = "用户手动编辑过的内容"
        XCTAssertNil(AppleSpeechTranscriberService.refinedRecord(original: original, latest: edited, result: refined))

        // 记录未改动：正常替换为高精度结果
        let updated = AppleSpeechTranscriberService.refinedRecord(original: original, latest: original, result: refined)
        XCTAssertEqual(updated?.fullText, "高精度精转正文。")
        XCTAssertEqual(updated?.asrEngine, "apple_speech_analyzer")
    }

    // MARK: - 4. Dual-Channel Import Fallback Logic

    func testImportUsesAppleSpeechWhenAvailableAndSkipsTinyASR() async throws {
        let dummyURL = URL(fileURLWithPath: "/tmp/nonexistent-test-audio.m4a")
        var fallbackCalled = false

        let result = try await AudioFileImporter.transcribeAudioFile(
            url: dummyURL,
            languageCode: "zh",
            hotwords: ["声记"],
            preferAppleSpeech: true,
            appleTranscriber: { _, _, hotwords in
                XCTAssertEqual(hotwords, ["声记"])
                let words = [TimedWord(text: "苹果精转结果。", start: 0, end: 3.2)]
                return AppleTranscriptionResult(
                    fullText: "苹果精转结果。",
                    words: words,
                    segments: WordAssembler.buildSegments(from: words),
                    elapsedSeconds: 0.3,
                    asrEngine: AppleSpeechTranscriberService.engineID
                )
            },
            tinyASRFallback: {
                fallbackCalled = true
                return ([TimedWord(text: "TinyASR", start: 0, end: 1)], 1.0)
            }
        )

        XCTAssertFalse(fallbackCalled)
        XCTAssertEqual(result.asrEngine, "apple_speech_analyzer")
        XCTAssertEqual(result.fullText, "苹果精转结果。")
        XCTAssertEqual(result.durationSeconds, 3.2, accuracy: 0.01)
    }

    func testImportFallsBackToTinyASRWhenAppleSpeechFails() async throws {
        let dummyURL = URL(fileURLWithPath: "/tmp/nonexistent-test-audio.m4a")
        var fallbackCalled = false

        let result = try await AudioFileImporter.transcribeAudioFile(
            url: dummyURL,
            languageCode: "zh",
            hotwords: ["声记"],
            preferAppleSpeech: true,
            appleTranscriber: { _, _, _ in
                throw AppleSpeechTranscriberError.assetNotInstalled
            },
            tinyASRFallback: {
                fallbackCalled = true
                return ([TimedWord(text: "TinyASR兜底文本", start: 0, end: 4.5)], 4.5)
            }
        )

        XCTAssertTrue(fallbackCalled)
        XCTAssertEqual(result.asrEngine, "tinyasr")
        XCTAssertEqual(result.fullText, "TinyASR兜底文本")
        XCTAssertEqual(result.durationSeconds, 4.5, accuracy: 0.01)
    }
}
