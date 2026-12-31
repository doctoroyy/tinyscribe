import Foundation

public struct CERResult: Codable, Equatable, Sendable {
    public let substitutions: Int
    public let deletions: Int
    public let insertions: Int
    public let referenceCount: Int

    public var errors: Int { substitutions + deletions + insertions }
    public var rate: Double {
        if referenceCount == 0 { return errors == 0 ? 0 : 1 }
        return Double(errors) / Double(referenceCount)
    }
    public var percentage: Double { rate * 100 }
}

public enum CERCalculator {
    /// Normalizes width and case and ignores punctuation and whitespace.
    public static func normalize(_ text: String, ignorePunctuation: Bool = true) -> [Character] {
        let normalized = text.precomposedStringWithCompatibilityMapping.lowercased()
        guard ignorePunctuation else { return Array(normalized) }
        let ignored = CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines).union(.symbols)
        return normalized.filter { ch in
            let scalars = ch.unicodeScalars
            return !scalars.allSatisfy { ignored.contains($0) }
        }
    }

    public static func calculate(reference: String, hypothesis: String, ignorePunctuation: Bool = true) -> CERResult {
        let r = normalize(reference, ignorePunctuation: ignorePunctuation)
        let h = normalize(hypothesis, ignorePunctuation: ignorePunctuation)
        let n = r.count
        let m = h.count
        if n == 0 { return CERResult(substitutions: 0, deletions: 0, insertions: m, referenceCount: 0) }
        if m == 0 { return CERResult(substitutions: 0, deletions: n, insertions: 0, referenceCount: n) }

        // Bound memory for very long transcripts while preserving exact edit counts.
        if (n + 1) * (m + 1) > 4_000_000 {
            return linearSpaceResult(r, h)
        }

        struct Cell {
            var cost: Int32 = 0
            var op: UInt8 = 0 // 0 match, 1 sub, 2 del, 3 ins
        }
        let width = m + 1
        var grid = [Cell](repeating: Cell(), count: (n + 1) * width)
        for i in 1...n { grid[i * width] = Cell(cost: Int32(i), op: 2) }
        for j in 1...m { grid[j] = Cell(cost: Int32(j), op: 3) }
        for i in 1...n {
            for j in 1...m {
                let same = r[i - 1] == h[j - 1]
                var best = Cell(cost: grid[(i - 1) * width + j - 1].cost + (same ? 0 : 1), op: same ? 0 : 1)
                let del = grid[(i - 1) * width + j].cost + 1
                if del < best.cost { best = Cell(cost: del, op: 2) }
                let ins = grid[i * width + j - 1].cost + 1
                if ins < best.cost { best = Cell(cost: ins, op: 3) }
                grid[i * width + j] = best
            }
        }
        var i = n, j = m
        var sub = 0, del = 0, ins = 0
        while i > 0 || j > 0 {
            switch grid[i * width + j].op {
            case 0: i -= 1; j -= 1
            case 1: sub += 1; i -= 1; j -= 1
            case 2: del += 1; i -= 1
            default: ins += 1; j -= 1
            }
        }
        return CERResult(substitutions: sub, deletions: del, insertions: ins, referenceCount: n)
    }

    private struct Metric {
        var s = 0
        var d = 0
        var i = 0
        var cost: Int { s + d + i }
    }

    private static func linearSpaceResult(_ r: [Character], _ h: [Character]) -> CERResult {
        var previous = (0...h.count).map { Metric(s: 0, d: 0, i: $0) }
        for i in 1...r.count {
            var current = [Metric](repeating: Metric(), count: h.count + 1)
            current[0] = Metric(s: 0, d: i, i: 0)
            for j in 1...h.count {
                var best = previous[j - 1]
                if r[i - 1] != h[j - 1] { best.s += 1 }
                var deletion = previous[j]
                deletion.d += 1
                if deletion.cost < best.cost { best = deletion }
                var insertion = current[j - 1]
                insertion.i += 1
                if insertion.cost < best.cost { best = insertion }
                current[j] = best
            }
            previous = current
        }
        let last = previous[h.count]
        return CERResult(substitutions: last.s, deletions: last.d, insertions: last.i, referenceCount: r.count)
    }

    public static func cer(reference: String, hypothesis: String) -> Double {
        calculate(reference: reference, hypothesis: hypothesis).rate
    }
}

