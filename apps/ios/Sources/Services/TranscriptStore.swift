import Foundation
import Observation
#if canImport(UIKit)
import UIKit
#endif

/// Serial background writer for transcript JSON files.
///
/// `save`/`delete` update the in-memory `records` synchronously (so existing callers and tests keep
/// observing the new state immediately) and hand the disk work to this queue. Operations on the same
/// file are coalesced (only the latest pending state is written) and strictly ordered, and any reader
/// that reloads from disk calls `flush()` first, so persisted results are identical to synchronous writes.
final class TranscriptDiskWriter: @unchecked Sendable {
    static let shared = TranscriptDiskWriter()

    private enum Operation {
        case write(TranscriptRecord)
        case delete(audioURL: URL?)
    }

    private let queue = DispatchQueue(label: "com.doctoroyy.tinyscribe.transcript-disk", qos: .utility)
    private let lock = NSLock()
    private var pending: [URL: Operation] = [:]
    private var drainScheduled = false

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        // Compact output: pretty printing roughly doubles file size and encode time for long transcripts.
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private init() {
        #if canImport(UIKit)
        // Make sure pending writes reach disk before the app is suspended or terminated.
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willTerminateNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.flush()
            }
        }
        #endif
    }

    func enqueueWrite(_ record: TranscriptRecord, to url: URL) {
        enqueue(.write(record), for: url)
    }

    func enqueueDelete(at url: URL, audioURL: URL?) {
        enqueue(.delete(audioURL: audioURL), for: url)
    }

    private func enqueue(_ operation: Operation, for url: URL) {
        lock.lock()
        // A newer operation for the same file supersedes the older pending one.
        // Deleting audio is preserved if a delete is followed by nothing else; a write after delete recreates the file.
        if case .delete(let oldAudio)? = pending[url], case .delete(nil) = operation {
            pending[url] = .delete(audioURL: oldAudio)
        } else {
            pending[url] = operation
        }
        let shouldSchedule = !drainScheduled
        drainScheduled = true
        lock.unlock()
        if shouldSchedule {
            queue.async { [self] in drain() }
        }
    }

    /// Blocks until every queued write/delete has been applied to disk.
    func flush() {
        queue.sync { drain() }
    }

    private func drain() {
        while true {
            lock.lock()
            guard !pending.isEmpty else {
                drainScheduled = false
                lock.unlock()
                return
            }
            let batch = pending
            pending.removeAll(keepingCapacity: true)
            lock.unlock()

            for (url, operation) in batch {
                switch operation {
                case .write(let record):
                    if let data = try? encoder.encode(record) {
                        try? data.write(to: url, options: .atomic)
                    }
                case .delete(let audioURL):
                    try? FileManager.default.removeItem(at: url)
                    if let audioURL {
                        try? FileManager.default.removeItem(at: audioURL)
                    }
                }
            }
        }
    }
}

@MainActor
@Observable
public final class TranscriptStore {
    public let transcriptsDirectory: URL
    public let recordingsDirectory: URL
    public private(set) var records: [TranscriptRecord] = []
    public private(set) var folders: [Folder] = []
    public var organizationError: String?

    /// Lower-cased searchable text per record, rebuilt only when that record is saved/loaded.
    private var searchIndex: [UUID: String] = [:]

    func assignFolders(_ value: [Folder]) {
        folders = value
    }

    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    public init(baseDirectory: URL? = nil) {
        let root: URL
        if let custom = baseDirectory {
            root = custom
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            root = appSupport.appendingPathComponent("TinyScribe", isDirectory: true)
        }
        self.transcriptsDirectory = root.appendingPathComponent("Transcripts", isDirectory: true)
        self.recordingsDirectory = root.appendingPathComponent("Recordings", isDirectory: true)

        try? FileManager.default.createDirectory(at: transcriptsDirectory, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: recordingsDirectory, withIntermediateDirectories: true)
        loadAll()
        folders = loadFolders()
    }

