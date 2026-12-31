import Foundation

public enum ExportFormat: String, CaseIterable, Identifiable {
    case txt = "TXT"
    case markdown = "Markdown"
    case srt = "SRT"
    case json = "JSON"
    case pdf = "PDF"
    case docx = "DOCX"

    public var id: String { rawValue }

    public var requiresPro: Bool {
        self == .srt || self == .json || self == .pdf || self == .docx
    }

    public var fileExtension: String {
        switch self {
        case .txt: return "txt"
        case .markdown: return "md"
        case .srt: return "srt"
        case .json: return "json"
        case .pdf: return "pdf"
        case .docx: return "docx"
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
        case .pdf, .docx:
            return TranscriptDocument.blocks(record, preferCorrected: preferCorrected).map(\.text).joined(separator: "\n")
        }
    }

    public static func renderData(_ record: TranscriptRecord, format: ExportFormat, preferCorrected: Bool = true) -> Data {
        switch format {
        case .pdf: return RichTranscriptExporter.pdf(record, preferCorrected: preferCorrected)
        case .docx: return RichTranscriptExporter.docx(record, preferCorrected: preferCorrected)
        default: return Data(render(record, format: format, preferCorrected: preferCorrected).utf8)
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
        let content = renderData(record, format: format, preferCorrected: preferCorrected)
        try content.write(to: url, options: .atomic)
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
            if !record.speakers.isEmpty {
                return corrected + "\n\n" + "说话人分段\n" + record.speakerTranscript
            }
            return corrected
        }
        if !record.speakers.isEmpty { return record.speakerTranscript }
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
        if !record.tags.isEmpty {
            lines.append("- **标签 / Tags**: " + record.tags.joined(separator: "、"))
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
                let speaker = seg.speakerLabel.map { $0.isEmpty ? "" : " **\($0)**：" } ?? ""
                lines.append("**[\(formatClock(seg.startTime)) - \(formatClock(seg.endTime))]**\(speaker.isEmpty ? " " : speaker)\(seg.text)")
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
            let speaker = seg.speakerLabel.map { $0.isEmpty ? "" : "\($0)：" } ?? ""
            blocks.append("\(idx + 1)\n\(start) --> \(end)\n\(speaker)\(seg.text)")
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
