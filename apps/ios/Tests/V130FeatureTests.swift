import AVFoundation
import Foundation
import PDFKit
import XCTest
import zlib
@testable import TinyScribe

private final class V130XMLCollector: NSObject, XMLParserDelegate {
    var text = ""
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        text += string
    }
}

@MainActor
final class V130FeatureTests: XCTestCase {
    private var temporaryDirectories: [URL] = []

    override func tearDownWithError() throws {
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
    }

    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tinyscribe-v130-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        temporaryDirectories.append(url)
        return url
    }

    private func record(title: String = "中文会议记录") -> TranscriptRecord {
        TranscriptRecord(
            title: title,
            duration: 4,
            languageCode: "zh",
            sourceType: .importedFile,
            words: [],
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "今天讨论发布计划。", words: []),
                TranscriptSegment(startTime: 1, endTime: 2, text: "我负责明天提交报告。", words: []),
                TranscriptSegment(startTime: 2, endTime: 3, text: "请在周五之前完成。", words: []),
                TranscriptSegment(startTime: 3, endTime: 4, text: "没有问题。", words: [])
            ],
            fullText: "今天讨论发布计划。我负责明天提交报告。请在周五之前完成。没有问题。"
        )
    }

    private func labeledRecord() -> TranscriptRecord {
        var value = record()
        for i in value.segments.indices {
            let speaker = i % 2 + 1
            value.segments[i].speakerID = "speaker-\(speaker)"
            value.segments[i].speakerLabel = "说话人 \(speaker)"
        }
        return value
    }

    private func voice(_ frequency: Double, seconds: Double = 1) -> [Float] {
        let count = Int(SpeakerDiarizer.sampleRate * seconds)
        return (0..<count).map { index in
            let t = Double(index) / SpeakerDiarizer.sampleRate
            let fundamental = sin(2 * Double.pi * frequency * t)
            let harmonic = 0.35 * sin(4 * Double.pi * frequency * t)
            return Float(0.3 * fundamental + 0.3 * harmonic)
        }
    }

    private func alternatingAudio() -> [Float] {
        voice(110) + voice(320) + voice(110) + voice(320)
    }

    private func unzip(_ data: Data) throws -> [String: Data] {
        let bytes = [UInt8](data)
        func u16(_ offset: Int) throws -> Int {
            guard offset >= 0, offset + 2 <= bytes.count else {
                throw NSError(domain: "ZIPTest", code: 1)
            }
            return Int(bytes[offset]) | (Int(bytes[offset + 1]) << 8)
        }
        func u32(_ offset: Int) throws -> Int {
            try u16(offset) | (u16(offset + 2) << 16)
        }
        XCTAssertGreaterThanOrEqual(bytes.count, 22)
        let end = bytes.count - 22
        XCTAssertEqual(try u32(end), 0x06054b50)
        let count = try u16(end + 10)
        var cursor = try u32(end + 16)
        var files: [String: Data] = [:]
        for _ in 0..<count {
            XCTAssertEqual(try u32(cursor), 0x02014b50)
            XCTAssertEqual(try u16(cursor + 10), 0)
            let checksum = try u32(cursor + 16)
            let compressed = try u32(cursor + 20)
            let size = try u32(cursor + 24)
            let nameLength = try u16(cursor + 28)
            let extraLength = try u16(cursor + 30)
            let commentLength = try u16(cursor + 32)
            let local = try u32(cursor + 42)
            let name = String(decoding: bytes[(cursor + 46)..<(cursor + 46 + nameLength)], as: UTF8.self)
            XCTAssertEqual(try u32(local), 0x04034b50)
            let start = try local + 30 + u16(local + 26) + u16(local + 28)
            XCTAssertEqual(compressed, size)
            let content = Data(bytes[start..<(start + size)])
            let actual = content.withUnsafeBytes { buffer in
                Int(crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count)))
            }
            XCTAssertEqual(actual, checksum)
            files[name] = content
            cursor += 46 + nameLength + extraLength + commentLength
        }
        return files
    }

    func testCERCountsSubstitutionsDeletionsAndInsertions() {
        XCTAssertEqual(CERCalculator.cer(reference: "今天开会", hypothesis: "今天开会。"), 0)
        let result = CERCalculator.calculate(reference: "我们明天开会", hypothesis: "我们后天会")
        XCTAssertEqual(result.referenceCount, 6)
        XCTAssertEqual(result.substitutions, 1)
        XCTAssertEqual(result.deletions, 1)
        XCTAssertEqual(result.rate, 2.0 / 6.0, accuracy: 0.000001)
        XCTAssertEqual(CERCalculator.calculate(reference: "你好", hypothesis: "你好啊").insertions, 1)
        XCTAssertEqual(CERCalculator.cer(reference: "", hypothesis: ""), 0)
        XCTAssertEqual(CERCalculator.cer(reference: "", hypothesis: "新增"), 1)
        XCTAssertEqual(CERCalculator.cer(reference: "ＡＢＣ", hypothesis: "abc"), 0)
    }

    func testBundledChineseCorrectionBenchmark() throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "zh_correction_benchmark", withExtension: "json"))
        let dataset = try CorrectionBenchmarkDataset.load(from: url)
        XCTAssertGreaterThanOrEqual(dataset.samples.count, 14)
        XCTAssertEqual(Set(dataset.samples.map(\.id)).count, dataset.samples.count)
        let hypotheses = Dictionary(uniqueKeysWithValues: dataset.samples.map { ($0.id, $0.exampleCorrection) })
        let report = try CorrectionBenchmarkEvaluator.evaluate(dataset, hypotheses: hypotheses)
        XCTAssertEqual(report.rows.count, dataset.samples.count)
        XCTAssertLessThan(report.afterCER, report.beforeCER)
        XCTAssertEqual(report.afterCER, 0, accuracy: 0.000001)
        XCTAssertThrowsError(try CorrectionBenchmarkEvaluator.evaluate(dataset, hypotheses: [:]))
    }

    func testCorrectionGuardPreservesMeaningAndVocabulary() {
        let original = "请用 SwiftUI 在周五下午3点提交20份报告"
        let good = CorrectionGuard.evaluate(original: original, corrected: original + "。")
        XCTAssertFalse(good.reverted)

        for bad in [
            "请用 SwiftUI 在周五下午5点提交20份报告",
            "请用 Flutter 在周五下午3点提交20份报告",
            "今天天气很好我们出去散步吧",
            ""
        ] {
            let decision = CorrectionGuard.evaluate(original: original, corrected: bad)
            XCTAssertTrue(decision.reverted, bad)
            XCTAssertEqual(decision.text, original)
        }

        let term = CorrectionGuard.evaluate(original: "今天使用声记完成会议记录", corrected: "今天使用声迹完成会议记录", preferredTerms: ["声记"])
        XCTAssertTrue(term.reverted)
        XCTAssertTrue(CorrectionGuard.evaluate(original: "请准备二十份会议资料", corrected: "请准备三十份会议资料").reverted)
        XCTAssertTrue(CorrectionGuard.evaluate(original: "我不同意这个项目今天上线", corrected: "我同意这个项目今天上线").reverted)
    }

    func testCustomPromptGuardAllowsStructuredListsButRejectsInventedFacts() {
        let original = "张三周五前完成设计稿，李四负责准备会议资料。"
        let output = "1. 张三周五前完成设计稿\n2. 李四负责准备会议资料"
        let accepted = CorrectionGuard.evaluate(original: original, corrected: output, isCustomPrompt: true)
        XCTAssertFalse(accepted.reverted)
        XCTAssertEqual(accepted.text, output)

        let rejected = CorrectionGuard.evaluate(original: original, corrected: "张三需要在30天内完成设计稿", isCustomPrompt: true)
        XCTAssertTrue(rejected.reverted)

        var value = labeledRecord()
        let folder = UUID()
        value.folderID = folder
        value.tags = ["会议"]
        value.applyCorrection(CorrectionResult(
            correctedText: accepted.text,
            mode: .lightFix,
            customPromptName: "待办提炼",
            modelID: "test",
            modelDisplayName: "Test",
            elapsedSeconds: 1,
            completedAt: Date(),
            guardNotices: ["测试提示"]
        ))
        value.summaryText = "## 摘要\n讨论发布计划。\n## 待办\n- [ ] 说话人 2 明天提交报告"
        XCTAssertEqual(value.folderID, folder)
        XCTAssertEqual(value.tags, ["会议"])
        XCTAssertEqual(value.correctionGuardNotices, ["测试提示"])
        XCTAssertEqual(value.speakers.count, 2)
        XCTAssertTrue(value.summaryInput.contains("说话人 2：我负责明天提交报告。"))
        let markdown = TranscriptExporter.render(value, format: .pdf)
        XCTAssertTrue(markdown.contains("讨论发布计划"))
        XCTAssertTrue(markdown.contains("待办提炼") || markdown.contains("AI 修正正文"))
        XCTAssertTrue(markdown.contains("说话人 2"))
    }

    func testSpeakerFeaturesAndDiarization() throws {
        XCTAssertNil(SpeakerDiarizer.extractFeatures(samples: [Float](repeating: 0, count: 16000)))
        let feature = try XCTUnwrap(SpeakerDiarizer.extractFeatures(samples: voice(110)))
        XCTAssertEqual(feature.count, 15)
        XCTAssertTrue(feature.allSatisfy { $0.isFinite })
        XCTAssertEqual(SpeakerDiarizer.cosineSimilarity(feature, feature), 1, accuracy: 0.0001)

        let result = try SpeakerDiarizer.diarize(samples: alternatingAudio(), segments: record().segments)
        XCTAssertEqual(result.map(\.speakerLabel), ["说话人 1", "说话人 2", "说话人 1", "说话人 2"])
        XCTAssertThrowsError(try SpeakerDiarizer.diarize(samples: [], segments: []))
    }

    func testSpeakerRenamingAndClearing() throws {
        var value = labeledRecord()
        value.summaryText = "说话人 1 与说话人 10 讨论；说话人 2 提交报告。"
        XCTAssertTrue(value.renameSpeaker(id: "speaker-1", to: "  张三  "))
        XCTAssertEqual(value.segments[0].speakerLabel, "张三")
        XCTAssertEqual(value.segments[2].speakerLabel, "张三")
        XCTAssertEqual(value.segments[1].speakerLabel, "说话人 2")
        XCTAssertEqual(value.summaryText, "张三 与说话人 10 讨论；说话人 2 提交报告。")
        XCTAssertFalse(value.renameSpeaker(id: "speaker-1", to: " "))
        let decoded = try JSONDecoder().decode(TranscriptRecord.self, from: JSONEncoder().encode(value))
        XCTAssertEqual(decoded.segments, value.segments)
        value.clearSpeakers()
        XCTAssertTrue(value.speakers.isEmpty)
    }

    func testDiarizationReadsLocalAudioFile() async throws {
        let url = try directory().appendingPathComponent("speakers.wav")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false))
        let samples = alternatingAudio()
        do {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)))
            buffer.frameLength = AVAudioFrameCount(samples.count)
            let channel = try XCTUnwrap(buffer.floatChannelData?[0])
            for i in samples.indices { channel[i] = samples[i] }
            try file.write(from: buffer)
        }
        let result = try await SpeakerDiarizer.diarize(url: url, segments: record().segments)
        XCTAssertEqual(result.map(\.speakerID), ["speaker-1", "speaker-2", "speaker-1", "speaker-2"])
    }

    func testEveryExportFormatIncludesSpeakerLabels() throws {
        var value = labeledRecord()
        value.renameSpeaker(id: "speaker-1", to: "张三")
        value.renameSpeaker(id: "speaker-2", to: "李四")
        for corrected in [false, true] {
            value.correctedText = corrected ? "会议修正稿。" : nil
            for format in ExportFormat.allCases {
                let text: String
                switch format {
                case .docx:
                    let files = try unzip(TranscriptExporter.renderData(value, format: format, preferCorrected: corrected))
                    let collector = V130XMLCollector()
                    let parser = XMLParser(data: try XCTUnwrap(files["word/document.xml"]))
                    parser.delegate = collector
                    XCTAssertTrue(parser.parse())
                    text = collector.text
                case .pdf:
                    let document = try XCTUnwrap(PDFDocument(data: TranscriptExporter.renderData(value, format: format, preferCorrected: corrected)))
                    text = document.string ?? ""
                default:
                    let data = TranscriptExporter.renderData(value, format: format, preferCorrected: corrected)
                    text = String(decoding: data, as: UTF8.self)
                }
                XCTAssertTrue(text.contains("张三"), "\(format) missing first speaker")
                XCTAssertTrue(text.contains("李四"), "\(format) missing second speaker")
            }
        }
    }

    func testDOCXIsValidOfficePackageWithEscapedChinese() throws {
        var value = labeledRecord()
        value.title = "研发会议 <第一期> & 计划"
        value.tags = ["产品"]
        value.summaryText = "摘要：确定发布日期。\n待办：明天提交报告。"
        value.notes = "控制字符\u{0001}不应破坏文件"
        let url = try TranscriptExporter.writeTemporaryFile(for: value, format: .docx)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(url.pathExtension, "docx")
        let data = try Data(contentsOf: url)
        XCTAssertEqual(Array(data.prefix(4)), [0x50, 0x4b, 0x03, 0x04])
        let files = try unzip(data)
        for path in ["[Content_Types].xml", "_rels/.rels", "word/document.xml", "word/styles.xml", "word/_rels/document.xml.rels"] {
            let content = try XCTUnwrap(files[path], path)
            XCTAssertTrue(XMLParser(data: content).parse(), path)
        }
        let xml = String(decoding: try XCTUnwrap(files["word/document.xml"]), as: UTF8.self)
        XCTAssertTrue(xml.contains("&lt;第一期&gt;"))
        XCTAssertTrue(xml.contains("&amp;"))
        XCTAssertTrue(xml.contains("今天讨论发布计划。"))
        XCTAssertTrue(xml.contains("明天提交报告"))
    }

    func testPDFContainsChineseMetadataSummaryAndMultiplePages() throws {
        var value = labeledRecord()
        value.summaryText = "本周发布新版本。\n待办：完成测试。"
        value.correctedText = String(repeating: "这是一段用于验证中文分页的修正内容。\n", count: 100)
        let url = try TranscriptExporter.writeTemporaryFile(for: value, format: .pdf)
        defer { try? FileManager.default.removeItem(at: url) }
        let data = try Data(contentsOf: url)
        XCTAssertEqual(String(decoding: data.prefix(5), as: UTF8.self), "%PDF-")
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertGreaterThan(pdf.pageCount, 1)
        let text = pdf.string ?? ""
        for expected in ["中文会议记录", "日期", "时长", "本周发布新版本", "完成测试", "说话人 1"] {
            XCTAssertTrue(text.contains(expected), expected)
        }
    }

    func testFoldersAndTagsPersistAndFilter() throws {
        let dir = try directory()
        let store = TranscriptStore(baseDirectory: dir)
        let first = try XCTUnwrap(store.createFolder(name: " 项目会议 "))
        let second = try XCTUnwrap(store.createFolder(name: "访谈"))
        XCTAssertNil(store.createFolder(name: "项目会议"))
        XCTAssertNil(store.createFolder(name: " "))
        let a = record(title: "A")
        let b = record(title: "B")
        let c = record(title: "C")
        store.save(a); store.save(b); store.save(c)
        store.moveRecords(ids: [a.id, b.id], to: first.id)
        store.setTags(recordID: a.id, tags: TranscriptOrganization.parseTags("产品， 重要,产品、发布"))
        store.setTags(recordID: b.id, tags: ["产品"])
        XCTAssertTrue(store.renameFolder(id: first.id, name: "核心项目"))

        let reloaded = TranscriptStore(baseDirectory: dir)
        XCTAssertEqual(reloaded.folders.count, 2)
        XCTAssertEqual(reloaded.folder(id: first.id)?.name, "核心项目")
        XCTAssertEqual(Set(reloaded.filtered(query: "", folder: .folder(first.id), tag: nil).map(\.id)), Set([a.id, b.id]))
        XCTAssertEqual(reloaded.filtered(query: "", folder: .folder(first.id), tag: "重要").map(\.id), [a.id])
        XCTAssertEqual(reloaded.filtered(query: "重要", folder: .all, tag: nil).map(\.id), [a.id])
        XCTAssertEqual(reloaded.filtered(query: "", folder: .unfiled, tag: nil).map(\.id), [c.id])

        reloaded.moveRecords(ids: [b.id], to: second.id)
        XCTAssertTrue(reloaded.deleteFolder(id: first.id))
        let final = TranscriptStore(baseDirectory: dir)
        XCTAssertEqual(final.records.count, 3)
        XCTAssertNil(final.records.first(where: { $0.id == a.id })?.folderID)
        XCTAssertEqual(final.records.first(where: { $0.id == a.id })?.tags, ["产品", "重要", "发布"])
        XCTAssertEqual(final.records.first(where: { $0.id == b.id })?.folderID, second.id)
    }

    func testLegacyTranscriptDecodesWithoutNewFields() throws {
        var value = labeledRecord()
        value.folderID = UUID()
        value.tags = ["旧记录"]
        let encoded = try JSONEncoder().encode(value)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "folderID")
        object.removeValue(forKey: "tags")
        object.removeValue(forKey: "correctionGuardNotices")
        var segments = try XCTUnwrap(object["segments"] as? [[String: Any]])
        for i in segments.indices {
            segments[i].removeValue(forKey: "speakerID")
            segments[i].removeValue(forKey: "speakerLabel")
        }
        object["segments"] = segments
        let legacy = try JSONDecoder().decode(TranscriptRecord.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(legacy.folderID)
        XCTAssertEqual(legacy.tags, [])
        XCTAssertTrue(legacy.speakers.isEmpty)
    }

    func testBatchImportPreservesDestinationForEveryFile() async throws {
        let store = TranscriptStore(baseDirectory: try directory())
        let folder = try XCTUnwrap(store.createFolder(name: "批量导入"))
        let queue = ImportQueue()
        let urls = [URL(fileURLWithPath: "/tmp/v130-a.m4a"), URL(fileURLWithPath: "/tmp/v130-b.m4a")]
        var processed = 0
        queue.enqueue(
            urls,
            needsSecurityScope: false,
            destination: ImportDestination(folderID: folder.id, tags: ["批量", "会议"], diarize: true),
            onStart: {},
            process: { [self] item, _ in
                var imported = record(title: item.url.lastPathComponent)
                item.destination.apply(to: &imported, existingFolders: store.folders)
                XCTAssertTrue(item.destination.diarize)
                imported.segments = (try? SpeakerDiarizer.diarize(samples: alternatingAudio(), segments: imported.segments)) ?? imported.segments
                store.save(imported)
                processed += 1
            },
            onFinish: { _ in }
        )
        await queue.waitUntilIdle()
        XCTAssertEqual(processed, 2)
        let archived = store.filtered(query: "", folder: .folder(folder.id), tag: "批量")
        XCTAssertEqual(archived.count, 2)
        for item in archived {
            XCTAssertEqual(item.tags, ["批量", "会议"])
            let files = try unzip(TranscriptExporter.renderData(item, format: .docx))
            XCTAssertTrue(String(decoding: try XCTUnwrap(files["word/document.xml"]), as: UTF8.self).contains("说话人 2"))
        }
    }

    func testLiveActivityStateAndEmbeddedExtension() throws {
        let now = Date(timeIntervalSince1970: 1000)
        let recording = RecordingActivityAttributes.ContentState(isPaused: false, elapsedSeconds: 65, now: now)
        XCTAssertEqual(recording.statusText, "录音中")
        XCTAssertEqual(recording.timerStartDate, now.addingTimeInterval(-65))
        let paused = RecordingActivityAttributes.ContentState(isPaused: true, elapsedSeconds: 65, now: now)
        XCTAssertEqual(paused.statusText, "已暂停")
        XCTAssertEqual(paused.formattedElapsed, "01:05")
        let decoded = try JSONDecoder().decode(RecordingActivityAttributes.ContentState.self, from: JSONEncoder().encode(paused))
        XCTAssertEqual(decoded, paused)
        XCTAssertTrue(RecordingActivityAttributes.isRecordingURL(RecordingActivityAttributes.recordingURL))
        XCTAssertFalse(RecordingActivityAttributes.isRecordingURL(URL(fileURLWithPath: "/tmp/audio.m4a")))

        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey: "NSSupportsLiveActivities") as? Bool, true)
        let plugins = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensionBundle = try XCTUnwrap(Bundle(url: plugins.appendingPathComponent("TinyScribeLiveActivityExtension.appex")))
        XCTAssertEqual(extensionBundle.bundleIdentifier, "com.doctoroyy.tinyscribe.widgets")
        let info = extensionBundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any]
        XCTAssertEqual(info?["NSExtensionPointIdentifier"] as? String, "com.apple.widgetkit-extension")
    }
}
