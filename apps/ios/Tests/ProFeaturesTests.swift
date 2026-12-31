import Foundation
import XCTest
@testable import TinyScribe

@MainActor
final class ProFeaturesTests: XCTestCase {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suiteName = "tinyscribe.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }

    func testCustomVocabularyCRUDPersistenceAndReplacement() {
        let defaults = makeIsolatedDefaults()
        let store = CustomVocabularyStore(defaults: defaults, storageKey: "vocab.test")

        store.add(term: "TinyScribe", misrecognized: "tiny scribe")
        store.add(term: "声记", misrecognized: "声计")
        store.add(term: "声记专业版", misrecognized: "声计专业版")
        store.add(term: "Open Filmly", misrecognized: "")

        XCTAssertEqual(store.entries.count, 4)
        XCTAssertTrue(store.asrBiasString.contains("TinyScribe"))
        XCTAssertTrue(store.asrBiasString.contains("Open Filmly"))
        XCTAssertTrue(store.llmPromptSection.contains("声计 -> 声记"))

        // Longest replacement rule should run first ("声计专业版" before "声计"), and ASCII match is case-insensitive.
        let replaced = store.applyDeterministicReplacements(to: "今天用 TINY SCRIBE 和声计专业版还有声计做测试。")
        XCTAssertEqual(replaced, "今天用 TinyScribe 和声记专业版还有声记做测试。")

        // Disabling an entry excludes it from active replacement.
        if let entry = store.entries.first(where: { $0.term == "声记" }) {
            store.toggle(id: entry.id)
        }
        let afterDisable = store.applyDeterministicReplacements(to: "声计")
        XCTAssertEqual(afterDisable, "声计")

        // Persistence round-trip.
        let reloaded = CustomVocabularyStore(defaults: defaults, storageKey: "vocab.test")
        XCTAssertEqual(reloaded.entries.count, 4)

        if let firstID = reloaded.entries.first?.id {
            reloaded.delete(id: firstID)
        }
        XCTAssertEqual(reloaded.entries.count, 3)
    }

    func testCustomPromptStoreSeedsBuiltInTemplatesAndPersists() {
        let defaults = makeIsolatedDefaults()
        let store = CustomPromptStore(defaults: defaults, storageKey: "prompts.test", seededKey: "prompts.seeded.test")

        XCTAssertEqual(store.prompts.count, 2)
        XCTAssertTrue(store.prompts.contains { $0.name == "会议纪要" })
        XCTAssertTrue(store.prompts.contains { $0.name == "待办提炼" })

        store.add(name: "播客精简", instruction: "整理为适合发布的播客逐字稿")
        XCTAssertEqual(store.prompts.count, 3)

        let reloaded = CustomPromptStore(defaults: defaults, storageKey: "prompts.test", seededKey: "prompts.seeded.test")
        XCTAssertEqual(reloaded.prompts.count, 3)
        XCTAssertTrue(reloaded.prompts.contains { $0.name == "播客精简" })

        if var custom = reloaded.prompts.first(where: { $0.name == "播客精简" }) {
            custom.name = "播客终稿"
            reloaded.update(custom)
            XCTAssertEqual(reloaded.prompt(id: custom.id)?.name, "播客终稿")
            reloaded.delete(id: custom.id)
            XCTAssertNil(reloaded.prompt(id: custom.id))
        } else {
            XCTFail("Expected added prompt")
        }
    }

    func testDailyQuotaTrackerLimitsAndResetsAcrossDays() {
        let defaults = makeIsolatedDefaults()
        var currentDay = Date(timeIntervalSince1970: 1_767_139_200) // 2025-12-31 UTC
        let tracker = DailyQuotaTracker(
            dailyLimit: 3,
            defaults: defaults,
            keyPrefix: "quota.test",
            dateProvider: { currentDay }
        )

        XCTAssertEqual(tracker.remainingToday, 3)
        XCTAssertTrue(tracker.canUseFreeCorrection)

        tracker.recordUsage()
        tracker.recordUsage()
        XCTAssertEqual(tracker.remainingToday, 1)
        XCTAssertTrue(tracker.canUseFreeCorrection)

        tracker.recordUsage()
        XCTAssertEqual(tracker.remainingToday, 0)
        XCTAssertFalse(tracker.canUseFreeCorrection)

        // Advance by 24 hours -> quota resets to 3.
        currentDay = currentDay.addingTimeInterval(86_400)
        XCTAssertEqual(tracker.usedToday, 0)
        XCTAssertEqual(tracker.remainingToday, 3)
        XCTAssertTrue(tracker.canUseFreeCorrection)
    }

