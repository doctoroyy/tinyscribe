import Foundation

public enum CorrectionMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case lightFix
    case cleanSpeech
    case polished

    public var id: String { rawValue }

    public var titleZH: String {
        switch self {
        case .lightFix: return "轻量纠错"
        case .cleanSpeech: return "口语顺滑"
        case .polished: return "书面整理"
        }
    }

    public var subtitleZH: String {
        switch self {
        case .lightFix: return "修正同音错别字与标点，严格保留原话措辞"
        case .cleanSpeech: return "去除“嗯、啊、那个”等口癖与重复结巴，适合语音输入"
        case .polished: return "整理为清晰通顺的书面表达并合理分段"
        }
    }

    public var systemImage: String {
        switch self {
        case .lightFix: return "checkmark.bubble"
        case .cleanSpeech: return "waveform.badge.magnifyingglass"
        case .polished: return "doc.richtext"
        }
    }
}

public struct LLMModelSpec: Identifiable, Hashable, Sendable {
    public let id: String
    public let displayNameZH: String
    public let shortName: String
    public let badgeZH: String
    public let summaryZH: String
    public let fileName: String
    public let downloadURL: URL
    public let expectedSizeBytes: Int64
    public let isRecommended: Bool
    public let usesQwen3NoThink: Bool
    public let contextSize: UInt32

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: expectedSizeBytes, countStyle: .file)
    }
}

public enum LLMModelCatalog {
    public static let allModels: [LLMModelSpec] = [
        LLMModelSpec(
            id: "qwen3-0.6b-q4_k_m",
            displayNameZH: "Qwen3 0.6B（极速推荐）",
            shortName: "Qwen3 0.6B",
            badgeZH: "极速推荐",
            summaryZH: "体积仅约 397 MB、生成速度比 1.5B 快约 2.5 倍（已自动关闭思考链），日常纠错首选。",
            fileName: "Qwen3-0.6B-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3-0.6B-GGUF/resolve/main/Qwen3-0.6B-Q4_K_M.gguf")!,
            expectedSizeBytes: 396_705_472,
            isRecommended: true,
            usesQwen3NoThink: true,
            contextSize: 2048
        ),
        LLMModelSpec(
            id: "qwen2.5-0.5b-instruct-q4_k_m",
            displayNameZH: "Qwen2.5 0.5B（极速轻量）",
            shortName: "Qwen2.5 0.5B",
            badgeZH: "极速",
            summaryZH: "体积小、响应极快，适合短句实时纠错与低内存设备体验。",
            fileName: "qwen2.5-0.5b-instruct-q4_k_m.gguf",
            downloadURL: URL(string: "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf")!,
            expectedSizeBytes: 491_400_032,
            isRecommended: false,
            usesQwen3NoThink: false,
            contextSize: 2048
        ),
        LLMModelSpec(
            id: "qwen2.5-1.5b-instruct-q4_k_m",
            displayNameZH: "Qwen2.5 1.5B（高质量版）",
            shortName: "Qwen2.5 1.5B",
            badgeZH: "高质量",
            summaryZH: "中文同音字/语境纠错与深度风格改写更稳，适合追求高质量整理的用户。",
            fileName: "qwen2.5-1.5b-instruct-q4_k_m.gguf",
            downloadURL: URL(string: "https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf")!,
            expectedSizeBytes: 1_117_320_736,
            isRecommended: true,
            usesQwen3NoThink: false,
            contextSize: 2048
        ),
        LLMModelSpec(
            id: "qwen3-1.7b-q4_k_m",
            displayNameZH: "Qwen3 1.7B（新一代高精）",
            shortName: "Qwen3 1.7B",
            badgeZH: "高精",
            summaryZH: "新一代 Qwen3 架构（已自动关闭思考链直出结果），复杂语境纠错与书面整理更强。",
            fileName: "Qwen3-1.7B-Q4_K_M.gguf",
            downloadURL: URL(string: "https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q4_K_M.gguf")!,
            expectedSizeBytes: 1_107_409_472,
            isRecommended: false,
            usesQwen3NoThink: true,
            contextSize: 2048
        ),
    ]

    public static func model(id: String) -> LLMModelSpec? {
        allModels.first { $0.id == id }
    }

    public static var defaultRecommended: LLMModelSpec {
        allModels.first { $0.isRecommended } ?? allModels[0]
    }
}
