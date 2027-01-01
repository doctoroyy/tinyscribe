import Foundation
import XCTest
@testable import TinyScribe

final class TurboAIEngineTests: XCTestCase {

    // MARK: - TranscriptDiffApplier

    func testDiffApplierNormalJSONPatches() {
        let original = "今天我们开了一个关于声计新版本的会，大家觉得石别率还需要提高。"
        let modelOutput = #"[{"f":"声计","t":"声记"},{"f":"石别率","t":"识别率"}]"#

        let result = TranscriptDiffApplier.apply(rawModelOutput: modelOutput, to: original)
        XCTAssertTrue(result.parsedValidJSON)
        XCTAssertEqual(result.appliedCount, 2)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(result.text, "今天我们开了一个关于声记新版本的会，大家觉得识别率还需要提高。")
    }

    func testDiffApplierMarkdownCodeFenceAndThinkTags() {
        let original = "明天上午十点在三号会议室讨论苹果的语音引擎。"
        let modelOutput = """
        <think>
        检查错别字：十点 -> 10点 无需改，三号 -> 3号 无需改，苹果 -> Apple。
        </think>
        ```json
        [{"f":"苹果的语音引擎","t":"Apple 语音引擎"}]
        ```
        """

        let result = TranscriptDiffApplier.apply(rawModelOutput: modelOutput, to: original)
        XCTAssertTrue(result.parsedValidJSON)
        XCTAssertEqual(result.appliedCount, 1)
        XCTAssertEqual(result.text, "明天上午十点在三号会议室讨论Apple 语音引擎。")
    }

    func testDiffApplierEmptyArrayPreservesOriginal() {
        let original = "这段中文转写非常准确，不需要做任何修改。"
        let result = TranscriptDiffApplier.apply(rawModelOutput: "[]", to: original)
        XCTAssertTrue(result.parsedValidJSON)
        XCTAssertEqual(result.appliedCount, 0)
        XCTAssertEqual(result.text, original)
    }

    func testDiffApplierMalformedJSONSafelyFallsBackToOriginal() {
        let original = "这是一段原始语音转写，模型如果胡言乱语不能破坏原文。"
        let result = TranscriptDiffApplier.apply(rawModelOutput: "好的，我认为这里有两处错误：第一处……", to: original)
        XCTAssertFalse(result.parsedValidJSON)
        XCTAssertEqual(result.appliedCount, 0)
        XCTAssertEqual(result.text, original)
    }

    func testDiffApplierMultiplePatchesDoNotCorruptUnmatchedOrOverDelete() {
        let original = "第一句有错字啊，第二句也有错字啊，第三句保持不变。"
        let modelOutput = #"[{"f":"第一句有错字啊","t":"第一句已修正"},{"f":"不存在的词","t":"替换"},{"f":"第三句保持不变。第三句保持不变。","t":""},{"f":"第二句也有错字啊","t":"第二句也修正"}]"#

        let result = TranscriptDiffApplier.apply(rawModelOutput: modelOutput, to: original)
        XCTAssertTrue(result.parsedValidJSON)
        XCTAssertEqual(result.appliedCount, 2)
        XCTAssertEqual(result.skippedCount, 2)
        XCTAssertEqual(result.text, "第一句已修正，第二句也修正，第三句保持不变。")
    }

    func testShouldUseDiffPatchHeuristics() {
        let punctuated = "今天我们开会讨论了新版本的上线计划，整体进度比较顺利。"
        XCTAssertTrue(TranscriptDiffApplier.shouldUseDiffPatch(text: punctuated, mode: .lightFix, customPrompt: nil))
        XCTAssertFalse(TranscriptDiffApplier.shouldUseDiffPatch(text: punctuated, mode: .polished, customPrompt: nil))
        XCTAssertFalse(TranscriptDiffApplier.shouldUseDiffPatch(text: punctuated, mode: .cleanSpeech, customPrompt: nil))

        let longUnpunctuated = String(repeating: "今天开会讨论新版本计划", count: 6)
        XCTAssertFalse(TranscriptDiffApplier.shouldUseDiffPatch(text: longUnpunctuated, mode: .lightFix, customPrompt: nil))
    }

    // MARK: - AIEnginePreference 3-Tier Routing & Smart Skip

