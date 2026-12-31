import AVFoundation
import UIKit
import XCTest
@testable import TinyScribe

@MainActor
private final class FakeBackgroundTaskProvider: BackgroundTaskProviding {
    var nextID = 1
    var begun: [String] = []
    var ended: [Int] = []
    var expirations: [@MainActor () -> Void] = []

    func begin(name: String, expiration: @escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier {
        begun.append(name)
        expirations.append(expiration)
        defer { nextID += 1 }
        return UIBackgroundTaskIdentifier(rawValue: nextID)
    }

    func end(_ identifier: UIBackgroundTaskIdentifier) {
        ended.append(identifier.rawValue)
    }
}

final class BackgroundRecordingTests: XCTestCase {
    func testAppBundleEnablesBackgroundAudio() throws {
        // The unit-test host is the application itself.
        let info = try XCTUnwrap(Bundle.main.infoDictionary)
        let modes = try XCTUnwrap(info["UIBackgroundModes"] as? [String])
        XCTAssertTrue(modes.contains("audio"))
        XCTAssertEqual(Bundle.main.bundleIdentifier, "com.doctoroyy.tinyscribe")
        XCTAssertNotNil(info["NSMicrophoneUsageDescription"])

        // Verify the actual serialized Info.plist inside the built app as well.
        let url = Bundle.main.bundleURL.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: url)
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        XCTAssertEqual(plist["UIBackgroundModes"] as? [String], ["audio"])
    }

    func testRecordingStateSurvivesInterruptionsAndRouteChanges() {
        var machine = AudioCaptureStateMachine()
        XCTAssertEqual(machine.handle(.interruptionBegan), .none)
        XCTAssertEqual(machine.state, .idle)

        machine.handle(.started)
        XCTAssertEqual(machine.handle(.routeChanged), .checkEngine)
        XCTAssertEqual(machine.handle(.engineConfigurationChanged), .checkEngine)
        XCTAssertEqual(machine.state, .recording)

        XCTAssertEqual(machine.handle(.interruptionBegan), .pause)
        XCTAssertEqual(machine.state, .interrupted)
        XCTAssertTrue(machine.wantsRecording)
        XCTAssertEqual(machine.handle(.routeChanged), .none)
        XCTAssertEqual(machine.state, .interrupted)

        XCTAssertEqual(machine.handle(.interruptionEnded(shouldResume: false)), .restart)
        XCTAssertEqual(machine.state, .recovering)
        machine.markRecording()
        XCTAssertEqual(machine.state, .recording)

        XCTAssertEqual(machine.handle(.mediaServicesLost), .pause)
        XCTAssertEqual(machine.handle(.mediaServicesReset), .recreateEngine)

        XCTAssertEqual(machine.handle(.becameActive), .checkEngine)
        XCTAssertTrue(machine.wantsRecording)

        machine.handle(.stopped)
        XCTAssertEqual(machine.state, .idle)
        XCTAssertEqual(machine.handle(.interruptionEnded(shouldResume: true)), .none)
        XCTAssertEqual(machine.handle(.routeChanged), .none)
        XCTAssertEqual(machine.handle(.mediaServicesReset), .none)
        machine.markRecording()
        XCTAssertEqual(machine.state, .idle)
    }

