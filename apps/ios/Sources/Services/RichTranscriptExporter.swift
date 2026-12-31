import CoreText
import Foundation
import UIKit
import zlib

enum ExportText {
    static func xml(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            let v = scalar.value
            let valid = v == 0x9 || v == 0xA || v == 0xD || (v >= 0x20 && v <= 0xD7FF) || (v >= 0xE000 && v <= 0xFFFD) || (v >= 0x10000 && v <= 0x10FFFF)
            guard valid else { continue }
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}

struct TranscriptDocumentBlock {
    enum Style: String {
        case title = "Title"
        case heading = "Heading1"
        case meta = "Metadata"
        case body = "Normal"
    }
    let style: Style
    let text: String
}

enum TranscriptDocument {
    static func blocks(_ record: TranscriptRecord, preferCorrected: Bool) -> [TranscriptDocumentBlock] {
        var blocks: [TranscriptDocumentBlock] = [
            .init(style: .title, text: record.title)
        ]
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        blocks.append(.init(style: .meta, text: "日期：\(formatter.string(from: record.createdAt))    时长：\(TranscriptExporter.formatClock(record.duration))    语言：\(record.languageCode)"))
        if !record.tags.isEmpty {
            blocks.append(.init(style: .meta, text: "标签：" + record.tags.joined(separator: "、")))
        }
        if let summary = record.summaryText, !summary.isEmpty {
            blocks.append(.init(style: .heading, text: "AI 摘要与待办"))
            for line in summary.components(separatedBy: .newlines) where !line.trimmingCharacters(in: .whitespaces).isEmpty {
                var clean = line
                while clean.hasPrefix("#") { clean.removeFirst() }
                blocks.append(.init(style: .body, text: clean.trimmingCharacters(in: .whitespaces)))
            }
        }

        if preferCorrected, let corrected = record.correctedText, !corrected.isEmpty {
            blocks.append(.init(style: .heading, text: "AI 修正正文"))
            for line in corrected.components(separatedBy: "\n") {
                blocks.append(.init(style: .body, text: line))
            }
            blocks.append(.init(style: .heading, text: "原始转写"))
        } else {
            blocks.append(.init(style: .heading, text: "转录内容"))
        }

        if record.segments.isEmpty {
            for line in record.fullText.components(separatedBy: "\n") {
                blocks.append(.init(style: .body, text: line))
            }
        } else {
            for segment in record.segments {
                let time = "[\(TranscriptExporter.formatClock(segment.startTime)) - \(TranscriptExporter.formatClock(segment.endTime))]"
                let speaker = (segment.speakerLabel?.isEmpty == false) ? " \(segment.speakerLabel!)" : ""
                blocks.append(.init(style: .meta, text: time + speaker))
                blocks.append(.init(style: .body, text: segment.text))
            }
        }
        if !record.notes.isEmpty {
            blocks.append(.init(style: .heading, text: "备注"))
            blocks.append(.init(style: .body, text: record.notes))
        }
        return blocks
    }
}

/// Minimal ZIP writer using stored entries (compression method 0), valid for Office Open XML.
struct StoredZIPWriter {
    private struct Entry {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }
    private var data = Data()
    private var entries: [Entry] = []

    private mutating func u16(_ value: UInt16) {
        data.append(UInt8(value & 0xff))
        data.append(UInt8((value >> 8) & 0xff))
    }
    private mutating func u32(_ value: UInt32) {
        for shift in stride(from: 0, through: 24, by: 8) {
            data.append(UInt8((value >> UInt32(shift)) & 0xff))
        }
    }

    mutating func add(_ path: String, _ content: String) {
        let name = Data(path.utf8)
        let bytes = Data(content.utf8)
        let crc: UInt32 = bytes.withUnsafeBytes { buffer in
            UInt32(crc32(0, buffer.bindMemory(to: Bytef.self).baseAddress, uInt(buffer.count)))
        }
        let entry = Entry(name: name, crc: crc, size: UInt32(bytes.count), offset: UInt32(data.count))
        u32(0x04034b50)
        u16(20)
        u16(0x0800) // UTF-8 filenames
        u16(0)
        u16(0)
        u16(0x0021) // 1980-01-01
        u32(entry.crc)
        u32(entry.size)
        u32(entry.size)
        u16(UInt16(name.count))
        u16(0)
        data.append(name)
        data.append(bytes)
        entries.append(entry)
    }