public struct CorrectionBenchmarkDataset: Codable, Sendable {
    public struct Sample: Codable, Sendable, Identifiable {
        public let id: String
        public let category: String
        public let source: String
        public let reference: String
        /// Hand-written candidate used to verify the evaluator; not a model-generated result.
        public let exampleCorrection: String
    }
    public let version: String
    public let language: String
    public let description: String
    public let samples: [Sample]

    public static func load(from url: URL) throws -> CorrectionBenchmarkDataset {
        try JSONDecoder().decode(CorrectionBenchmarkDataset.self, from: Data(contentsOf: url))
    }
}

public struct CorrectionBenchmarkReport: Codable, Sendable {
    public struct Row: Codable, Sendable {
        public let id: String
        public let before: CERResult
        public let after: CERResult
        public let output: String
        public let guardNotices: [String]
    }
    public let rows: [Row]

    public var beforeCER: Double {
        let total = rows.reduce(0) { $0 + $1.before.referenceCount }
        return total == 0 ? 0 : Double(rows.reduce(0) { $0 + $1.before.errors }) / Double(total)
    }
    public var afterCER: Double {
        let total = rows.reduce(0) { $0 + $1.after.referenceCount }
        return total == 0 ? 0 : Double(rows.reduce(0) { $0 + $1.after.errors }) / Double(total)
    }
    public var guardedSamples: Int { rows.filter { !$0.guardNotices.isEmpty }.count }
}

public enum CorrectionBenchmarkEvaluator {
    public static func evaluate(
        _ dataset: CorrectionBenchmarkDataset,
        hypotheses: [String: String],
        applyGuard: Bool = true
    ) throws -> CorrectionBenchmarkReport {
        var rows: [CorrectionBenchmarkReport.Row] = []
        for sample in dataset.samples {
            guard let candidate = hypotheses[sample.id] else {
                throw NSError(domain: "CorrectionBenchmark", code: 1, userInfo: [NSLocalizedDescriptionKey: "缺少样本 \(sample.id) 的修正结果"])
            }
            let decision = applyGuard
                ? CorrectionGuard.evaluate(original: sample.source, corrected: candidate)
                : CorrectionGuardDecision(text: candidate, notices: [])
            rows.append(.init(
                id: sample.id,
                before: CERCalculator.calculate(reference: sample.reference, hypothesis: sample.source),
                after: CERCalculator.calculate(reference: sample.reference, hypothesis: decision.text),
                output: decision.text,
                guardNotices: decision.notices
            ))
        }
        return CorrectionBenchmarkReport(rows: rows)
    }
}

public struct CorrectionGuardDecision: Equatable, Sendable {
    public let text: String
    public let notices: [String]
    public var reverted: Bool { !notices.isEmpty }
}