    func testParseInterruptionNotifications() {
        XCTAssertEqual(
            AudioCaptureService.parseInterruption([
                AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.began.rawValue)
            ]),
            .interruptionBegan
        )
        XCTAssertEqual(
            AudioCaptureService.parseInterruption([
                AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.ended.rawValue),
                AVAudioSessionInterruptionOptionKey: NSNumber(value: AVAudioSession.InterruptionOptions.shouldResume.rawValue)
            ]),
            .interruptionEnded(shouldResume: true)
        )
        XCTAssertEqual(
            AudioCaptureService.parseInterruption([
                AVAudioSessionInterruptionTypeKey: NSNumber(value: AVAudioSession.InterruptionType.ended.rawValue)
            ]),
            .interruptionEnded(shouldResume: false)
        )
        XCTAssertNil(AudioCaptureService.parseInterruption(nil))
    }

    func testRecordingClockUsesElapsedTimeAndExcludesInterruptions() {
        var clock = RecordingClock()
        XCTAssertEqual(clock.elapsed(at: 10), 0)
        clock.resume(at: 10)
        XCTAssertEqual(clock.elapsed(at: 70), 60)
        clock.pause(at: 70)
        XCTAssertEqual(clock.elapsed(at: 100), 60)
        clock.resume(at: 100)
        clock.resume(at: 101)
        XCTAssertEqual(clock.elapsed(at: 105), 65)
    }

    func testIdleCaptureServiceCanStopSafely() {
        let service = AudioCaptureService()
        service.recoverIfNeeded()
        service.stop()
        XCTAssertEqual(service.state, .idle)
    }

    func testGPUGateRejectsWorkInBackground() throws {
        let gate = LLMForegroundGate(allowed: true)
        XCTAssertEqual(try gate.perform { 42 }, 42)
        XCTAssertTrue(gate.suspend())
        XCTAssertFalse(gate.isAllowed)

        var executed = false
        XCTAssertThrowsError(try gate.perform { executed = true }) { error in
            guard case LocalLLMError.suspendedForBackground = error else {
                return XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertFalse(executed)

        gate.allow()
        try gate.perform { executed = true }
        XCTAssertTrue(executed)
    }

    func testDeferredWorkResumesWhenForegroundReturns() async throws {
        let gate = LLMForegroundGate(allowed: false)
        let deferred = expectation(description: "Correction deferred")
        let task = Task { () -> Bool in
            try await gate.waitUntilAllowed {
                deferred.fulfill()
            }
            return gate.isAllowed
        }
        await fulfillment(of: [deferred], timeout: 2)
        XCTAssertFalse(gate.isAllowed)
        gate.allow()
        let resumed = try await task.value
        XCTAssertTrue(resumed)
    }

    func testDeferredWorkCanBeCancelled() async {
        let gate = LLMForegroundGate(allowed: false)
        let task = Task {
            try await gate.waitUntilAllowed()
        }
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }

    func testSuspendingWaitsForInFlightGPUOperation() async {
        let gate = LLMForegroundGate(allowed: true)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = try? gate.perform {
                started.signal()
                _ = release.wait(timeout: .now() + 3)
            }
        }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            DispatchQueue.global().async {
                _ = started.wait(timeout: .now() + 2)
                XCTAssertFalse(gate.suspend(waitTimeout: 0.01))
                release.signal()
                XCTAssertTrue(gate.suspend(waitTimeout: 2))
                cont.resume()
            }
        }
        XCTAssertFalse(gate.isAllowed)
    }

    @MainActor
    func testBackgroundTaskEndsOnceOnCompletion() {
        let provider = FakeBackgroundTaskProvider()
        let lease = BackgroundTaskLease(name: "save", provider: provider)
        XCTAssertTrue(lease.isActive)
        lease.begin()
        XCTAssertEqual(provider.begun, ["save"])
        lease.end()
        lease.end()
        XCTAssertFalse(lease.isActive)
        XCTAssertEqual(provider.ended, [1])

        // A stale expiration from the previous assertion must not end a new one.
        lease.begin()
        provider.expirations[0]()
        XCTAssertTrue(lease.isActive)
        lease.end()
        XCTAssertEqual(provider.ended, [1, 2])
    }

    @MainActor
    func testBackgroundTaskEndsOnExpiration() {
        let provider = FakeBackgroundTaskProvider()
        let lease = BackgroundTaskLease(name: "save", provider: provider)
        var expired = false
        lease.onExpiration = { expired = true }
        provider.expirations[0]()
        XCTAssertTrue(expired)
        XCTAssertFalse(lease.isActive)
        XCTAssertEqual(provider.ended, [1])
        lease.end()
        XCTAssertEqual(provider.ended, [1])
    }
}

