import Foundation

public struct TimedWord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var text: String
    public var start: Double
    public var end: Double
    public var join: Bool

    public init(id: UUID = UUID(), text: String, start: Double, end: Double, join: Bool = false) {
        self.id = id
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    enum CodingKeys: String, CodingKey {
        case id, text, start, end, join
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.text = try c.decode(String.self, forKey: .text)
        self.start = try c.decode(Double.self, forKey: .start)
        self.end = try c.decode(Double.self, forKey: .end)
        self.join = try c.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }
}

public struct TranscriptSegment: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var startTime: Double
    public var endTime: Double
    public var text: String
    public var words: [TimedWord]
    public var speakerID: String?
    public var speakerLabel: String?

    public init(id: UUID = UUID(), startTime: Double, endTime: Double, text: String, words: [TimedWord], speakerID: String? = nil, speakerLabel: String? = nil) {
        self.speakerID = speakerID
        self.speakerLabel = speakerLabel
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
        self.text = text
        self.words = words
    }
}

public enum TranscriptSourceType: String, Codable, Sendable {
    case microphone
    case importedFile
}

public struct TranscriptRecord: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var createdAt: Date
    public var updatedAt: Date
    public var duration: Double
    public var languageCode: String
    public var sourceType: TranscriptSourceType
    public var audioFileName: String?
    public var words: [TimedWord]
    public var segments: [TranscriptSegment]
    public var fullText: String
    public var notes: String
    public var isPinned: Bool

    // On-device LLM post-processing / correction metadata (optional for v1.0.0 backward compatibility)
    public var correctedText: String?
    public var correctionMode: CorrectionMode?
    public var customPromptName: String?
    public var correctionModelID: String?
    public var correctionModelName: String?
    public var correctedAt: Date?
    public var correctionLatencySeconds: Double?

    // On-device LLM summary & action items metadata (optional for v1.0.0/v1.1.x backward compatibility)
    public var summaryText: String?
    public var summaryModelID: String?
    public var summaryModelName: String?
    public var summarizedAt: Date?
    public var summaryLatencySeconds: Double?

    // Library organization and correction safeguards (v1.3.0, backward compatible)
    public var folderID: UUID?
    public var tags: [String] = []
    public var correctionGuardNotices: [String]?
    public var completedActionItems: Set<String> = []

    // ASR engine identifier (v2.1.0, optional for backward compatibility; e.g. "apple_speech_analyzer" or "tinyasr")
    public var asrEngine: String?

    public var hasCorrection: Bool {
        guard let c = correctedText?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !c.isEmpty
    }

    public var hasSummary: Bool {
        guard let s = summaryText?.trimmingCharacters(in: .whitespacesAndNewlines) else { return false }
        return !s.isEmpty
    }

    public var correctionStyleLabel: String? {
        if let custom = customPromptName, !custom.isEmpty {
            return custom
        }
        return correctionMode?.titleZH
    }

    public init(
        id: UUID = UUID(),
        title: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        duration: Double,
        languageCode: String,
        sourceType: TranscriptSourceType,
        audioFileName: String? = nil,
        words: [TimedWord],
        segments: [TranscriptSegment]? = nil,
        fullText: String? = nil,
        notes: String = "",
        isPinned: Bool = false,
        correctedText: String? = nil,
        correctionMode: CorrectionMode? = nil,
        customPromptName: String? = nil,
        correctionModelID: String? = nil,
        correctionModelName: String? = nil,
        correctedAt: Date? = nil,
        correctionLatencySeconds: Double? = nil,
        summaryText: String? = nil,
        summaryModelID: String? = nil,
        summaryModelName: String? = nil,
        summarizedAt: Date? = nil,
        summaryLatencySeconds: Double? = nil,
        completedActionItems: Set<String> = [],
        asrEngine: String? = nil
    ) {
        self.id = id
        self.title = title
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.duration = duration
        self.languageCode = languageCode
        self.sourceType = sourceType
        self.audioFileName = audioFileName
        self.words = words
        self.segments = segments ?? WordAssembler.buildSegments(from: words)
        self.fullText = fullText ?? WordAssembler.assembleText(from: words)
        self.notes = notes
        self.isPinned = isPinned
        self.correctedText = correctedText
        self.correctionMode = correctionMode
        self.customPromptName = customPromptName
        self.correctionModelID = correctionModelID
        self.correctionModelName = correctionModelName
        self.correctedAt = correctedAt
        self.correctionLatencySeconds = correctionLatencySeconds
        self.summaryText = summaryText
        self.summaryModelID = summaryModelID
        self.summaryModelName = summaryModelName
        self.summarizedAt = summarizedAt
        self.summaryLatencySeconds = summaryLatencySeconds
        self.completedActionItems = completedActionItems
        self.asrEngine = asrEngine
    }

    enum CodingKeys: String, CodingKey {
        case id, title, createdAt, updatedAt, duration, languageCode, sourceType
        case audioFileName, words, segments, fullText, notes, isPinned
        case correctedText, correctionMode, customPromptName, correctionModelID, correctionModelName
        case correctedAt, correctionLatencySeconds
        case summaryText, summaryModelID, summaryModelName, summarizedAt, summaryLatencySeconds
        case folderID, tags, correctionGuardNotices, completedActionItems
        case asrEngine
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.title = try c.decode(String.self, forKey: .title)
        self.createdAt = try c.decode(Date.self, forKey: .createdAt)
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? self.createdAt
        self.duration = try c.decode(Double.self, forKey: .duration)
        self.languageCode = try c.decode(String.self, forKey: .languageCode)
        self.sourceType = try c.decode(TranscriptSourceType.self, forKey: .sourceType)
        self.audioFileName = try c.decodeIfPresent(String.self, forKey: .audioFileName)
        self.words = try c.decodeIfPresent([TimedWord].self, forKey: .words) ?? []
        self.segments = try c.decodeIfPresent([TranscriptSegment].self, forKey: .segments) ?? []
        self.fullText = try c.decode(String.self, forKey: .fullText)
        self.notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        self.isPinned = try c.decodeIfPresent(Bool.self, forKey: .isPinned) ?? false
        self.correctedText = try c.decodeIfPresent(String.self, forKey: .correctedText)
        self.correctionMode = try c.decodeIfPresent(CorrectionMode.self, forKey: .correctionMode)
        self.customPromptName = try c.decodeIfPresent(String.self, forKey: .customPromptName)
        self.correctionModelID = try c.decodeIfPresent(String.self, forKey: .correctionModelID)
        self.correctionModelName = try c.decodeIfPresent(String.self, forKey: .correctionModelName)
        self.correctedAt = try c.decodeIfPresent(Date.self, forKey: .correctedAt)
        self.correctionLatencySeconds = try c.decodeIfPresent(Double.self, forKey: .correctionLatencySeconds)
        self.summaryText = try c.decodeIfPresent(String.self, forKey: .summaryText)
        self.summaryModelID = try c.decodeIfPresent(String.self, forKey: .summaryModelID)
        self.summaryModelName = try c.decodeIfPresent(String.self, forKey: .summaryModelName)
        self.summarizedAt = try c.decodeIfPresent(Date.self, forKey: .summarizedAt)
        self.summaryLatencySeconds = try c.decodeIfPresent(Double.self, forKey: .summaryLatencySeconds)
        self.folderID = try c.decodeIfPresent(UUID.self, forKey: .folderID)
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.correctionGuardNotices = try c.decodeIfPresent([String].self, forKey: .correctionGuardNotices)
        self.completedActionItems = try c.decodeIfPresent(Set<String>.self, forKey: .completedActionItems) ?? []
        self.asrEngine = try c.decodeIfPresent(String.self, forKey: .asrEngine)
    }

    public mutating func applyRefinedASR(
        words: [TimedWord],
        segments: [TranscriptSegment]? = nil,
        fullText: String? = nil,
        asrEngine: String
    ) {
        self.words = words
        let resolvedSegments = (segments?.isEmpty == false) ? segments! : WordAssembler.buildSegments(from: words)
        self.segments = resolvedSegments
        let resolvedText = (fullText?.isEmpty == false) ? fullText! : WordAssembler.assembleText(from: words)
        self.fullText = resolvedText
        self.asrEngine = asrEngine
        self.updatedAt = Date()
    }

    public mutating func applyCorrection(_ result: CorrectionResult) {
        self.correctedText = result.correctedText
        self.correctionMode = result.mode
        self.customPromptName = result.customPromptName
        self.correctionModelID = result.modelID
        self.correctionModelName = result.modelDisplayName
        self.correctedAt = result.completedAt
        self.correctionLatencySeconds = result.elapsedSeconds
        self.correctionGuardNotices = result.guardNotices.isEmpty ? nil : result.guardNotices
        self.updatedAt = Date()
    }

    public mutating func applySummary(_ result: SummaryResult) {
        self.summaryText = result.summaryText
        self.summaryModelID = result.modelID
        self.summaryModelName = result.modelDisplayName
        self.summarizedAt = result.completedAt
        self.summaryLatencySeconds = result.elapsedSeconds
        self.updatedAt = Date()
    }
}

