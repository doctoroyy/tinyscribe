import Foundation

public struct ASRModelSpec: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileName: String          // e.g. "zh.tzf.gz"
    public let localFileName: String     // e.g. "zh.tzf"
    public let languages: [String]       // e.g. ["zh"] or ["en", "es", "it", "pt"]
    public let displayNameZH: String
    public let displayNameEN: String
    public let approxSizeMB: Double
    public let isRecommended: Bool

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/\(fileName)")!
    }

    public init(
        id: String,
        fileName: String,
        languages: [String],
        displayNameZH: String,
        displayNameEN: String,
        approxSizeMB: Double,
        isRecommended: Bool = false
    ) {
        self.id = id
        self.fileName = fileName
        self.localFileName = fileName.hasSuffix(".gz") ? String(fileName.dropLast(3)) : fileName
        self.languages = languages
        self.displayNameZH = displayNameZH
        self.displayNameEN = displayNameEN
        self.approxSizeMB = approxSizeMB
        self.isRecommended = isRecommended
    }
}

public struct CoreAssetSpec: Identifiable, Hashable, Sendable {
    public let id: String
    public let fileName: String
    public let localFileName: String
    public let displayNameZH: String
    public let displayNameEN: String
    public let approxSizeMB: Double
    public let isRequired: Bool

    public var downloadURL: URL {
        URL(string: "https://huggingface.co/TelegramMessenger/TinyASR/resolve/main/models/\(fileName)")!
    }
}

public enum ModelCatalog {
    public static let sileroVAD = CoreAssetSpec(
        id: "silero_vad",
        fileName: "silero_vad.onnx.gz",
        localFileName: "silero_vad.onnx",
        displayNameZH: "语音活动检测 (Silero VAD)",
        displayNameEN: "Voice Activity Detection (Silero VAD)",
        approxSizeMB: 1.85,
        isRequired: true
    )

    public static let tinyPar = CoreAssetSpec(
        id: "tinypar",
        fileName: "tinypar.tpar.gz",
        localFileName: "tinypar.tpar",
        displayNameZH: "智能分段排版 (TinyPar)",
        displayNameEN: "Auto Paragraphing (TinyPar)",
        approxSizeMB: 0.68,
        isRequired: false
    )

    public static let tinyLID = CoreAssetSpec(
        id: "tinylid",
        fileName: "tinylid.bin.gz",
        localFileName: "tinylid.bin",
        displayNameZH: "75 语种自动识别 (TinyLID)",
        displayNameEN: "75-Language Auto Detection (TinyLID)",
        approxSizeMB: 3.70,
        isRequired: false
    )

    public static let coreAssets: [CoreAssetSpec] = [sileroVAD, tinyPar, tinyLID]

