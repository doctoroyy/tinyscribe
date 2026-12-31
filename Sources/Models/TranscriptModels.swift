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

    public init(id: UUID = UUID(), startTime: Double, endTime: Double, text: String, words: [TimedWord]) {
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
        isPinned: Bool = false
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
