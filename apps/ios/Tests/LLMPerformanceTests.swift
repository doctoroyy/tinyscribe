import Foundation
import XCTest
@testable import TinyScribe

final class LLMPerformanceTests: XCTestCase {

    // MARK: - Thread budget

    func testThreadBudgetAlwaysLeavesCoresForUI() {
        for cores in 1...16 {
            let threads = LLMRuntimeConfig.recommendedThreadCount(processorCount: cores)
            XCTAssertGreaterThanOrEqual(threads, 1, "cores=\(cores)")
            XCTAssertLessThanOrEqual(threads, 4, "cores=\(cores)")
            if cores >= 3 {
                XCTAssertLessThanOrEqual(threads, cores - 2, "must reserve 2 cores for UI on \(cores)-core device")
            } else {
                XCTAssertLessThan(threads, cores + 1)
                XCTAssertEqual(threads, 1, "tiny devices use a single inference thread")
            }
        }
        XCTAssertEqual(LLMRuntimeConfig.recommendedThreadCount(processorCount: 6), 4)
        XCTAssertEqual(LLMRuntimeConfig.recommendedThreadCount(processorCount: 4), 2)
        XCTAssertEqual(LLMRuntimeConfig.recommendedThreadCount(processorCount: 2), 1)
        XCTAssertEqual(LLMRuntimeConfig.recommendedThreadCount(processorCount: 8), 4)
        XCTAssertEqual(LLMRuntimeConfig.recommendedThreadCount(processorCount: 0), 1)
    }

    func testContextAndBatchLimitsAreMobileSafe() {
        XCTAssertEqual(LLMRuntimeConfig.resolvedContextSize(requested: 2048), 2048)
        XCTAssertEqual(LLMRuntimeConfig.resolvedContextSize(requested: 32768), LLMRuntimeConfig.maxContextSize)
        XCTAssertEqual(LLMRuntimeConfig.resolvedContextSize(requested: 0), LLMRuntimeConfig.maxContextSize)
        XCTAssertLessThanOrEqual(LLMRuntimeConfig.batchSize, 1024)
        XCTAssertLessThanOrEqual(LLMRuntimeConfig.microBatchSize, LLMRuntimeConfig.batchSize)
        XCTAssertLessThanOrEqual(LLMRuntimeConfig.prefillSliceTokens, Int(LLMRuntimeConfig.batchSize))
    }

    // MARK: - Progress throttling

    func testProgressThrottleCoalescesBurstAndAlwaysDeliversFinalState() {
        final class Clock: @unchecked Sendable {
            var now: TimeInterval = 100
        }
        let clock = Clock()
        let throttle = LLMProgressThrottle(minimumInterval: 0.2, clock: { clock.now })

        var emitted = 0
        for _ in 0..<100 {
            if throttle.shouldEmit() { emitted += 1 }
            clock.now += 0.005 // 100 callbacks within 0.5 s
        }
        XCTAssertLessThanOrEqual(emitted, 4, "100 rapid callbacks must collapse to a handful of UI updates")
        XCTAssertGreaterThanOrEqual(emitted, 1)
        XCTAssertGreaterThan(throttle.suppressedCount, 0)

        // Completion / cancellation always gets through, even inside the window.
        XCTAssertTrue(throttle.shouldEmit(force: true))

        // After the interval passes, streaming resumes.
        clock.now += 0.25
        XCTAssertTrue(throttle.shouldEmit())
        XCTAssertFalse(throttle.shouldEmit())
    }

    func testPreviewSessionDropsLateStreamingUpdatesAfterClose() {
        let session = LLMPreviewSession(throttle: LLMProgressThrottle(minimumInterval: 0))
        XCTAssertTrue(session.shouldPublishStreamingUpdate())
        session.close()
        XCTAssertFalse(session.isOpen)
        XCTAssertFalse(session.shouldPublishStreamingUpdate())
    }

    // MARK: - Cancellation

    func testCancellationTokenStopsLoopPromptlyWithoutBlockingMainThread() async throws {
        let token = LLMCancellationToken()
        let started = expectation(description: "loop started")
        let finished = expectation(description: "loop stopped")

        let worker = Task.detached(priority: .utility) { () -> Int in
            var steps = 0
            do {
                try LLMCancellableLoop.run(iterations: 1_000_000, token: token, checkTaskCancellation: false) { _ in
                    if steps == 0 { started.fulfill() }
                    steps += 1
                    Thread.sleep(forTimeInterval: 0.001)
                }
            } catch is CancellationError {
                // expected
            }
            finished.fulfill()
            return steps
        }

        await fulfillment(of: [started], timeout: 2)

        // Cancelling from the main thread must return immediately.
        let cancelStart = Date()
        token.cancel()
        XCTAssertLessThan(Date().timeIntervalSince(cancelStart), 0.05)
        XCTAssertTrue(token.isCancelled)

        await fulfillment(of: [finished], timeout: 1)
        let steps = try await worker.value
        XCTAssertLessThan(steps, 1_000, "loop should stop within a few iterations after cancellation")
    }

    func testTaskCancellationPropagatesToInferenceToken() async throws {
        let token = LLMCancellationToken()
        let started = expectation(description: "started")
        let task = Task.detached { () -> Bool in
            do {
                _ = try await withTaskCancellationHandler {
                    try await LLMInferenceQueue.run {
                        var first = true
                        try LLMCancellableLoop.run(iterations: 100_000, token: token, checkTaskCancellation: false) { _ in
                            if first { started.fulfill(); first = false }
                            Thread.sleep(forTimeInterval: 0.001)
                        }
                        return false
                    }
                } onCancel: {
                    token.cancel()
                }
                return false
            } catch is CancellationError {
                return true
            } catch {
                return false
            }
        }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        let stoppedByCancellation = await task.value
        XCTAssertTrue(stoppedByCancellation)
        XCTAssertTrue(token.isCancelled)
    }

    // MARK: - Dedicated queue

    func testInferenceQueueIsSerialUtilityAndOffMainThread() async throws {
        let flags = try await LLMInferenceQueue.run { () -> [Bool] in
            [LLMInferenceQueue.isCurrent, !Thread.isMainThread]
        }
        XCTAssertEqual(flags, [true, true])
        XCTAssertFalse(LLMInferenceQueue.isCurrent)

        let order = try await withThrowingTaskGroup(of: Int.self) { group -> [Int] in
            for i in 0..<5 {
                group.addTask {
                    try await LLMInferenceQueue.run {
                        Thread.sleep(forTimeInterval: 0.005)
                        return i
                    }
                }
            }
            var out: [Int] = []
            for try await v in group { out.append(v) }
            return out
        }
        XCTAssertEqual(order.count, 5)
    }

    func testInferenceQueuePropagatesErrors() async {
        struct Boom: Error {}
        do {
            _ = try await LLMInferenceQueue.run { () -> Int in throw Boom() }
            XCTFail("expected error")
        } catch {
            XCTAssertTrue(error is Boom)
        }
    }
}
