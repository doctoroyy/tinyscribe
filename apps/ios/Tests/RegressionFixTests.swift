import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import TinyScribe

@MainActor
private final class RegressionBackgroundProvider: BackgroundTaskProviding {
    var nextID = 1
    var begun: [String] = []
    var ended: [Int] = []

    func begin(name: String, expiration: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        begun.append(name)
        defer { nextID += 1 }
        return UIBackgroundTaskIdentifier(rawValue: nextID)
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {
        ended.append(identifier.rawValue)
    }
}

@MainActor
private final class ImportGate {
    var isOpen = false
    func wait() async {
        while !isOpen {
            try? await Task.sleep(nanoseconds: 10_000_000)
            if Task.isCancelled { return }
        }
    }
}

private enum RegressionTestError: Error {
    case loadFailed
}

@MainActor
final class RegressionFixTests: XCTestCase {
    private func url(_ name: String) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(name + ".m4a")
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for condition")
    }

    func testModelStorageRefreshAndLanguageModelDeletion() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tinyscribe-models-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let manager = ModelManager(modelsDirectory: dir)
        let asr = try XCTUnwrap(ModelCatalog.allModels.first)
        let llm = try XCTUnwrap(LLMModelCatalog.allModels.first)

        try Data(repeating: 1, count: 128).write(to: manager.modelURL(for: asr))
        try Data(repeating: 2, count: 256).write(to: manager.llmModelURL(for: llm))
        manager.refreshInstalledState()
        XCTAssertTrue(manager.installedModelIDs.contains(asr.id))
        XCTAssertTrue(manager.hasAnyLLMInstalled)
        XCTAssertEqual(manager.totalStorageBytes, 384)

        manager.deleteModel(asr)
        XCTAssertFalse(manager.installedModelIDs.contains(asr.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: manager.modelURL(for: asr).path))
        XCTAssertEqual(manager.totalStorageBytes, 256)

        let view = ModelsView(
            modelManager: manager,
            correctionService: TranscriptCorrectionService(),
            vocabularyStore: CustomVocabularyStore(defaults: UserDefaults(suiteName: "tinyscribe.regression." + UUID().uuidString)!),
            promptStore: CustomPromptStore(defaults: UserDefaults(suiteName: "tinyscribe.regression." + UUID().uuidString)!),
            entitlementManager: EntitlementManager(defaults: UserDefaults(suiteName: "tinyscribe.regression." + UUID().uuidString)!, autoStartStoreKit: false)
        )
        let host = UIHostingController(rootView: view)
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.layoutIfNeeded()
        XCTAssertNotNil(host.view)
        window.isHidden = true

