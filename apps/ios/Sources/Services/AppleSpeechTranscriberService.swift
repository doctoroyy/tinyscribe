import AVFoundation
import CoreMedia
import Foundation
#if canImport(Speech)
import Speech
#endif

public enum AppleSpeechAssetStatus: String, Equatable, Sendable {
    case unsupported
    case notInstalled
    case downloading
    case installed
}

public enum AppleSpeechTranscriberError: LocalizedError, Equatable, Sendable {
    case unsupportedOS
    case disabledByUser
    case unavailableOnDevice
    case unsupportedLocale(String)
    case assetNotInstalled
    case assetDownloadFailed(String)
    case emptyTranscription
    case audioFileFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedOS:
            return "当前系统版本不支持 Apple 高精度离线语音识别（需要 iOS 26 及以上）。"
        case .disabledByUser:
            return "已关闭 Apple 高精度语音识别。"
        case .unavailableOnDevice:
            return "当前设备暂不支持 Apple 离线语音识别引擎。"
        case .unsupportedLocale(let code):
            return "Apple 离线语音识别暂不支持语种：\(code)。"
        case .assetNotInstalled:
            return "Apple 离线语音资源尚未安装完成。"
        case .assetDownloadFailed(let msg):
            return "Apple 离线语音资源下载失败：\(msg)"
        case .emptyTranscription:
            return "Apple 离线语音识别未输出有效文字。"
        case .audioFileFailed(let msg):
            return "无法读取待识别的音频文件：\(msg)"
        }
    }
}

public struct AppleTranscriptionResult: Sendable, Equatable {
    public let fullText: String
    public let words: [TimedWord]
    public let segments: [TranscriptSegment]
    public let elapsedSeconds: Double
    public let asrEngine: String
    public let localeIdentifier: String

    public init(
        fullText: String,
        words: [TimedWord],
        segments: [TranscriptSegment],
        elapsedSeconds: Double,
        asrEngine: String = AppleSpeechTranscriberService.engineID,
        localeIdentifier: String = "zh-CN"
    ) {
        self.fullText = fullText
        self.words = words
        self.segments = segments
        self.elapsedSeconds = elapsedSeconds
        self.asrEngine = asrEngine
        self.localeIdentifier = localeIdentifier
    }
}

/// iOS 26+ Apple 端侧高精度语音识别服务（基于 `SpeechAnalyzer` + `SpeechTranscriber`）。
///
/// 通过 `#if canImport(Speech) && compiler(>=6.2)` 与 `@available(iOS 26.0, *)` 做双版本编译与运行时保护，
/// 确保在 Xcode 16 / iOS 18 SDK 与 Xcode 26/27 / iOS 26+ SDK 下均可零报错编译，
/// 并在不支持的系统或资源未就绪时由调用方无缝回退到 TinyASR。
@MainActor
public final class AppleSpeechTranscriberService: ObservableObject {
    public static let shared = AppleSpeechTranscriberService()

    public nonisolated static let engineID = "apple_speech_analyzer"
    public nonisolated static let tinyASREngineID = "tinyasr"
    public nonisolated static let preferAppleSpeechKey = "tinyscribe.asr.preferAppleSpeech"

    @Published public private(set) var assetStatus: AppleSpeechAssetStatus = .unsupported
    @Published public private(set) var downloadProgress: Double = 0
    @Published public private(set) var isDownloadingAsset: Bool = false
    @Published public private(set) var lastErrorMessage: String?

    public init() {}

    // MARK: - Preference & Capability Helpers

