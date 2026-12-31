import Foundation

public struct Folder: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
    }
}

public enum TranscriptFolderFilter: Hashable, Sendable {
    case all
    case unfiled
    case folder(UUID)
}

public enum TranscriptOrganization {
    public static func normalizeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in tags {
            let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty else { continue }
            let limited = String(clean.prefix(40))
            let key = limited.lowercased()
            if seen.insert(key).inserted { result.append(limited) }
        }
        return result
    }

    public static func parseTags(_ text: String) -> [String] {
        normalizeTags(text.components(separatedBy: CharacterSet(charactersIn: ",，、;；\n")))
    }
}

extension TranscriptStore {
    var organizationFileURL: URL {
        transcriptsDirectory.deletingLastPathComponent().appendingPathComponent("folders.json")
    }

    public var allTags: [String] {
        TranscriptOrganization.normalizeTags(records.flatMap(\.tags))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public func folder(id: UUID?) -> Folder? {
        guard let id else { return nil }
        return folders.first { $0.id == id }
    }

    func loadFolders() -> [Folder] {
        guard let data = try? Data(contentsOf: organizationFileURL),
              let decoded = try? JSONDecoder().decode([Folder].self, from: data) else { return [] }
        return decoded
    }

    @discardableResult
    func persistFolders(_ value: [Folder]) -> Bool {
        do {
            let data = try JSONEncoder().encode(value)
            try data.write(to: organizationFileURL, options: .atomic)
            return true
        } catch {
            organizationError = "保存文件夹失败：\(error.localizedDescription)"
            return false
        }
    }

    @discardableResult
    public func createFolder(name: String) -> Folder? {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard validateFolderName(clean, excluding: nil) else { return nil }
        let folder = Folder(name: clean)
        let next = folders + [folder]
        guard persistFolders(next) else { return nil }
        assignFolders(next)
        return folder
    }

    @discardableResult
    public func renameFolder(id: UUID, name: String) -> Bool {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let index = folders.firstIndex(where: { $0.id == id }),
              validateFolderName(clean, excluding: id) else { return false }
        var next = folders
        next[index].name = clean
        guard persistFolders(next) else { return false }
        assignFolders(next)
        return true
    }

    /// Deleting a folder keeps its transcripts and moves them to "未归档".
    @discardableResult
    public func deleteFolder(id: UUID) -> Bool {
        let next = folders.filter { $0.id != id }
        guard persistFolders(next) else { return false }
        assignFolders(next)
        for var record in records where record.folderID == id {
            record.folderID = nil
            save(record)
        }
        return true
    }

    private func validateFolderName(_ name: String, excluding id: UUID?) -> Bool {
        organizationError = nil
        if name.isEmpty {
            organizationError = "文件夹名称不能为空。"
            return false
        }
        if folders.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            organizationError = "已存在同名文件夹。"
            return false
        }
        return true
    }

    public func moveRecords(ids: Set<UUID>, to folderID: UUID?) {
        if let folderID, folder(id: folderID) == nil { return }
        for var record in records where ids.contains(record.id) {
            record.folderID = folderID
            save(record)
        }
    }

    public func setTags(recordID: UUID, tags: [String]) {
        guard var record = records.first(where: { $0.id == recordID }) else { return }
        record.tags = TranscriptOrganization.normalizeTags(tags)
        save(record)
    }

    public func filtered(query: String, folder filter: TranscriptFolderFilter, tag: String?) -> [TranscriptRecord] {
        filtered(query: query).filter { record in
            let matchesFolder: Bool
            switch filter {
            case .all:
                matchesFolder = true
            case .unfiled:
                matchesFolder = record.folderID == nil || folder(id: record.folderID) == nil
            case .folder(let id):
                matchesFolder = record.folderID == id
            }
            let matchesTag = tag.map { wanted in
                record.tags.contains { $0.localizedCaseInsensitiveCompare(wanted) == .orderedSame }
            } ?? true
            return matchesFolder && matchesTag
        }
    }
}
