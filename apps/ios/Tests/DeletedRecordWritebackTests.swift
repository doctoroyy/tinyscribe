import XCTest
@testable import TinyScribe

/// 录音 / 导入后的后台 AI 修正、摘要、说话人区分完成前，记录被删除时不得重新出现。
@MainActor
final class DeletedRecordWritebackTests: XCTestCase {

    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("deleted-writeback-\(UUID().uuidString)", isDirectory: true)
    }

    private func makeRecord(text: String = "今天天气很好我们开会") -> TranscriptRecord {
        TranscriptRecord(
            title: "测试录音",
            duration: 12,
            languageCode: "zh",
            sourceType: .microphone,
            words: [TimedWord(text: text, start: 0, end: 2)]
        )
    }

    private func makeResult(_ text: String = "今天天气很好，我们开会。") -> CorrectionResult {
        CorrectionResult(
            correctedText: text,
            mode: .lightFix,
            modelID: "test-llm",
            modelDisplayName: "Test LLM",
            elapsedSeconds: 0.5,
            completedAt: Date()
        )
    }

    func testBackgroundCorrectionDoesNotResurrectDeletedRecord() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(baseDirectory: dir)
        let original = makeRecord()
        store.save(original)

        // 修正仍在后台进行时，用户删除了记录。
        store.delete(original)

        // 修正完成，按后台任务的写回流程处理。
        let latest = store.records.first(where: { $0.id == original.id })
        if let updated = TranscriptBackgroundWriteback.correctedRecord(original: original, latest: latest, result: makeResult()) {
            store.saveIfPresent(updated)
        }

        XCTAssertTrue(store.records.isEmpty, "已删除的记录不应因后台修正完成而复活")
        store.flushPendingWrites()
        let reloaded = TranscriptStore(baseDirectory: dir)
        XCTAssertTrue(reloaded.records.isEmpty, "磁盘上也不应重新出现已删除的记录")
    }

    func testSaveIfPresentRefusesDeletedRecordButUpdatesExistingOne() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(baseDirectory: dir)
        var record = makeRecord()
        store.save(record)

        record.notes = "仍然存在"
        XCTAssertTrue(store.saveIfPresent(record))
        XCTAssertEqual(store.records.first?.notes, "仍然存在")

        store.delete(record)
        record.notes = "迟到的写回"
        XCTAssertFalse(store.saveIfPresent(record))
        XCTAssertTrue(store.records.isEmpty)

        store.flushPendingWrites()
        XCTAssertTrue(TranscriptStore(baseDirectory: dir).records.isEmpty)
    }

    func testTogglePinDoesNotResurrectDeletedRecord() {
        let dir = makeDirectory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(baseDirectory: dir)
        let record = makeRecord()
        store.save(record)
        store.delete(record)
        store.togglePin(record)
        XCTAssertTrue(store.records.isEmpty)
    }

    func testBackgroundCorrectionAppliesWhenRecordUnchanged() {
        let store = TranscriptStore(baseDirectory: makeDirectory())
        let original = makeRecord()
        store.save(original)
        let latest = store.records.first(where: { $0.id == original.id })
        let updated = TranscriptBackgroundWriteback.correctedRecord(original: original, latest: latest, result: makeResult())
        XCTAssertEqual(updated?.correctedText, "今天天气很好，我们开会。")
        if let updated { XCTAssertTrue(store.saveIfPresent(updated)) }
        XCTAssertEqual(store.records.first?.correctedText, "今天天气很好，我们开会。")
    }

    func testBackgroundCorrectionKeepsManualEditAndLatestOrganization() {
        let store = TranscriptStore(baseDirectory: makeDirectory())
        let original = makeRecord()
        store.save(original)

        // 修正期间用户改了正文、标题并置顶。
        var edited = store.records[0]
        edited.fullText = "用户手动改过的正文"
        edited.title = "用户改过的标题"
        edited.isPinned = true
        store.save(edited)

        let latest = store.records.first(where: { $0.id == original.id })
        let updated = TranscriptBackgroundWriteback.correctedRecord(original: original, latest: latest, result: makeResult())
        XCTAssertNil(updated, "用户在修正期间改过正文时，不应被后台修正覆盖")
        XCTAssertEqual(store.records.first?.fullText, "用户手动改过的正文")
        XCTAssertEqual(store.records.first?.title, "用户改过的标题")

        // 只改了标题 / 置顶、正文未变时，修正照常写入，并保留这些改动。
        var organized = original
        organized.title = "只改标题"
        organized.isPinned = true
        store.save(organized)
        let latest2 = store.records.first(where: { $0.id == original.id })
        let updated2 = TranscriptBackgroundWriteback.correctedRecord(original: original, latest: latest2, result: makeResult())
        XCTAssertEqual(updated2?.title, "只改标题")
        XCTAssertEqual(updated2?.isPinned, true)
        XCTAssertEqual(updated2?.correctedText, "今天天气很好，我们开会。")
    }

    func testBackgroundCorrectionKeepsResultWrittenByAnotherCorrection() {
        let store = TranscriptStore(baseDirectory: makeDirectory())
        let original = makeRecord()
        store.save(original)
        var corrected = original
        corrected.applyCorrection(makeResult("另一处修正的结果。"))
        store.save(corrected)

        let latest = store.records.first(where: { $0.id == original.id })
        XCTAssertNil(TranscriptBackgroundWriteback.correctedRecord(original: original, latest: latest, result: makeResult()))
    }
}