        manager.deleteLLMModel(llm)
        XCTAssertFalse(manager.hasAnyLLMInstalled)
        XCTAssertEqual(manager.totalStorageBytes, 0)
    }

    func testImportLanguageDetectionLoadsModelFirst() async throws {
        var events: [String] = []
        let result = try await ImportLanguageDetector.detect(
            load: {
                events.append("load")
            },
            detect: { () async -> String? in
                events.append("detect")
                return "zh"
            }
        )
        XCTAssertEqual(result, "zh")
        XCTAssertEqual(events, ["load", "detect"])
    }

    func testImportLanguageDetectionDoesNotDetectAfterLoadFailure() async {
        var detected = false
        do {
            let _: String? = try await ImportLanguageDetector.detect(
                load: { throw RegressionTestError.loadFailed },
                detect: { () async -> String? in
                    detected = true
                    return "en"
                }
            )
            XCTFail("Expected loading error")
        } catch {
            XCTAssertTrue(error is RegressionTestError)
        }
        XCTAssertFalse(detected)

        let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let engine = TinyASREngine()
        do {
            _ = try await engine.loadAndDetectLanguage(pcm16k: [0, 0.1], candidates: ["zh", "en"], lidURL: missing, vadURL: nil)
            XCTFail("Expected missing language model to fail loading")
        } catch {
            // Loading the missing file must fail before detection.
        }
    }

    func testSharedFilesQueueBehindActiveImportWithoutCancelling() async throws {
        let queue = ImportQueue()
        let gate = ImportGate()
        var started: [String] = []
        var indices: [Int] = []
        var cancelledDuringProcessing: [Bool] = []
        var starts = 0
        var finishes: [Bool] = []

        let process: ImportQueue.Processor = { item, index in
            started.append(item.url.deletingPathExtension().lastPathComponent)
            indices.append(index)
            if started.count == 1 {
                await gate.wait()
            }
            cancelledDuringProcessing.append(Task.isCancelled)
        }
        let first = [url("first"), url("second")]
        queue.enqueue(first, needsSecurityScope: false, onStart: { starts += 1 }, process: process, onFinish: { finishes.append($0) })
        try await waitUntil { started.count == 1 }

        queue.enqueue([url("shared1")], needsSecurityScope: false, onStart: { starts += 1 }, process: process, onFinish: { finishes.append($0) })
        queue.enqueue([url("shared2")], needsSecurityScope: false, onStart: { starts += 1 }, process: process, onFinish: { finishes.append($0) })

        XCTAssertTrue(queue.isRunning)
        XCTAssertEqual(queue.total, 4)
        XCTAssertEqual(queue.pendingCount, 3)
        XCTAssertEqual(started, ["first"])

        gate.isOpen = true
        await queue.waitUntilIdle()
        XCTAssertEqual(started, ["first", "second", "shared1", "shared2"])
        XCTAssertEqual(indices, [0, 1, 2, 3])
        XCTAssertEqual(cancelledDuringProcessing, [false, false, false, false])
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(finishes, [false])
        XCTAssertFalse(queue.isRunning)
    }

    func testExplicitCancelClearsQueueAndLaterImportStarts() async throws {
        let queue = ImportQueue()
        let gate = ImportGate()
        var processed: [String] = []
        var finishes: [Bool] = []
        let process: ImportQueue.Processor = { item, _ in
            processed.append(item.url.deletingPathExtension().lastPathComponent)
            if processed.count == 1 { await gate.wait() }
        }
        queue.enqueue([url("a"), url("b")], needsSecurityScope: false, onStart: {}, process: process, onFinish: { finishes.append($0) })
        try await waitUntil { processed.count == 1 }
        queue.cancel()
        await queue.waitUntilIdle()
        XCTAssertEqual(processed, ["a"])
        XCTAssertEqual(finishes, [true])
        XCTAssertFalse(queue.isRunning)

        queue.enqueue([url("c")], needsSecurityScope: false, onStart: {}, process: process, onFinish: { finishes.append($0) })
        await queue.waitUntilIdle()
        XCTAssertEqual(processed, ["a", "c"])
        XCTAssertEqual(finishes, [true, false])
    }

    func testCorrectionReacquiresBackgroundTaskWhenReturningToForeground() async throws {
        let gate = LLMForegroundGate.shared
        defer { gate.allow() }
        let provider = RegressionBackgroundProvider()
        let lease = BackgroundTaskLease(name: "TinyScribe.LLMCorrection", provider: provider)
        let service = TranscriptCorrectionService()
        service.setCorrectionLeaseForTesting(lease)
        // The tests control the foreground gate independently of the simulator's active state.
        service.synchronizeForegroundGate = {}
        defer {
            lease.end()
            service.setCorrectionLeaseForTesting(nil)
        }

        var attempts = 0
        var inactiveWhenSuspended = false
        let task = Task { @MainActor in
            try await service.runInForegroundForTesting { () async throws -> String in
                attempts += 1
                if attempts == 1 {
                    gate.suspend()
                    throw LocalLLMError.suspendedForBackground
                }
                XCTAssertTrue(lease.isActive)
                return "done"
            }
        }

        try await waitUntil { service.isDeferredUntilForeground }
        inactiveWhenSuspended = !lease.isActive
        XCTAssertTrue(inactiveWhenSuspended)
        XCTAssertEqual(provider.ended, [1])

        gate.allow()
        let result = try await task.value
        XCTAssertEqual(result, "done")
        XCTAssertEqual(attempts, 2)
        XCTAssertFalse(service.isDeferredUntilForeground)
        XCTAssertTrue(lease.isActive)
        XCTAssertEqual(provider.begun, ["TinyScribe.LLMCorrection", "TinyScribe.LLMCorrection"])

        // Subsequent foreground chunks reuse the same active assertion.
        _ = try await service.runInForegroundForTesting { 1 }
        XCTAssertEqual(provider.begun.count, 2)

        lease.end()
        XCTAssertEqual(provider.ended, [1, 2])
    }

    func testCancelledDeferredCorrectionDoesNotReacquireBackgroundTask() async throws {
        let gate = LLMForegroundGate.shared
        defer { gate.allow() }
        let provider = RegressionBackgroundProvider()
        let lease = BackgroundTaskLease(name: "cancel", provider: provider)
        let service = TranscriptCorrectionService()
        service.setCorrectionLeaseForTesting(lease)
        // The tests control the foreground gate independently of the simulator's active state.
        service.synchronizeForegroundGate = {}
        defer {
            lease.end()
            service.setCorrectionLeaseForTesting(nil)
        }

        gate.suspend()
        let task = Task { @MainActor in
            try await service.runInForegroundForTesting { 1 }
        }
        try await waitUntil { service.isDeferredUntilForeground }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        XCTAssertFalse(lease.isActive)
        XCTAssertEqual(provider.begun.count, 1)
    }

    func testBundleVersionIsUpdated() {
        XCTAssertEqual(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String, "2.1.0")
        XCTAssertEqual(Bundle.main.infoDictionary?["CFBundleVersion"] as? String, "14")
    }
}