    public static let allModels: [ASRModelSpec] = [
        // Recommended & most popular
        ASRModelSpec(id: "zh", fileName: "zh.tzf.gz", languages: ["zh"], displayNameZH: "中文（普通话）", displayNameEN: "Chinese (Mandarin)", approxSizeMB: 35.5, isRecommended: true),
        ASRModelSpec(id: "en-es-it-pt", fileName: "en-es-it-pt.tzf.gz", languages: ["en", "es", "it", "pt"], displayNameZH: "英语 / 西班牙语 / 意大利语 / 葡萄牙语", displayNameEN: "English / Spanish / Italian / Portuguese", approxSizeMB: 30.7, isRecommended: true),
        ASRModelSpec(id: "yue", fileName: "yue.tzf.gz", languages: ["yue"], displayNameZH: "粤语", displayNameEN: "Cantonese", approxSizeMB: 37.9, isRecommended: true),
        ASRModelSpec(id: "ja", fileName: "ja.tzf.gz", languages: ["ja"], displayNameZH: "日语", displayNameEN: "Japanese", approxSizeMB: 37.0, isRecommended: true),
        ASRModelSpec(id: "ko", fileName: "ko.tzf.gz", languages: ["ko"], displayNameZH: "韩语", displayNameEN: "Korean", approxSizeMB: 36.0, isRecommended: true),
        ASRModelSpec(id: "fr-de", fileName: "fr-de.tzf.gz", languages: ["fr", "de"], displayNameZH: "法语 / 德语", displayNameEN: "French / German", approxSizeMB: 30.8, isRecommended: true),
        ASRModelSpec(id: "en-ru-uk", fileName: "en-ru-uk.tzf.gz", languages: ["en", "ru", "uk"], displayNameZH: "英语 / 俄语 / 乌克兰语", displayNameEN: "English / Russian / Ukrainian", approxSizeMB: 31.9, isRecommended: false),

        // Additional languages (covering all 38 Hugging Face TinyASR packs)
        ASRModelSpec(id: "ar", fileName: "ar.tzf.gz", languages: ["ar"], displayNameZH: "阿拉伯语", displayNameEN: "Arabic", approxSizeMB: 29.8),
        ASRModelSpec(id: "vi", fileName: "vi.tzf.gz", languages: ["vi"], displayNameZH: "越南语", displayNameEN: "Vietnamese", approxSizeMB: 35.1),
        ASRModelSpec(id: "th-lo", fileName: "th-lo.tzf.gz", languages: ["th", "lo"], displayNameZH: "泰语 / 老挝语", displayNameEN: "Thai / Lao", approxSizeMB: 35.1),
        ASRModelSpec(id: "id-ms", fileName: "id-ms.tzf.gz", languages: ["id", "ms"], displayNameZH: "印尼语 / 马来语", displayNameEN: "Indonesian / Malay", approxSizeMB: 29.9),
        ASRModelSpec(id: "hi-mr-ur", fileName: "hi-mr-ur.tzf.gz", languages: ["hi", "mr", "ur"], displayNameZH: "印地语 / 马拉地语 / 乌尔都语", displayNameEN: "Hindi / Marathi / Urdu", approxSizeMB: 30.4),
        ASRModelSpec(id: "tr-az", fileName: "tr-az.tzf.gz", languages: ["tr", "az"], displayNameZH: "土耳其语 / 阿塞拜疆语", displayNameEN: "Turkish / Azerbaijani", approxSizeMB: 29.9),
        ASRModelSpec(id: "nl-sv-no-da-is-af", fileName: "nl-sv-no-da-is-af.tzf.gz", languages: ["nl", "sv", "no", "da", "is", "af"], displayNameZH: "荷 / 瑞 / 挪 / 丹 / 冰 / 南非语", displayNameEN: "Dutch / Swedish / Norwegian / Danish / Icelandic / Afrikaans", approxSizeMB: 36.5),
        ASRModelSpec(id: "pl-cs-sk", fileName: "pl-cs-sk.tzf.gz", languages: ["pl", "cs", "sk"], displayNameZH: "波兰语 / 捷克语 / 斯洛伐克语", displayNameEN: "Polish / Czech / Slovak", approxSizeMB: 30.3),
        ASRModelSpec(id: "bg-sr-hr-bs-sl-mk", fileName: "bg-sr-hr-bs-sl-mk.tzf.gz", languages: ["bg", "sr", "hr", "bs", "sl", "mk"], displayNameZH: "保 / 塞 / 克 / 波 / 斯 / 马其顿语", displayNameEN: "Bulgarian / Serbian / Croatian / Bosnian / Slovenian / Macedonian", approxSizeMB: 35.1),
        ASRModelSpec(id: "hu-fi-et", fileName: "hu-fi-et.tzf.gz", languages: ["hu", "fi", "et"], displayNameZH: "匈牙利语 / 芬兰语 / 爱沙尼亚语", displayNameEN: "Hungarian / Finnish / Estonian", approxSizeMB: 36.0),
        ASRModelSpec(id: "ro-sq", fileName: "ro-sq.tzf.gz", languages: ["ro", "sq"], displayNameZH: "罗马尼亚语 / 阿尔巴尼亚语", displayNameEN: "Romanian / Albanian", approxSizeMB: 35.1),
        ASRModelSpec(id: "el", fileName: "el.tzf.gz", languages: ["el"], displayNameZH: "希腊语", displayNameEN: "Greek", approxSizeMB: 34.2),
        ASRModelSpec(id: "he", fileName: "he.tzf.gz", languages: ["he"], displayNameZH: "希伯来语", displayNameEN: "Hebrew", approxSizeMB: 36.1),
        ASRModelSpec(id: "fa", fileName: "fa.tzf.gz", languages: ["fa"], displayNameZH: "波斯语", displayNameEN: "Persian", approxSizeMB: 34.2),
        ASRModelSpec(id: "en-fa", fileName: "en-fa.tzf.gz", languages: ["en", "fa"], displayNameZH: "英语 / 波斯语", displayNameEN: "English / Persian", approxSizeMB: 28.7),
        ASRModelSpec(id: "en-km", fileName: "en-km.tzf.gz", languages: ["en", "km"], displayNameZH: "英语 / 高棉语", displayNameEN: "English / Khmer", approxSizeMB: 28.7),
        ASRModelSpec(id: "bn", fileName: "bn.tzf.gz", languages: ["bn"], displayNameZH: "孟加拉语", displayNameEN: "Bengali", approxSizeMB: 34.2),
        ASRModelSpec(id: "gu-bn-pa-si-or-as", fileName: "gu-bn-pa-si-or-as.tzf.gz", languages: ["gu", "bn", "pa", "si", "or", "as"], displayNameZH: "古吉拉特 / 孟加拉 / 旁遮普 / 僧伽罗等", displayNameEN: "Gujarati / Bengali / Punjabi / Sinhala / Odia / Assamese", approxSizeMB: 36.5),
        ASRModelSpec(id: "ta-te-kn-ml", fileName: "ta-te-kn-ml.tzf.gz", languages: ["ta", "te", "kn", "ml"], displayNameZH: "泰米尔 / 泰卢固 / 卡纳达 / 马拉雅拉姆语", displayNameEN: "Tamil / Telugu / Kannada / Malayalam", approxSizeMB: 37.0),
        ASRModelSpec(id: "ka-hy", fileName: "ka-hy.tzf.gz", languages: ["ka", "hy"], displayNameZH: "格鲁吉亚语 / 亚美尼亚语", displayNameEN: "Georgian / Armenian", approxSizeMB: 35.1),
        ASRModelSpec(id: "kk-ky", fileName: "kk-ky.tzf.gz", languages: ["kk", "ky"], displayNameZH: "哈萨克语 / 吉尔吉斯语", displayNameEN: "Kazakh / Kyrgyz", approxSizeMB: 36.0),
        ASRModelSpec(id: "uz", fileName: "uz.tzf.gz", languages: ["uz"], displayNameZH: "乌兹别克语", displayNameEN: "Uzbek", approxSizeMB: 32.6),
        ASRModelSpec(id: "lt-lv", fileName: "lt-lv.tzf.gz", languages: ["lt", "lv"], displayNameZH: "立陶宛语 / 拉脱维亚语", displayNameEN: "Lithuanian / Latvian", approxSizeMB: 35.1),
        ASRModelSpec(id: "be", fileName: "be.tzf.gz", languages: ["be"], displayNameZH: "白俄罗斯语", displayNameEN: "Belarusian", approxSizeMB: 35.1),
        ASRModelSpec(id: "am", fileName: "am.tzf.gz", languages: ["am"], displayNameZH: "阿姆哈拉语", displayNameEN: "Amharic", approxSizeMB: 35.0),
        ASRModelSpec(id: "mn", fileName: "mn.tzf.gz", languages: ["mn"], displayNameZH: "蒙古语", displayNameEN: "Mongolian", approxSizeMB: 35.0),
        ASRModelSpec(id: "my", fileName: "my.tzf.gz", languages: ["my"], displayNameZH: "缅甸语", displayNameEN: "Burmese", approxSizeMB: 34.2),
        ASRModelSpec(id: "ku", fileName: "ku.tzf.gz", languages: ["ku-Kurmanji", "ku-Sorani"], displayNameZH: "库尔德语", displayNameEN: "Kurdish", approxSizeMB: 35.1),
        ASRModelSpec(id: "tg", fileName: "tg.tzf.gz", languages: ["tg"], displayNameZH: "塔吉克语", displayNameEN: "Tajik", approxSizeMB: 35.0),
        ASRModelSpec(id: "tk", fileName: "tk.tzf.gz", languages: ["tk"], displayNameZH: "土库曼语", displayNameEN: "Turkmen", approxSizeMB: 35.1),
        ASRModelSpec(id: "tt-ba", fileName: "tt-ba.tzf.gz", languages: ["tt", "ba"], displayNameZH: "鞑靼语 / 巴什基尔语", displayNameEN: "Tatar / Bashkir", approxSizeMB: 36.0),
    ]

    public static func languageLabel(for code: String) -> String {
        let map: [String: String] = [
            "zh": "中文", "en": "English", "yue": "粤语", "ja": "日本語", "ko": "한국어",
            "es": "Español", "fr": "Français", "de": "Deutsch", "it": "Italiano", "pt": "Português",
            "ru": "Русский", "uk": "Українська", "ar": "العربية", "vi": "Tiếng Việt", "th": "ไทย",
            "id": "Bahasa Indonesia", "ms": "Bahasa Melayu", "hi": "हिन्दी", "tr": "Türkçe",
            "nl": "Nederlands", "sv": "Svenska", "pl": "Polski", "el": "Ελληνικά", "he": "עברית"
        ]
        return map[code.lowercased()] ?? code.uppercased()
    }
}