    /// 是否优先使用 Apple 端侧高精度识别；未显式设置时默认开启（true）。
    public nonisolated static func preferAppleSpeech(defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: preferAppleSpeechKey) == nil {
            return true
        }
        return defaults.bool(forKey: preferAppleSpeechKey)
    }

    public nonisolated static func setPreferAppleSpeech(_ enabled: Bool, defaults: UserDefaults = .standard) {
        defaults.set(enabled, forKey: preferAppleSpeechKey)
    }

    /// 当前系统与设备是否支持 iOS 26+ `SpeechTranscriber`。
    public nonisolated static var isSystemSupported: Bool {
        #if canImport(Speech) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return SpeechTranscriber.isAvailable
        }
        #endif
        return false
    }

    /// 用户已开启且当前系统支持时返回 true。
    public nonisolated static var isEnabledAndSupported: Bool {
        isEnabledAndSupported(defaults: .standard)
    }

    public nonisolated static func isEnabledAndSupported(defaults: UserDefaults) -> Bool {
        preferAppleSpeech(defaults: defaults) && isSystemSupported
    }

    /// 供纠错服务或 UI 判断一条记录是否已经过高精度 ASR 引擎转写。
    public nonisolated static func isHighAccuracyEngine(asrEngine: String?) -> Bool {
        guard let normalized = asrEngine?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty else {
            return false
        }
        return normalized == engineID
    }

    /// 将 TinyScribe 内部语言码映射为 Apple SpeechTranscriber 所需的 `Locale`。
    public nonisolated static func locale(for language: String) -> Locale {
        let normalized = language
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")

        switch normalized {
        case "", "auto", "zh", "zh-cn", "zh-hans", "zh-hans-cn":
            return Locale(identifier: "zh-CN")
        case "zh-tw", "zh-hant", "zh-hant-tw":
            return Locale(identifier: "zh-TW")
        case "zh-hk", "yue", "yue-cn", "yue-hk":
            return Locale(identifier: "zh-HK")
        case "en", "en-us":
            return Locale(identifier: "en-US")
        case "en-gb":
            return Locale(identifier: "en-GB")
        default:
            return Locale(identifier: language)
        }
    }

    /// 清洗并去重传给 `AnalysisContext.contextualStrings` 的热词数组。
    public nonisolated static func cleanHotwords(_ hotwords: [String], limit: Int = 100) -> [String] {
        var seen = Set<String>()
        var cleaned: [String] = []
        for raw in hotwords {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                cleaned.append(trimmed)
                if cleaned.count >= limit { break }
            }
        }
        return cleaned
    }

    /// 后台精转写回保护（遵循 1.5.1 防已删除记录复活原则）：
    /// - 若记录已被删除（`latest == nil`），返回 nil 丢弃精转结果；
    /// - 若精转期间用户已手动修改原文，返回 nil 保留用户修改；
    /// - 否则用高精度精转结果替换原文与时间分段并标记 `asrEngine`。
    public nonisolated static func refinedRecord(
        original: TranscriptRecord,
        latest: TranscriptRecord?,
        result: AppleTranscriptionResult
    ) -> TranscriptRecord? {
        guard var latest else { return nil }
        guard latest.fullText == original.fullText else { return nil }
        latest.applyRefinedASR(
            words: result.words,
            segments: result.segments,
            fullText: result.fullText,
            asrEngine: result.asrEngine
        )
        return latest
    }

    // MARK: - Asset Management

    public func assetStatus(for language: String) async -> AppleSpeechAssetStatus {
        #if canImport(Speech) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            guard SpeechTranscriber.isAvailable else {
                assetStatus = .unsupported
                return .unsupported
            }
            let target = Self.locale(for: language)
            guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: target) else {
                assetStatus = .unsupported
                return .unsupported
            }
            let transcriber = SpeechTranscriber(
                locale: resolved,
                transcriptionOptions: [],
                reportingOptions: [],
                attributeOptions: [.audioTimeRange]
            )
            let status = await AssetInventory.status(forModules: [transcriber])
            let mapped = Self.mapAssetStatus(status)
            assetStatus = mapped
            if mapped == .installed {
                downloadProgress = 1.0
            }
            return mapped
        }
        #endif
        assetStatus = .unsupported
        return .unsupported
    }

    @discardableResult
    public func prepareModelIfNeeded(for language: String) async throws -> AppleSpeechAssetStatus {
        #if canImport(Speech) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            guard SpeechTranscriber.isAvailable else {
                assetStatus = .unsupported
                throw AppleSpeechTranscriberError.unavailableOnDevice
            }
            let target = Self.locale(for: language)
            guard let resolved = await SpeechTranscriber.supportedLocale(equivalentTo: target) else {
                assetStatus = .unsupported
                throw AppleSpeechTranscriberError.unsupportedLocale(language)
            }
            let transcriber = SpeechTranscriber(
                locale: resolved,
                transcriptionOptions: [],
                reportingOptions: [],
                attributeOptions: [.audioTimeRange]
            )

            let currentStatus = await AssetInventory.status(forModules: [transcriber])
            switch currentStatus {
            case .installed:
                assetStatus = .installed
                downloadProgress = 1.0
                return .installed
            case .unsupported:
                assetStatus = .unsupported
                throw AppleSpeechTranscriberError.unsupportedLocale(language)
            case .supported, .downloading:
                break
            @unknown default:
                assetStatus = .unsupported
                throw AppleSpeechTranscriberError.unsupportedLocale(language)
            }

            isDownloadingAsset = true
            assetStatus = .downloading
            downloadProgress = 0
            lastErrorMessage = nil
            defer {
                isDownloadingAsset = false
            }

            do {
                if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                    let progressTask = Task { @MainActor [weak self] in
                        while !Task.isCancelled {
                            self?.downloadProgress = request.progress.fractionCompleted
                            try? await Task.sleep(nanoseconds: 150_000_000)
                        }
                    }
                    defer { progressTask.cancel() }
                    try await request.downloadAndInstall()
                    downloadProgress = 1.0
                }
            } catch {
                lastErrorMessage = error.localizedDescription
                let refreshed = await assetStatus(for: language)
                if refreshed == .installed {
                    return .installed
                }
                throw AppleSpeechTranscriberError.assetDownloadFailed(error.localizedDescription)
            }

            let updated = await assetStatus(for: language)
            if updated == .installed {
                return .installed
            }
            throw AppleSpeechTranscriberError.assetNotInstalled
        }
        #endif
        assetStatus = .unsupported
        throw AppleSpeechTranscriberError.unsupportedOS
    }

    // MARK: - Audio File Transcription

    /// 使用 Apple 端侧 `SpeechAnalyzer` + `SpeechTranscriber` 对本地音频文件做整段高精度转写。
    /// 若设备不支持、用户已关闭、资源无法就绪或转写为空，将抛出明确错误以便调用方回退至 TinyASR。
    public func transcribeAudioFile(
        at url: URL,
        language: String,
        hotwords: [String] = []
    ) async throws -> AppleTranscriptionResult {
        guard Self.preferAppleSpeech() else {
            throw AppleSpeechTranscriberError.disabledByUser
        }

        #if canImport(Speech) && compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return try await transcribeAudioFileiOS26(at: url, language: language, hotwords: hotwords)
        }
        #endif

        throw AppleSpeechTranscriberError.unsupportedOS
    }

    #if canImport(Speech) && compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func mapAssetStatus(_ status: AssetInventory.Status) -> AppleSpeechAssetStatus {
        switch status {
        case .installed:
            return .installed
        case .downloading:
            return .downloading
        case .supported:
            return .notInstalled
        case .unsupported:
            return .unsupported
        @unknown default:
            return .unsupported
        }
    }

    @available(iOS 26.0, *)
    private func transcribeAudioFileiOS26(
        at url: URL,
        language: String,
        hotwords: [String]
    ) async throws -> AppleTranscriptionResult {
        let startTime = Date()

        guard SpeechTranscriber.isAvailable else {
            throw AppleSpeechTranscriberError.unavailableOnDevice
        }

        let requestedLocale = Self.locale(for: language)
        guard let resolvedLocale = await SpeechTranscriber.supportedLocale(equivalentTo: requestedLocale) else {
            throw AppleSpeechTranscriberError.unsupportedLocale(language)
        }

        let transcriber = SpeechTranscriber(
            locale: resolvedLocale,
            transcriptionOptions: [],
            reportingOptions: [],
            attributeOptions: [.audioTimeRange]
        )

        let status = await AssetInventory.status(forModules: [transcriber])
        switch status {
        case .installed:
            assetStatus = .installed
        case .supported, .downloading:
            _ = try await prepareModelIfNeeded(for: language)
        case .unsupported:
            assetStatus = .unsupported
            throw AppleSpeechTranscriberError.unsupportedLocale(language)
        @unknown default:
            assetStatus = .unsupported
            throw AppleSpeechTranscriberError.unsupportedLocale(language)
        }

        let audioFile: AVAudioFile
        do {
            audioFile = try AVAudioFile(forReading: url)
        } catch {
            throw AppleSpeechTranscriberError.audioFileFailed(error.localizedDescription)
        }

        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let cleanedHotwords = Self.cleanHotwords(hotwords)
        if !cleanedHotwords.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = cleanedHotwords
            try await analyzer.setContext(context)
        }

        let collector = Task<[TimedWord], Error> {
            var collected: [TimedWord] = []
            for try await result in transcriber.results where result.isFinal {
                try Task.checkCancellation()
                let chunkWords = Self.extractTimedWords(from: result.text, fallbackRange: result.range)
                collected.append(contentsOf: chunkWords)
            }
            return collected
        }

        do {
            _ = try await analyzer.analyzeSequence(from: audioFile)
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            collector.cancel()
            throw error
        }

        let words = try await collector.value
        let fullText = WordAssembler.assembleText(from: words)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !fullText.isEmpty else {
            throw AppleSpeechTranscriberError.emptyTranscription
        }

        let segments = WordAssembler.buildSegments(from: words)
        let elapsed = Date().timeIntervalSince(startTime)

        return AppleTranscriptionResult(
            fullText: fullText,
            words: words,
            segments: segments,
            elapsedSeconds: elapsed,
            asrEngine: Self.engineID,
            localeIdentifier: resolvedLocale.identifier
        )
    }

    @available(iOS 26.0, *)
    private nonisolated static func extractTimedWords(
        from attributedString: AttributedString,
        fallbackRange: CMTimeRange
    ) -> [TimedWord] {
        var words: [TimedWord] = []
        let fallbackTimes = Self.secondsRange(from: fallbackRange)

        for run in attributedString.runs {
            let rawText = String(attributedString[run.range].characters)
            if rawText.contains("\n") {
                let trimmedBreak = rawText.trimmingCharacters(in: .whitespaces)
                if trimmedBreak == "\n" || trimmedBreak == "\n\n" {
                    let t = fallbackTimes?.start ?? words.last?.end ?? 0
                    words.append(TimedWord(text: trimmedBreak, start: t, end: t, join: false))
                    continue
                }
            }

            let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            let runTimes = run.audioTimeRange.flatMap(Self.secondsRange(from:)) ?? fallbackTimes
            let start = max(0, runTimes?.start ?? words.last?.end ?? 0)
            let end = max(start, runTimes?.end ?? start)
            words.append(TimedWord(text: trimmed, start: start, end: end, join: false))
        }

        if words.isEmpty {
            let plain = String(attributedString.characters).trimmingCharacters(in: .whitespacesAndNewlines)
            if !plain.isEmpty {
                let start = max(0, fallbackTimes?.start ?? 0)
                let end = max(start, fallbackTimes?.end ?? start)
                words.append(TimedWord(text: plain, start: start, end: end, join: false))
            }
        }

        return words
    }

    private nonisolated static func secondsRange(from timeRange: CMTimeRange) -> (start: Double, end: Double)? {
        guard timeRange.isValid, !timeRange.isIndefinite else { return nil }
        let start = CMTimeGetSeconds(timeRange.start)
        let duration = CMTimeGetSeconds(timeRange.duration)
        guard start.isFinite else { return nil }
        let safeStart = max(0, start)
        let safeEnd = duration.isFinite ? max(safeStart, safeStart + max(0, duration)) : safeStart
        return (safeStart, safeEnd)
    }
    #endif
}
