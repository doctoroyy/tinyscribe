import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable {
    case txt = "TXT"
    case markdown = "Markdown"
    case srt = "SRT"
    case json = "JSON"

    public var id: String { rawValue }

    public var fileExtension: String {
        switch self {
        case .txt: return "txt"
        case .markdown: return "md"
        case .srt: return "srt"
        case .json: return "json"
        }
    }
}

public enum TranscriptExporter {
    public static func render(_ record: TranscriptRecord, format: ExportFormat) -> String {
        switch format {
        case .txt:
            return record.fullText
        case .markdown:
            return renderMarkdown(record)
        case .srt:
            return renderSRT(record)
        case .json:
            return renderJSON(record)
        }
    }

    public static func writeTemporaryFile(for record: TranscriptRecord, format: ExportFormat) throws -> URL {
        let safeTitle = record.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = safeTitle.isEmpty ? "transcript" : String(safeTitle.prefix(48))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName).\(format.fileExtension)")
        let content = render(record, format: format)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    public static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%02d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func formatSRTTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let totalMs = Int((clamped * 1000.0).rounded())
        let h = totalMs / 3_600_000
        let m = (totalMs % 3_600_000) / 60_000
        let s = (totalMs % 60_000) / 1000
        let ms = totalMs % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    private static func renderMarkdown(_ record: TranscriptRecord) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        var lines: [String] = [
            "# \(record.title)",
            "",
            "- **语言 / Language**: \(ModelCatalog.languageLabel(for: record.languageCode)) (\(record.languageCode))",
            "- **时长 / Duration**: \(formatClock(record.duration))",
            "- **时间 / Created**: \(df.string(from: record.createdAt))",
            ""
        ]
        if !record.segments.isEmpty {
            lines.append("## 转录内容")
            lines.append("")
            for seg in record.segments {
                lines.append("**[\(formatClock(seg.startTime)) - \(formatClock(seg.endTime))]** \(seg.text)")
                lines.append("")
            }
        } else {
            lines.append(record.fullText)
        }
        return lines.joined(separator: "\n")
    }

    private static func renderSRT(_ record: TranscriptRecord) -> String {
        let segments = record.segments.isEmpty
            ? [TranscriptSegment(startTime: 0, endTime: max(1, record.duration), text: record.fullText, words: record.words)]
            : record.segments
        var blocks: [String] = []
        for (idx, seg) in segments.enumerated() {
            let start = formatSRTTimestamp(seg.startTime)
            let end = formatSRTTimestamp(max(seg.startTime + 0.2, seg.endTime))
            blocks.append("\(idx + 1)\n\(start) --> \(end)\n\(seg.text)")
        }
        return blocks.joined(separator: "\n\n") + (blocks.isEmpty ? "" : "\n")
    }

    private static func renderJSON(_ record: TranscriptRecord) -> String {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        guard let data = try? enc.encode(record), let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }
}
