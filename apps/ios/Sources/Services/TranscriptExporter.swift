import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable {
    case txt = "TXT"
    case markdown = "Markdown"
    case srt = "SRT"
    case json = "JSON"

    public var id: String { rawValue }

    public var requiresPro: Bool {
        self == .srt || self == .json
    }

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
    public static func render(_ record: TranscriptRecord, format: ExportFormat, preferCorrected: Bool = true) -> String {
        switch format {
        case .txt:
            return renderTXT(record, preferCorrected: preferCorrected)
        case .markdown:
            return renderMarkdown(record, preferCorrected: preferCorrected)
        case .srt:
            return renderSRT(record)
        case .json:
            return renderJSON(record)
        }
    }

    public static func writeTemporaryFile(for record: TranscriptRecord, format: ExportFormat, preferCorrected: Bool = true) throws -> URL {
        let safeTitle = record.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let baseName = safeTitle.isEmpty ? "TinyScribe" : String(safeTitle.prefix(48))
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(baseName).\(format.fileExtension)")
        let content = render(record, format: format, preferCorrected: preferCorrected)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    public static func formatClock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    public static func formatSRTTimestamp(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let msTotal = Int((clamped * 1000).rounded())
        let h = msTotal / 3_600_000
        let m = (msTotal % 3_600_000) / 60_000
        let s = (msTotal % 60_000) / 1000
        let ms = msTotal % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, ms)
    }

    private static func renderTXT(_ record: TranscriptRecord, preferCorrected: Bool) -> String {
        if preferCorrected, let corrected = record.correctedText, !corrected.isEmpty {
            return corrected
        }
        return record.fullText
    }

    private static func renderMarkdown(_ record: TranscriptRecord, preferCorrected: Bool) -> String {
        let df = ISO8601DateFormatter()
        df.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        var lines: [String] = [
            "# \(record.title)",
            "",
            "- **语言 / Language**: \(ModelCatalog.languageLabel(for: record.languageCode)) (\(record.languageCode))",
            "- **时长 / Duration**: \(formatClock(record.duration))",
            "- **时间 / Created**: \(df.string(from: record.createdAt))",
        ]
        if let modelName = record.correctionModelName, let mode = record.correctionMode {
            lines.append("- **AI 修正 / Local LLM**: \(modelName) · \(mode.titleZH)")
        }
        lines.append("")

        if let summary = record.summaryText, !summary.isEmpty {
            lines.append("## AI 摘要与待办")
            lines.append("")
            lines.append(summary)
            lines.append("")
        }

        if preferCorrected, let corrected = record.correctedText, !corrected.isEmpty {
            lines.append("## AI 修正正文")
            lines.append("")
            lines.append(corrected)
            lines.append("")
            lines.append("## 原始转写")
            lines.append("")
        } else {
            lines.append("## 转录内容")
            lines.append("")
        }

        if !record.segments.isEmpty {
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