/// Rejects corrections that change facts or rewrite too much of the transcript.
public enum CorrectionGuard {
    private static func matches(_ pattern: String, _ text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range)
        }
    }

    static func numbers(in text: String) -> [String] {
        let normalized = text.precomposedStringWithCompatibilityMapping
        return matches("[-+]?[0-9]+(?:[.,:][0-9]+)*(?:%|‰)?", normalized)
    }

    static func chineseNumbers(in text: String) -> [String] {
        // Keep meaningful numeric expressions; standalone 一 (e.g. 一个/一下) is too common in speech.
        let pattern = "[零〇二两三四五六七八九十百千万亿]+(?:点[零〇一二三四五六七八九]+)?|一[零〇二两三四五六七八九十百千万亿]+"
        return matches(pattern, text)
    }

    static func latinEntities(in text: String) -> [String] {
        matches("[A-Za-z][A-Za-z0-9_.@+-]*", text).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "._+-@")).lowercased()
        }.filter { !$0.isEmpty }
    }

    static func negationCount(in text: String) -> Int {
        matches("不|没|无|未|别|勿", text).count
    }

    public static func evaluate(
        original: String,
        corrected: String,
        mode: CorrectionMode = .lightFix,
        isCustomPrompt: Bool = false,
        preferredTerms: [String] = []
    ) -> CorrectionGuardDecision {
        let out = corrected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return CorrectionGuardDecision(text: corrected, notices: [])
        }
        if out.isEmpty {
            return CorrectionGuardDecision(text: original, notices: ["修正结果为空，已保留原文"])
        }

        var notices: [String] = []
        let originalNumbers = numbers(in: original)
        let outputNumbers = numbers(in: out)
        if isCustomPrompt {
            // Extraction and meeting notes may omit nonessential details, but must not invent numbers.
            // Ignore formatting-only numbered list markers in generated minutes/action lists.
            let allowed = Set(originalNumbers)
            let withoutListMarkers = out.replacingOccurrences(
                of: #"(?m)^[ \t]*(?:[-*][ \t]+)?[0-9]{1,2}(?:[.)、）][ \t]+|[、）])"#,
                with: "",
                options: .regularExpression
            )
            if numbers(in: withoutListMarkers).contains(where: { !allowed.contains($0) }) {
                notices.append("修正结果出现原文没有的数字，已保留原文")
            }
        } else if originalNumbers != outputNumbers {
            notices.append("数字或时间发生变化，已保留原文")
        }

        if !isCustomPrompt && chineseNumbers(in: original) != chineseNumbers(in: out) {
            notices.append("中文数量表达发生变化，已保留原文")
        }

        let terms = preferredTerms.filter { !$0.isEmpty && original.localizedCaseInsensitiveContains($0) }
        if !isCustomPrompt {
            for term in terms where !out.localizedCaseInsensitiveContains(term) {
                notices.append("自定义词条「\(term)」丢失，已保留原文")
            }
        }

        // Preserve Latin identifiers such as product names. Allow a near spelling correction.
        let sourceEntities = latinEntities(in: original)
        let targetEntities = Set(latinEntities(in: out))
        if !isCustomPrompt {
            for entity in Set(sourceEntities).sorted() where !targetEntities.contains(entity) {
                let near = targetEntities.contains { candidate in
                    entity.count >= 4 && CERCalculator.calculate(reference: entity, hypothesis: candidate, ignorePunctuation: false).errors <= max(1, entity.count / 4)
                }
                let compact = out.lowercased().replacingOccurrences(of: " ", with: "")
                if !near && !compact.contains(entity) {
                    notices.append("专有名称「\(entity)」发生变化，已保留原文")
                    break
                }
            }
        }

        if !isCustomPrompt {
            let sourceNegations = negationCount(in: original)
            let outputNegations = negationCount(in: out)
            if outputNegations > sourceNegations + 1 || (sourceNegations > 0 && outputNegations == 0) {
                notices.append("肯定或否定含义可能发生变化，已保留原文")
            }

            let source = CERCalculator.normalize(original)
            let target = CERCalculator.normalize(out)
            let limit: Double
            switch mode {
            case .lightFix: limit = source.count < 20 ? 0.45 : 0.32
            case .cleanSpeech: limit = 0.50
            case .polished: limit = 0.60
            }
            let edit = CERCalculator.calculate(reference: original, hypothesis: out)
            if edit.rate > limit {
                notices.append("改写幅度过大，已保留原文")
            } else if source.count >= 8 && target.count > Int(Double(source.count) * 1.5) + 4 {
                notices.append("修正结果新增内容过多，已保留原文")
            }
        } else {
            let sourceCount = CERCalculator.normalize(original).count
            let outputCount = CERCalculator.normalize(out).count
            if outputCount > max(80, sourceCount * 2 + 20) {
                notices.append("自定义处理结果新增内容过多，已保留原文")
            }
        }

        return notices.isEmpty
            ? CorrectionGuardDecision(text: corrected, notices: [])
            : CorrectionGuardDecision(text: original, notices: notices)
    }
}
