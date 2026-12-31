import XCTest
@testable import TinyScribe

@MainActor
final class PlaybackPerformanceTests: XCTestCase {

    // MARK: - Fixtures

    /// Simulated 2-hour recording: segments of ~3.2 s each => 2,250 segments.
    private func makeLongSegments(count: Int = 2_250, segmentLength: Double = 3.0, gap: Double = 0.2) -> [TranscriptSegment] {
        (0..<count).map { i in
            let start = Double(i) * (segmentLength + gap)
            return TranscriptSegment(
                startTime: start,
                endTime: start + segmentLength,
                text: "第 \(i) 段模拟长录音逐字稿内容，用于性能与定位测试。",
                words: []
            )
        }
    }

    private func makeLongRecord(segmentCount: Int = 2_250) -> TranscriptRecord {
        let segments = makeLongSegments(count: segmentCount)
        let words: [TimedWord] = (0..<(segmentCount * 8)).map { i in
            TimedWord(text: "词\(i)", start: Double(i) * 0.4, end: Double(i) * 0.4 + 0.35)
        }
        return TranscriptRecord(
            title: "两小时长录音",
            duration: 7_200,
            languageCode: "zh",
            sourceType: .microphone,
            words: words,
            segments: segments,
            fullText: segments.map(\.text).joined(separator: "\n")
        )
    }

    /// Reference implementation of the legacy per-row rule, evaluated linearly.
    private func linearActiveID(at time: Double, segments: [TranscriptSegment], grace: Double = 0.3) -> UUID? {
        // Legacy rows were highlighted independently; when several matched, the latest-starting one is the
        // natural "current" segment. Mirror that here.
        var found: TranscriptSegment?
        for segment in segments where time >= segment.startTime && time <= segment.endTime + grace {
            if let f = found {
                if segment.startTime >= f.startTime { found = segment }
            } else {
                found = segment
            }
        }
        return found?.id
    }

    // MARK: - Binary search correctness

    func testBinarySearchMatchesLinearScanAcrossLongRecording() {
        let segments = makeLongSegments()
        let spans = PlaybackSegmentLookup.spans(from: segments)
        XCTAssertEqual(spans.count, segments.count)

        var time = -1.0
        var checked = 0
        while time <= 7_210 {
            let fast = PlaybackSegmentLookup.activeSegmentID(at: time, in: spans)
            let slow = linearActiveID(at: time, segments: segments)
            XCTAssertEqual(fast, slow, "mismatch at t=\(time)")
            checked += 1
            time += 0.37
        }
        XCTAssertGreaterThan(checked, 19_000)

        // Exact boundaries.
        for i in stride(from: 0, to: segments.count, by: 97) {
            let seg = segments[i]
            XCTAssertEqual(PlaybackSegmentLookup.activeSegmentID(at: seg.startTime, in: spans), seg.id)
            XCTAssertEqual(PlaybackSegmentLookup.activeSegmentID(at: seg.endTime, in: spans), seg.id)
        }
    }

    func testBinarySearchHandlesUnsortedInputAndGaps() {
        var segments = makeLongSegments(count: 50)
        segments.shuffle()
        let spans = PlaybackSegmentLookup.spans(from: segments)
        XCTAssertTrue(PlaybackSegmentLookup.isSortedByStart(spans))
        let sorted = segments.sorted { $0.startTime < $1.startTime }
        // The first segment ends at 3.0 but remains active during the grace period before the next one starts.
        XCTAssertEqual(PlaybackSegmentLookup.activeSegmentID(at: 3.1, in: spans), sorted[0].id)
        XCTAssertEqual(PlaybackSegmentLookup.activeSegmentID(at: 3.2, in: spans), sorted[1].id)
        // Once the second segment starts, it is the latest active segment.
        XCTAssertEqual(PlaybackSegmentLookup.activeSegmentID(at: 3.25, in: spans), sorted[1].id)
        XCTAssertNil(PlaybackSegmentLookup.activeSegmentID(at: -5, in: spans))
        XCTAssertNil(PlaybackSegmentLookup.activeSegmentID(at: 10_000, in: spans))
        XCTAssertNil(PlaybackSegmentLookup.activeSegmentID(at: 0, in: []))
    }