    func testAutoFastRoutingPriorityAndFallbackOrder() {
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .autoFast, cloudReady: true, appleAvailable: true, localAvailable: true),
            [.cloudBYOK, .appleIntelligence, .localQwen]
        )
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .autoFast, cloudReady: false, appleAvailable: true, localAvailable: true),
            [.appleIntelligence, .localQwen]
        )
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .autoFast, cloudReady: false, appleAvailable: false, localAvailable: true),
            [.localQwen]
        )
    }

    func testCloudBYOKFallsBackToLocalQwen() {
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .cloudBYOK, cloudReady: true, appleAvailable: true, localAvailable: true),
            [.cloudBYOK, .localQwen]
        )
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .cloudBYOK, cloudReady: false, appleAvailable: true, localAvailable: true),
            [.localQwen]
        )
    }

    func testStrictEnginePreferences() {
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .localQwen, cloudReady: true, appleAvailable: true, localAvailable: true),
            [.localQwen]
        )
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .appleIntelligence, cloudReady: true, appleAvailable: true, localAvailable: true),
            [.appleIntelligence]
        )
        XCTAssertEqual(
            AIEngineRouter.resolveChain(preference: .appleIntelligence, cloudReady: true, appleAvailable: false, localAvailable: true),
            []
        )
    }

    func testSmartAutoCorrectSkipForHighAccuracyASR() {
        let disabledCloud = CloudLLMConfiguration(
            isEnabled: false,
            provider: .deepseek,
            baseURL: CloudLLMProviderPreset.deepseek.defaultBaseURL,
            modelName: CloudLLMProviderPreset.deepseek.defaultModelName,
            apiKey: ""
        )
        let enabledCloud = CloudLLMConfiguration(
            isEnabled: true,
            provider: .deepseek,
            baseURL: CloudLLMProviderPreset.deepseek.defaultBaseURL,
            modelName: CloudLLMProviderPreset.deepseek.defaultModelName,
            apiKey: "sk-test-key"
        )

        // High-accuracy ASR + local Qwen only -> skip slow auto-correction after recording
        XCTAssertFalse(TranscriptCorrectionService.shouldAutoCorrectAfterRecording(
            isHighAccuracyASR: true,
            preference: .autoFast,
            cloudConfig: disabledCloud,
            appleAvailable: false
        ))

        // High-accuracy ASR + Apple FoundationModels available -> fast auto-polish enabled
        XCTAssertTrue(TranscriptCorrectionService.shouldAutoCorrectAfterRecording(
            isHighAccuracyASR: true,
            preference: .autoFast,
            cloudConfig: disabledCloud,
            appleAvailable: true
        ))

        // High-accuracy ASR + Cloud BYOK ready -> fast auto-polish enabled
        XCTAssertTrue(TranscriptCorrectionService.shouldAutoCorrectAfterRecording(
            isHighAccuracyASR: true,
            preference: .autoFast,
            cloudConfig: enabledCloud,
            appleAvailable: false
        ))

        // Non-high-accuracy ASR (TinyASR) -> keep auto-correction enabled
        XCTAssertTrue(TranscriptCorrectionService.shouldAutoCorrectAfterRecording(
            isHighAccuracyASR: false,
            preference: .localQwen,
            cloudConfig: disabledCloud,
            appleAvailable: false
        ))
    }

    // MARK: - OpenAICompatibleLLMEngine URL Normalization & Request Building

    func testOpenAICompatibleURLNormalization() throws {
        XCTAssertEqual(
            try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "https://api.deepseek.com/v1").absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "https://api.deepseek.com/v1///").absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "https://dashscope.aliyuncs.com/compatible-mode/v1/").absoluteString,
            "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions"
        )
        XCTAssertEqual(
            try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "https://api.openai.com/v1/chat/completions/").absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        XCTAssertThrowsError(try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "not-a-url"))
        XCTAssertThrowsError(try OpenAICompatibleLLMEngine.chatCompletionsURL(from: "   "))
    }

    func testOpenAICompatibleRequestConstruction() throws {
        let request = try OpenAICompatibleLLMEngine.makeChatCompletionsRequest(
            baseURL: CloudLLMProviderPreset.dashscope.defaultBaseURL,
            apiKey: "sk-demo-123",
            model: CloudLLMProviderPreset.dashscope.defaultModelName,
            systemPrompt: "sys",
            userPrompt: "usr",
            temperature: 0.0,
            maxTokens: 300
        )

        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.url?.absoluteString, "https://dashscope.aliyuncs.com/compatible-mode/v1/chat/completions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer sk-demo-123")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.timeoutInterval, 20, accuracy: 0.01)

        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "qwen-turbo-latest")
        XCTAssertEqual(json["max_tokens"] as? Int, 300)
        XCTAssertEqual(json["stream"] as? Bool, false)
        let messages = try XCTUnwrap(json["messages"] as? [[String: String]])
        XCTAssertEqual(messages.count, 2)
        XCTAssertEqual(messages[0]["role"], "system")
        XCTAssertEqual(messages[1]["role"], "user")

        XCTAssertThrowsError(try OpenAICompatibleLLMEngine.makeChatCompletionsRequest(
            baseURL: "https://api.deepseek.com/v1",
            apiKey: "   ",
            model: "deepseek-chat",
            systemPrompt: "s",
            userPrompt: "u"
        ))
    }

    func testRecommendedFastModelIsQwen3_06B() {
        XCTAssertEqual(LLMModelCatalog.defaultRecommended.id, "qwen3-0.6b-q4_k_m")
        XCTAssertTrue(LLMModelCatalog.defaultRecommended.usesQwen3NoThink)
        XCTAssertEqual(LLMModelCatalog.defaultRecommended.contextSize, 2048)
    }
}
