import Foundation
import Observation

public struct VocabularyEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var term: String
    public var misrecognized: String
    public var isEnabled: Bool

    public init(
        id: UUID = UUID(),
        term: String,
        misrecognized: String = "",
        isEnabled: Bool = true
    ) {
        self.id = id
        self.term = term.trimmingCharacters(in: .whitespacesAndNewlines)
        self.misrecognized = misrecognized.trimmingCharacters(in: .whitespacesAndNewlines)
        self.isEnabled = isEnabled
    }

    public var hasReplacementRule: Bool {
        !misrecognized.isEmpty && !term.isEmpty && misrecognized != term
    }
}

@MainActor
@Observable
public final class CustomVocabularyStore {
    public private(set) var entries: [VocabularyEntry] = []

    private let defaults: UserDefaults
    private let storageKey: String

    public init(
        defaults: UserDefaults = .standard,
        storageKey: String = "tinyscribe.customVocabulary.v1"
    ) {
        self.defaults = defaults
        self.storageKey = storageKey
        load()
    }

    public var activeEntries: [VocabularyEntry] {
        entries.filter { $0.isEnabled && !$0.term.isEmpty }
    }

    public var activeTerms: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for entry in activeEntries {
            let key = entry.term.lowercased()
            if !seen.contains(key) {
                seen.insert(key)
                result.append(entry.term)
            }
        }
        return result
    }

    public var activeReplacementPairs: [(from: String, to: String)] {
        activeEntries
            .filter { $0.hasReplacementRule }
            .sorted { $0.misrecognized.count > $1.misrecognized.count }
            .map { ($0.misrecognized, $0.term) }
    }

    /// Compact string suitable for TinyASR context biasing.
    public var asrBiasString: String {
        activeTerms.prefix(40).joined(separator: "、")
    }

    /// System prompt instruction snippet for on-device LLM correction.
    public var llmPromptSection: String {
        let terms = activeTerms
        let pairs = activeReplacementPairs
        guard !terms.isEmpty || !pairs.isEmpty else { return "" }

        var lines: [String] = ["【用户自定义词库（请优先遵循）】"]
        if !terms.isEmpty {
            lines.append("优先保留和正确拼写以下专有名词/热词：\(terms.joined(separator: "、"))")
        }
        if !pairs.isEmpty {
            let rules = pairs.map { "\($0.from) -> \($0.to)" }.joined(separator: "；")
            lines.append("如遇以下常见误识别，请务必替换为右侧正确写法：\(rules)")
        }
        return lines.joined(separator: "\n")
    }

    /// Deterministic post-processing replacement applied after LLM correction (or directly).
    public func applyDeterministicReplacements(to text: String) -> String {
        let pairs = activeReplacementPairs
        guard !pairs.isEmpty, !text.isEmpty else { return text }

        var output = text
        for pair in pairs {
            let isASCII = pair.from.unicodeScalars.allSatisfy { $0.isASCII }
            let options: String.CompareOptions = isASCII ? [.caseInsensitive] : []
            output = output.replacingOccurrences(of: pair.from, with: pair.to, options: options)
        }
        return output
    }

    public func add(term: String, misrecognized: String = "") {
        let entry = VocabularyEntry(term: term, misrecognized: misrecognized, isEnabled: true)
        guard !entry.term.isEmpty else { return }
        entries.insert(entry, at: 0)
        persist()
    }

    public func update(_ entry: VocabularyEntry) {
        let cleaned = VocabularyEntry(
            id: entry.id,
            term: entry.term,
            misrecognized: entry.misrecognized,
            isEnabled: entry.isEnabled
        )
        guard !cleaned.term.isEmpty,
              let idx = entries.firstIndex(where: { $0.id == cleaned.id }) else { return }
        entries[idx] = cleaned
        persist()
    }

    public func toggle(id: UUID) {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[idx].isEnabled.toggle()
        persist()
    }

    public func delete(id: UUID) {
        entries.removeAll { $0.id == id }
        persist()
    }

    private func load() {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode([VocabularyEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        defaults.set(data, forKey: storageKey)
    }
}