    func testEntitlementManagerGatingAndSafeInternalFallback() {
        let defaults = makeIsolatedDefaults()
        let quota = DailyQuotaTracker(dailyLimit: 3, defaults: defaults, keyPrefix: "entitlement.quota")
        let manager = EntitlementManager(defaults: defaults, quotaTracker: quota, autoStartStoreKit: false)

        // Default Free state
        XCTAssertFalse(manager.isPro)
        XCTAssertTrue(manager.hasAccess(to: .unlimitedCorrections)) // 3 free left
        XCTAssertFalse(manager.hasAccess(to: .customVocabulary))
        XCTAssertFalse(manager.hasAccess(to: .customPrompts))
        XCTAssertFalse(manager.hasAccess(to: .proExports))
        XCTAssertFalse(manager.hasAccess(to: .batchImport))

        // Exhaust 3 free corrections
        for _ in 0..<3 {
            manager.consumeCorrectionQuotaIfNeeded()
        }
        XCTAssertFalse(manager.hasAccess(to: .unlimitedCorrections))

        // When StoreKit has 0 live products, internal testing fallback can unlock Pro.
        XCTAssertTrue(manager.canShowInternalTestingUnlock)
        manager.internalTestingProOverride = true
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(manager.hasAccess(to: .customVocabulary))
        XCTAssertTrue(manager.hasAccess(to: .proExports))
        XCTAssertTrue(manager.hasAccess(to: .batchImport))

        // CRITICAL: When live StoreKit products exist, internalTestingProOverride MUST NEVER unlock Pro.
        manager.setTestState(purchasedIDs: [], simulatedLiveProductCount: 2)
        XCTAssertFalse(manager.canShowInternalTestingUnlock)
        XCTAssertFalse(manager.isPro)
        XCTAssertFalse(manager.hasAccess(to: .customVocabulary))

        // Real purchase unlocks Pro even with live products.
        manager.setTestState(purchasedIDs: [EntitlementManager.lifetimeProductID], simulatedLiveProductCount: 2)
        XCTAssertTrue(manager.isPro)
        XCTAssertTrue(manager.isLifetimePro)
        XCTAssertTrue(manager.hasAccess(to: .unlimitedCorrections))
    }

    func testTranscriptRecordBackwardCompatibleDecodingAndSummaryRoundTrip() throws {
        // Simulate legacy v1.0.0/v1.1.1 JSON without summaryText or customPromptName.
        let legacyJSON = """
        {
          "id": "22222222-2222-4222-8222-222222222222",
          "title": "旧版记录",
          "createdAt": 1767139200,
          "duration": 18.5,
          "languageCode": "zh",
          "sourceType": "microphone",
          "words": [],
          "segments": [],
          "fullText": "这是旧版本保存的转写内容"
        }
        """
        let decoded = try JSONDecoder().decode(TranscriptRecord.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.title, "旧版记录")
        XCTAssertFalse(decoded.hasSummary)
        XCTAssertNil(decoded.summaryText)
        XCTAssertNil(decoded.customPromptName)

        // Apply summary and round-trip encode/decode.
        var mutable = decoded
        mutable.applySummary(SummaryResult(
            summaryText: "### 核心摘要\n- 测试要点",
            modelID: "qwen2.5-1.5b-instruct-q4_k_m",
            modelDisplayName: "Qwen2.5 1.5B",
            elapsedSeconds: 2.4,
            completedAt: Date(timeIntervalSince1970: 1_767_139_300)
        ))
        XCTAssertTrue(mutable.hasSummary)

        let reencoded = try JSONEncoder().encode(mutable)
        let redecoded = try JSONDecoder().decode(TranscriptRecord.self, from: reencoded)
        XCTAssertEqual(redecoded.summaryText, "### 核心摘要\n- 测试要点")
        XCTAssertEqual(redecoded.summaryModelName, "Qwen2.5 1.5B")

        let md = TranscriptExporter.render(record: redecoded, format: .markdown)
        XCTAssertTrue(md.contains("## AI 摘要与待办"))
        XCTAssertTrue(md.contains("测试要点"))
    }

    func testPromptBuilderSupportsCustomInstructionVocabularyAndSummary() {
        let customChat = CorrectionPromptBuilder.buildChatMLPrompt(
            rawText: "测试原文",
            mode: .lightFix,
            usesQwen3NoThink: true,
            customInstruction: "整理为要点列表",
            vocabularySection: "【用户自定义词库】\nTinyScribe"
        )
        XCTAssertTrue(customChat.contains("整理为要点列表"))
        XCTAssertTrue(customChat.contains("TinyScribe"))
        XCTAssertTrue(customChat.contains("/no_think"))
        XCTAssertTrue(customChat.contains("<think>\n\n</think>"))

        let summaryPrompt = CorrectionPromptBuilder.buildSummaryChatMLPrompt(
            text: "今天讨论了下周发布 v1.2.0 的计划。",
            usesQwen3NoThink: false
        )
        XCTAssertTrue(summaryPrompt.contains("核心摘要"))
        XCTAssertTrue(summaryPrompt.contains("待办事项"))
    }

    func testInfoPlistDeclaresAudioVideoDocumentTypesAndBackgroundAudio() {
        let info = Bundle.main.infoDictionary
        XCTAssertEqual(info?["LSSupportsOpeningDocumentsInPlace"] as? Bool, true)

        let bgModes = info?["UIBackgroundModes"] as? [String] ?? []
        XCTAssertTrue(bgModes.contains("audio"))

        let docTypes = info?["CFBundleDocumentTypes"] as? [[String: Any]] ?? []
        let allUTIs = Set(docTypes.flatMap { ($0["LSItemContentTypes"] as? [String]) ?? [] })
        for requiredUTI in [
            "public.audio",
            "public.mpeg-4-audio",
            "public.mp3",
            "com.microsoft.waveform-audio",
            "public.mpeg-4",
            "com.apple.quicktime-movie"
        ] {
            XCTAssertTrue(allUTIs.contains(requiredUTI), "Missing UTI \(requiredUTI) in CFBundleDocumentTypes")
        }
    }
}
