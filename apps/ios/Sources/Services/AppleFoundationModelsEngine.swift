import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

public enum AppleFoundationAvailability: Equatable, Sendable {
    case available
    case unsupportedOS
    case deviceNotEligible
    case appleIntelligenceNotEnabled
    case modelNotReady
    case unavailable(String)

    public var isAvailable: Bool {
        if case .available = self { return true }
        return false
    }

    public var statusDescriptionZH: String {
        switch self {
        case .available:
            return "已就绪（零下载端侧加速）"
        case .unsupportedOS:
            return "需要 iOS 26 及以上系统"
        case .deviceNotEligible:
            return "当前设备不支持 Apple 智能"
        case .appleIntelligenceNotEnabled:
            return "请在系统设置中开启 Apple 智能"
        case .modelNotReady:
            return "系统端侧模型正在准备中"
        case .unavailable(let reason):
            return reason.isEmpty ? "暂不可用" : reason
        }
    }
}

public enum AppleFoundationError: LocalizedError, Sendable {
    case unavailable(String)
    case emptyResponse
    case generationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let detail):
            return "Apple 端侧智能不可用：\(detail)"
        case .emptyResponse:
            return "Apple 端侧智能未返回有效文本。"
        case .generationFailed(let detail):
            return "Apple 端侧智能处理失败：\(detail)"
        }
    }
}

/// Zero-download on-device LLM backend powered by Apple's FoundationModels (iOS 26+).
/// Safely guarded with `#if canImport(FoundationModels)` and `@available(iOS 26.0, *)`
/// so it compiles cleanly on both Xcode 16 (iOS 18 SDK) and Xcode 27+ (iOS 26+ SDK).
public actor AppleFoundationModelsEngine {
    /// Conservative per-chunk character cap so instructions + input + output stay well inside
    /// FoundationModels' 4096-token context window.
    public static let maxChunkCharacters: Int = 1100

    public init() {}

    public nonisolated static func availability() -> AppleFoundationAvailability {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let model = SystemLanguageModel.default
            switch model.availability {
            case .available:
                if model.supportsLocale(Locale(identifier: "zh-Hans")) {
                    return .available
                }
                return .unavailable("当前系统语言模型暂不支持简体中文")
            case .unavailable(let reason):
                switch reason {
                case .deviceNotEligible:
                    return .deviceNotEligible
                case .appleIntelligenceNotEnabled:
                    return .appleIntelligenceNotEnabled
                case .modelNotReady:
                    return .modelNotReady
                @unknown default:
                    return .unavailable("系统模型暂不可用")
                }
            }
        }
        #endif
        return .unsupportedOS
    }

    public nonisolated static var isAvailable: Bool {
        availability().isAvailable
    }

    /// Generates a response using a fresh `LanguageModelSession` per call so context never overflows.
    public func generate(
        systemInstruction: String,
        userPrompt: String,
        temperature: Double = 0.0,
        maxResponseTokens: Int = 1024
    ) async throws -> String {
        let status = Self.availability()
        guard status.isAvailable else {
            throw AppleFoundationError.unavailable(status.statusDescriptionZH)
        }

        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            do {
                let session = LanguageModelSession(instructions: systemInstruction)
                let options = GenerationOptions(
                    temperature: temperature,
                    maximumResponseTokens: maxResponseTokens
                )
                let response = try await session.respond(to: userPrompt, options: options)
                let text = response.content.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else {
                    throw AppleFoundationError.emptyResponse
                }
                return text
            } catch let error as AppleFoundationError {
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw AppleFoundationError.generationFailed(error.localizedDescription)
            }
        }
        #endif

        throw AppleFoundationError.unavailable(AppleFoundationAvailability.unsupportedOS.statusDescriptionZH)
    }

    /// Processes potentially long text by splitting into safe chunks within FoundationModels' context window.
    public func processChunked(
        text: String,
        systemInstruction: String,
        userPromptBuilder: (String) -> String,
        temperature: Double = 0.0,
        maxResponseTokens: Int = 1024,
        onChunkProgress: (@Sendable (Int, Int) -> Void)? = nil
    ) async throws -> [String] {
        let chunks = TranscriptChunker.chunkText(text, maxCharacters: Self.maxChunkCharacters)
        var outputs: [String] = []
        outputs.reserveCapacity(chunks.count)
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            onChunkProgress?(index, chunks.count)
            let result = try await generate(
                systemInstruction: systemInstruction,
                userPrompt: userPromptBuilder(chunk),
                temperature: temperature,
                maxResponseTokens: maxResponseTokens
            )
            outputs.append(result)
        }
        return outputs
    }
}