public enum WordAssembler {
    private static let sentenceEndChars: Set<Character> = ["。", "！", "？", ".", "!", "?"]

    /// Joins TinyASR words into clean readable text, respecting `join` and `\n`/`\n\n` paragraph tokens.
    public static func assembleText(from words: [TimedWord]) -> String {
        var result = ""
        for word in words {
            let t = word.text
            if t.isEmpty { continue }
            if t == "\n" || t == "\n\n" {
                if !result.isEmpty && !result.hasSuffix("\n") {
                    result.append(t)
                } else if t == "\n\n" && result.hasSuffix("\n") && !result.hasSuffix("\n\n") {
                    result.append("\n")
                }
                continue
            }
            if result.isEmpty || result.hasSuffix("\n") || word.join {
                result.append(t)
            } else if shouldOmitLeadingSpace(before: t, after: result) {
                result.append(t)
            } else {
                result.append(" ")
                result.append(t)
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Groups word-level timestamps into sentence/paragraph segments for synchronized playback & SRT export.
    public static func buildSegments(from words: [TimedWord], maxPauseSeconds: Double = 1.6, maxSegmentDuration: Double = 18.0) -> [TranscriptSegment] {
        var segments: [TranscriptSegment] = []
        var bucket: [TimedWord] = []

        func flush() {
            let nonBreak = bucket.filter { $0.text != "\n" && $0.text != "\n\n" }
            guard let first = nonBreak.first, let last = nonBreak.last else {
                bucket.removeAll()
                return
            }
            let text = assembleText(from: nonBreak)
            if !text.isEmpty {
                segments.append(TranscriptSegment(
                    startTime: max(0, first.start),
                    endTime: max(first.start, last.end),
                    text: text,
                    words: nonBreak
                ))
            }
            bucket.removeAll()
        }

        for word in words {
            if word.text == "\n" || word.text == "\n\n" {
                flush()
                continue
            }
            if let prev = bucket.last {
                let pause = word.start - prev.end
                let span = word.end - (bucket.first?.start ?? word.start)
                if pause >= maxPauseSeconds || span >= maxSegmentDuration {
                    flush()
                }
            }
            bucket.append(word)
            if let lastChar = word.text.last, sentenceEndChars.contains(lastChar) {
                flush()
            }
        }
        flush()
        return segments
    }

    private static func shouldOmitLeadingSpace(before next: String, after existing: String) -> Bool {
        guard let nextFirst = next.first, let prevLast = existing.last else { return false }
        let noSpaceBefore: Set<Character> = [",", ".", "!", "?", ";", ":", "，", "。", "！", "？", "；", "：", "、", "）", ")", "]", "】", "》", "”", "’"]
        if noSpaceBefore.contains(nextFirst) { return true }
        if isCJK(nextFirst) && isCJK(prevLast) { return true }
        return false
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x4E00...0x9FFF, 0x3400...0x4DBF, 0x3040...0x30FF, 0xAC00...0xD7AF, 0x3000...0x303F, 0xFF00...0xFFEF:
            return true
        default:
            return false
        }
    }
}
