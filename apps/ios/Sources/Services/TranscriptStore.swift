import Foundation
import Observation

@MainActor
@Observable
public final class TranscriptStore {
    public let transcriptsDirectory: URL
    public let recordingsDirectory: URL
    public private(set) var records: [TranscriptRecord] = []
    public private(set) var folders: [Folder] = []
    public var organizationError: String?

    func assignFolders(_ value: [Folder]) {
        folders = value
    }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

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

    public func loadAll() {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: transcriptsDirectory,
            includingPropertiesForKeys: nil
        ) else {
            records = []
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
    }

    public func save(_ record: TranscriptRecord) {
        var updated = record
        updated.updatedAt = Date()
        let fileURL = transcriptsDirectory.appendingPathComponent("\(updated.id.uuidString).json")
        if let data = try? encoder.encode(updated) {
            try? data.write(to: fileURL, options: .atomic)
        }
        if let idx = records.firstIndex(where: { $0.id == updated.id }) {
            records[idx] = updated
        } else {
            records.append(updated)
        }
        records = sort(records)
    }

    public func delete(_ record: TranscriptRecord) {
        let fileURL = transcriptsDirectory.appendingPathComponent("\(record.id.uuidString).json")
        try? FileManager.default.removeItem(at: fileURL)
        if let audioName = record.audioFileName {
            try? FileManager.default.removeItem(at: recordingsDirectory.appendingPathComponent(audioName))
        }
        records.removeAll { $0.id == record.id }
    }

    public func togglePin(_ record: TranscriptRecord) {
        var copy = record
        copy.isPinned.toggle()
        save(copy)
    }

    public func filtered(query: String) -> [TranscriptRecord] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return records }
        let lower = trimmed.lowercased()
        return records.filter {
            $0.title.lowercased().contains(lower) ||
            $0.fullText.lowercased().contains(lower) ||
            $0.notes.lowercased().contains(lower) ||
            $0.correctedText?.lowercased().contains(lower) == true ||
            $0.summaryText?.lowercased().contains(lower) == true ||
            $0.tags.contains { $0.lowercased().contains(lower) } ||
            $0.speakers.contains { $0.label.lowercased().contains(lower) } ||
            $0.languageCode.lowercased().contains(lower)
        }
    }

    private func sort(_ list: [TranscriptRecord]) -> [TranscriptRecord] {
        list.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned { return lhs.isPinned && !rhs.isPinned }
            return lhs.createdAt > rhs.createdAt
        }
    }
}