    public func audioURL(for record: TranscriptRecord) -> URL? {
        guard let name = record.audioFileName else { return nil }
        let url = recordingsDirectory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    public func newRecordingURL(extension ext: String = "m4a") -> (fileName: String, url: URL) {
        let name = "rec-\(UUID().uuidString).\(ext)"
        return (name, recordingsDirectory.appendingPathComponent(name))
    }

    /// Waits for pending background writes to finish. Call before reading transcript files directly.
    public func flushPendingWrites() {
        TranscriptDiskWriter.shared.flush()
    }

    public func loadAll() {
        TranscriptDiskWriter.shared.flush()
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: transcriptsDirectory,
            includingPropertiesForKeys: nil
        ) else {
            records = []
            searchIndex = [:]
            return
        }

        var loaded: [TranscriptRecord] = []
        for file in files where file.pathExtension == "json" {
            if let data = try? Data(contentsOf: file),
               let record = try? decoder.decode(TranscriptRecord.self, from: data) {
                loaded.append(record)
            }
        }
        records = sort(loaded)
        searchIndex = Dictionary(records.map { ($0.id, Self.searchHaystack(for: $0)) }, uniquingKeysWith: { first, _ in first })
    }

    public func save(_ record: TranscriptRecord) {
        var updated = record
        updated.updatedAt = Date()
        let fileURL = transcriptsDirectory.appendingPathComponent("\(updated.id.uuidString).json")
        TranscriptDiskWriter.shared.enqueueWrite(updated, to: fileURL)
        if let idx = records.firstIndex(where: { $0.id == updated.id }) {
            records[idx] = updated
        } else {
            records.append(updated)
        }
        records = sort(records)
        searchIndex[updated.id] = Self.searchHaystack(for: updated)
    }

    /// 仅当记录仍存在时保存，返回是否写入。
    /// 后台修正、摘要、说话人区分等异步任务完成后应使用此方法，避免把用户已删除的记录重新写回列表和磁盘。
    @discardableResult
    public func saveIfPresent(_ record: TranscriptRecord) -> Bool {
        guard records.contains(where: { $0.id == record.id }) else { return false }
        save(record)
        return true
    }

    public func delete(_ record: TranscriptRecord) {
        let fileURL = transcriptsDirectory.appendingPathComponent("\(record.id.uuidString).json")
        let audioURL = record.audioFileName.map { recordingsDirectory.appendingPathComponent($0) }
        TranscriptDiskWriter.shared.enqueueDelete(at: fileURL, audioURL: audioURL)
        records.removeAll { $0.id == record.id }
        searchIndex[record.id] = nil
    }

    public func togglePin(_ record: TranscriptRecord) {
        // 记录已删除时不写回。
        guard records.contains(where: { $0.id == record.id }) else { return }
        var copy = record
        copy.isPinned.toggle()
        save(copy)
    }

    public func filtered(query: String) -> [TranscriptRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return records }
        let lower = trimmed.lowercased()
        return records.filter { record in
            if let haystack = searchIndex[record.id] {
                return haystack.contains(lower)
            }
            return Self.searchHaystack(for: record).contains(lower)
        }
    }

    /// Mirrors the original per-field `lowercased().contains` checks: a match in any single field counts.
    /// Fields are joined with a separator that cannot appear in a single-line query typed by the user.
    static func searchHaystack(for record: TranscriptRecord) -> String {
        var parts = [record.title, record.fullText, record.notes]
        if let c = record.correctedText { parts.append(c) }
        if let s = record.summaryText { parts.append(s) }
        parts.append(contentsOf: record.tags)
        parts.append(contentsOf: record.speakers.map(\.label))
        parts.append(record.languageCode)
        return parts.joined(separator: "\u{0}").lowercased()
    }

    private func sort(_ list: [TranscriptRecord]) -> [TranscriptRecord] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.createdAt > rhs.createdAt
        }
    }
}