    mutating func finish() -> Data {
        let start = UInt32(data.count)
        for entry in entries {
            u32(0x02014b50)
            u16(20)
            u16(20)
            u16(0x0800)
            u16(0)
            u16(0)
            u16(0x0021)
            u32(entry.crc)
            u32(entry.size)
            u32(entry.size)
            u16(UInt16(entry.name.count))
            u16(0)
            u16(0)
            u16(0)
            u16(0)
            u32(0)
            u32(entry.offset)
            data.append(entry.name)
        }
        let size = UInt32(data.count) - start
        u32(0x06054b50)
        u16(0)
        u16(0)
        u16(UInt16(entries.count))
        u16(UInt16(entries.count))
        u32(size)
        u32(start)
        u16(0)
        return data
    }
}

enum RichTranscriptExporter {
    static func docx(_ record: TranscriptRecord, preferCorrected: Bool) -> Data {
        var paragraphs = ""
        for block in TranscriptDocument.blocks(record, preferCorrected: preferCorrected) {
            let lines = block.text.components(separatedBy: "\n")
            var runs = ""
            for (index, line) in lines.enumerated() {
                if index > 0 { runs += "<w:r><w:br/></w:r>" }
                runs += "<w:r><w:t xml:space=\"preserve\">\(ExportText.xml(line))</w:t></w:r>"
            }
            paragraphs += "<w:p><w:pPr><w:pStyle w:val=\"\(block.style.rawValue)\"/></w:pPr>\(runs)</w:p>"
        }
        let header = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>"
        let contentTypes = header + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/></Types>
        """
        let rels = header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>
        """
        let documentRels = header + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>
        """
        let document = header + "<w:document xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\"><w:body>" + paragraphs + "<w:sectPr><w:pgSz w:w=\"11906\" w:h=\"16838\"/><w:pgMar w:top=\"1134\" w:right=\"1134\" w:bottom=\"1134\" w:left=\"1134\" w:header=\"708\" w:footer=\"708\" w:gutter=\"0\"/></w:sectPr></w:body></w:document>"

        func style(_ id: String, _ name: String, size: Int, bold: Bool, color: String, after: Int) -> String {
            "<w:style w:type=\"paragraph\" w:styleId=\"\(id)\"><w:name w:val=\"\(name)\"/><w:pPr><w:spacing w:after=\"\(after)\" w:line=\"300\" w:lineRule=\"auto\"/></w:pPr><w:rPr><w:rFonts w:ascii=\"Calibri\" w:hAnsi=\"Calibri\" w:eastAsia=\"Microsoft YaHei\"/>\(bold ? "<w:b/>" : "")<w:color w:val=\"\(color)\"/><w:sz w:val=\"\(size)\"/><w:szCs w:val=\"\(size)\"/></w:rPr></w:style>"
        }
        let styles = header + "<w:styles xmlns:w=\"http://schemas.openxmlformats.org/wordprocessingml/2006/main\">"
            + style("Normal", "Normal", size: 24, bold: false, color: "222222", after: 160)
            + style("Title", "Title", size: 40, bold: true, color: "111111", after: 200)
            + style("Heading1", "heading 1", size: 30, bold: true, color: "3730A3", after: 120)
            + style("Metadata", "Metadata", size: 19, bold: false, color: "666666", after: 60)
            + "</w:styles>"

        var zip = StoredZIPWriter()
        zip.add("[Content_Types].xml", contentTypes)
        zip.add("_rels/.rels", rels)
        zip.add("word/document.xml", document)
        zip.add("word/_rels/document.xml.rels", documentRels)
        zip.add("word/styles.xml", styles)
        return zip.finish()
    }

    static func pdf(_ record: TranscriptRecord, preferCorrected: Bool) -> Data {
        let attributed = NSMutableAttributedString()
        for block in TranscriptDocument.blocks(record, preferCorrected: preferCorrected) {
            let size: CGFloat
            let bold: Bool
            let color: UIColor
            let spacing: CGFloat
            switch block.style {
            case .title: size = 22; bold = true; color = .black; spacing = 10
            case .heading: size = 16; bold = true; color = UIColor(red: 0.22, green: 0.19, blue: 0.64, alpha: 1); spacing = 8
            case .meta: size = 9.5; bold = false; color = .darkGray; spacing = 3
            case .body: size = 12; bold = false; color = .black; spacing = 8
            }
            let font: UIFont
            if let chinese = UIFont(name: bold ? "PingFangSC-Semibold" : "PingFangSC-Regular", size: size) {
                font = chinese
            } else {
                font = bold ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
            }
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacing = spacing
            paragraph.lineSpacing = 3
            paragraph.lineBreakMode = .byWordWrapping
            attributed.append(NSAttributedString(string: block.text + "\n", attributes: [
                .font: font,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]))
        }

        let page = CGRect(x: 0, y: 0, width: 595.2, height: 841.8)
        let margin: CGFloat = 48
        let content = CGRect(x: margin, y: 56, width: page.width - margin * 2, height: page.height - margin * 2 - 12)
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: record.title,
            kCGPDFContextCreator as String: "声记 TinyScribe"
        ]
        let renderer = UIGraphicsPDFRenderer(bounds: page, format: format)
        let framesetter = CTFramesetterCreateWithAttributedString(attributed)
        return renderer.pdfData { context in
            var offset = 0
            var pageNumber = 0
            repeat {
                context.beginPage()
                pageNumber += 1
                let cg = context.cgContext
                cg.saveGState()
                cg.textMatrix = .identity
                cg.translateBy(x: 0, y: page.height)
                cg.scaleBy(x: 1, y: -1)
                let path = CGPath(rect: content, transform: nil)
                let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: offset, length: 0), path, nil)
                CTFrameDraw(frame, cg)
                cg.restoreGState()

                let footer = NSAttributedString(string: "\(pageNumber)", attributes: [
                    .font: UIFont.systemFont(ofSize: 9),
                    .foregroundColor: UIColor.darkGray
                ])
                let footerSize = footer.size()
                footer.draw(at: CGPoint(x: (page.width - footerSize.width) / 2, y: page.height - 32))

                let visible = CTFrameGetVisibleStringRange(frame)
                if visible.length <= 0 {
                    // Avoid an infinite loop if a single character cannot be laid out.
                    offset += 1
                } else {
                    offset = visible.location + visible.length
                }
            } while offset < attributed.length
        }
    }
}