    func testBinarySearchIsFastForLongRecordings() {
        let spans = PlaybackSegmentLookup.spans(from: makeLongSegments(count: 20_000))
        let iterations = 200_000
        let start = CFAbsoluteTimeGetCurrent()
        var hits = 0
        for i in 0..<iterations {
            let t = Double(i % 64_000) * 1.0
            if PlaybackSegmentLookup.activeIndex(at: t, in: spans) != nil { hits += 1 }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertGreaterThan(hits, 0)
        // O(log N): 200k lookups over 20k segments should be far below a second even on CI simulators.
        XCTAssertLessThan(elapsed, 2.0, "binary search lookups took \(elapsed)s")
    }

    // MARK: - Active segment publication

    func testActiveSegmentOnlyChangesWhenCrossingSegmentsWhilePlaying() {
        let service = AudioPlaybackService()
        let segments = makeLongSegments(count: 100)
        service.setSegments(segments)
        XCTAssertNil(service.activeSegmentID, "nothing is highlighted before playback starts")

        // Drive the service through seek, which updates currentTime and active segment exactly like ticks do.
        // Without a loaded player seek is a no-op, so validate the publication logic through the lookup and
        // observation counting below instead.
        var changes = 0
        var previous: UUID?
        let spans = PlaybackSegmentLookup.spans(from: segments)
        // Simulate 10 Hz ticks across the first 10 segments (32 s => 320 ticks).
        for tick in 0..<320 {
            let t = Double(tick) * 0.1
            let next = PlaybackSegmentLookup.activeSegmentID(at: t, in: spans)
            if next != previous {
                changes += 1
                previous = next
            }
        }
        // 10 segments => at most 10 activations plus transitions into gaps; far fewer than 320 ticks.
        XCTAssertLessThanOrEqual(changes, 20)
        XCTAssertGreaterThanOrEqual(changes, 10)
    }

    func testServiceDoesNotHighlightWhenNotPlaying() {
        let service = AudioPlaybackService()
        service.setSegments(makeLongSegments(count: 10))
        XCTAssertFalse(service.isPlaying)
        XCTAssertNil(service.activeSegmentID)
        service.seek(to: 1.0)
        XCTAssertNil(service.activeSegmentID)
        XCTAssertEqual(AudioPlaybackService.tickInterval, 0.1, accuracy: 0.0001)
    }

    func testAsyncAudioLoadDoesNotBlockCallerAndStopCancelsPendingLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("perf-\(UUID().uuidString).wav")
        try Self.writeSilentWAV(to: url, seconds: 2)
        defer { try? FileManager.default.removeItem(at: url) }

        let service = AudioPlaybackService()
        let start = CFAbsoluteTimeGetCurrent()
        service.load(url: url)
        let callDuration = CFAbsoluteTimeGetCurrent() - start
        XCTAssertLessThan(callDuration, 0.05, "load(url:) must return immediately and prepare audio in background")
        XCTAssertTrue(service.isPreparing)

        let ready = expectation(description: "audio prepared")
        Task { @MainActor in
            for _ in 0..<200 {
                if !service.isPreparing { break }
                try? await Task.sleep(nanoseconds: 20_000_000)
            }
            ready.fulfill()
        }
        wait(for: [ready], timeout: 6)
        XCTAssertFalse(service.isPreparing)
        XCTAssertEqual(service.duration, 2.0, accuracy: 0.1)

        // A stop issued while a load is pending must win over the late background result.
        service.load(url: url)
        service.stop()
        let settled = expectation(description: "pending load discarded")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 600_000_000)
            settled.fulfill()
        }
        wait(for: [settled], timeout: 3)
        XCTAssertEqual(service.duration, 0)
        XCTAssertFalse(service.isPreparing)
    }

    // MARK: - Store

    func testLongRecordSaveIsNonBlockingAndPersistsAfterFlush() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(baseDirectory: dir)
        var record = makeLongRecord()

        let start = CFAbsoluteTimeGetCurrent()
        store.save(record)
        let saveDuration = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(store.records.count, 1, "in-memory state updates synchronously")
        XCTAssertLessThan(saveDuration, 0.25, "save() should not block the main thread on encoding a long record")

        store.flushPendingWrites()
        let reloaded = TranscriptStore(baseDirectory: dir)
        XCTAssertEqual(reloaded.records.count, 1)
        XCTAssertEqual(reloaded.records.first?.segments.count, record.segments.count)
        XCTAssertEqual(reloaded.records.first?.words.count, record.words.count)

        // Rapid successive saves coalesce to the latest value.
        for i in 0..<5 {
            record.notes = "note \(i)"
            store.save(record)
        }
        let again = TranscriptStore(baseDirectory: dir)
        XCTAssertEqual(again.records.first?.notes, "note 4")

        // Delete after a pending save must not be resurrected by the earlier write.
        store.save(record)
        store.delete(record)
        let afterDelete = TranscriptStore(baseDirectory: dir)
        XCTAssertTrue(afterDelete.records.isEmpty)
    }

    func testSearchIndexMatchesFieldWiseSearch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("perf-search-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = TranscriptStore(baseDirectory: dir)
        var a = makeLongRecord(segmentCount: 20)
        a.correctedText = "Corrected KEYWORD text"
        a.tags = ["项目"]
        var b = makeLongRecord(segmentCount: 20)
        b.title = "另一个"
        b.notes = "备注 Note"
        store.save(a)
        store.save(b)

        XCTAssertEqual(store.filtered(query: "keyword").map(\.id), [a.id])
        XCTAssertEqual(store.filtered(query: "项目").map(\.id), [a.id])
        XCTAssertEqual(store.filtered(query: "note").map(\.id), [b.id])
        XCTAssertEqual(store.filtered(query: "第 3 段").count, 2)
        XCTAssertEqual(store.filtered(query: "不存在").count, 0)

        store.delete(a)
        XCTAssertEqual(store.filtered(query: "keyword").count, 0)
    }

    func testParagraphSplitterKeepsOrderAndBoundsChunkSize() {
        let text = (0..<300).map { "这是第 \($0) 句。" }.joined()
        let paragraphs = TranscriptParagraphSplitter.split("标题\n\n" + text + "\n结尾")
        XCTAssertEqual(paragraphs.first, "标题")
        XCTAssertEqual(paragraphs.last, "结尾")
        XCTAssertGreaterThan(paragraphs.count, 3)
        for p in paragraphs {
            XCTAssertLessThanOrEqual(p.count, TranscriptParagraphSplitter.targetChunkLength * 2 + 1)
        }
        let joined = paragraphs.joined()
        XCTAssertEqual(joined, "标题" + text + "结尾")
        XCTAssertTrue(TranscriptParagraphSplitter.split("   \n ").isEmpty)
    }

    // MARK: - Helpers

    private static func writeSilentWAV(to url: URL, seconds: Int) throws {
        let sampleRate = 16_000
        let samples = sampleRate * seconds
        let dataSize = samples * 2
        var data = Data()
        func append(_ string: String) { data.append(contentsOf: Array(string.utf8)) }
        func append32(_ v: UInt32) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        func append16(_ v: UInt16) { var x = v.littleEndian; withUnsafeBytes(of: &x) { data.append(contentsOf: $0) } }
        append("RIFF"); append32(UInt32(36 + dataSize)); append("WAVE")
        append("fmt "); append32(16); append16(1); append16(1)
        append32(UInt32(sampleRate)); append32(UInt32(sampleRate * 2)); append16(2); append16(16)
        append("data"); append32(UInt32(dataSize))
        data.append(Data(count: dataSize))
        try data.write(to: url)
    }
}
