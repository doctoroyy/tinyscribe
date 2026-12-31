import AVFoundation
import Foundation
import Observation

/// Immutable snapshot of one transcript segment's time span, used for O(log N) playback lookup.
public struct PlaybackSegmentSpan: Hashable, Sendable {
    public let id: UUID
    public let startTime: Double
    public let endTime: Double

    public init(id: UUID, startTime: Double, endTime: Double) {
        self.id = id
        self.startTime = startTime
        self.endTime = endTime
    }
}

/// Pure helpers for locating the segment under the playhead. Kept free of UIKit/AVFoundation state so it is unit-testable.
public enum PlaybackSegmentLookup {
    /// Grace period (seconds) after a segment ends during which it is still considered active,
    /// matching the legacy per-row check `currentTime <= endTime + 0.3`.
    public static let trailingGrace: Double = 0.3

    public static func spans(from segments: [TranscriptSegment]) -> [PlaybackSegmentSpan] {
        var spans = segments.map { PlaybackSegmentSpan(id: $0.id, startTime: $0.startTime, endTime: $0.endTime) }
        // Binary search requires ordering by start time; transcripts are normally already ordered.
        if !isSortedByStart(spans) {
            spans.sort { $0.startTime < $1.startTime }
        }
        return spans
    }

    static func isSortedByStart(_ spans: [PlaybackSegmentSpan]) -> Bool {
        guard spans.count > 1 else { return true }
        for i in 1..<spans.count where spans[i].startTime < spans[i - 1].startTime { return false }
        return true
    }

    /// Index of the last span whose `startTime <= time` (upper-bound binary search), or nil if none.
    static func lastIndexStarted(at time: Double, in spans: [PlaybackSegmentSpan]) -> Int? {
        var low = 0
        var high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].startTime <= time {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low == 0 ? nil : low - 1
    }

    /// Returns the active span index for `time`, or nil when the playhead is in a gap / outside all segments.
    /// Semantics mirror the previous linear check: a segment is active when
    /// `startTime <= time <= endTime + trailingGrace`. When segments overlap, the latest-starting one wins.
    public static func activeIndex(at time: Double, in spans: [PlaybackSegmentSpan]) -> Int? {
        guard let candidate = lastIndexStarted(at: time, in: spans) else { return nil }
        if time <= spans[candidate].endTime + trailingGrace {
            return candidate
        }
        // The latest started segment already ended; an earlier, longer segment may still cover `time`.
        // Only scan backwards while earlier segments could still reach `time` (bounded for normal transcripts).
        var i = candidate - 1
        var steps = 0
        while i >= 0 && steps < 8 {
            if time <= spans[i].endTime + trailingGrace { return i }
            i -= 1
            steps += 1
        }
        return nil
    }

    public static func activeSegmentID(at time: Double, in spans: [PlaybackSegmentSpan]) -> UUID? {
        activeIndex(at: time, in: spans).map { spans[$0].id }
    }
}

/// Holds a player created off the main thread until it is handed to the main actor.
private final class PreparedAudioPlayer: @unchecked Sendable {
    let player: AVAudioPlayer?
    init(player: AVAudioPlayer?) { self.player = player }
}

@MainActor
@Observable
public final class AudioPlaybackService: NSObject, AVAudioPlayerDelegate {
    public private(set) var isPlaying = false
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    /// True while the audio file is being opened on a background queue.
    public private(set) var isPreparing = false
    /// ID of the segment currently under the playhead while playing; nil when paused/stopped or in a gap.
    /// Only changes when playback crosses a segment boundary, so observers are not refreshed on every tick.
    public private(set) var activeSegmentID: UUID?
    public var playbackRate: Float = 1.0 {
        didSet {
            player?.rate = playbackRate
        }
    }

    /// UI refresh interval for `currentTime` (10 Hz). The transcript list does not observe `currentTime`.
    public static let tickInterval: TimeInterval = 0.1

    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var spans: [PlaybackSegmentSpan] = []
    private var loadGeneration = 0

    public override init() {
        super.init()
    }

    /// Supplies the segment timeline used to compute `activeSegmentID`.
    public func setSegments(_ segments: [TranscriptSegment]) {
        spans = PlaybackSegmentLookup.spans(from: segments)
        refreshActiveSegment()
    }

    /// Opens the audio file off the main thread so pushing the detail view never blocks on file I/O / decoding setup.
    public func load(url: URL) {
        stop()
        loadGeneration += 1
        let generation = loadGeneration
        isPreparing = true
        Task.detached(priority: .userInitiated) { [weak self] in
            let prepared = Self.preparePlayer(url: url)
            await self?.finishLoading(prepared, generation: generation)
        }
    }

    private nonisolated static func preparePlayer(url: URL) -> PreparedAudioPlayer {
        do {
            // Opening a saved transcript must not disable the microphone during a recording.
            if !AudioCaptureService.isAnyRecordingActive {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            }
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.enableRate = true
            p.prepareToPlay()
            return PreparedAudioPlayer(player: p)
        } catch {
            return PreparedAudioPlayer(player: nil)
        }
    }

    private func finishLoading(_ prepared: PreparedAudioPlayer, generation: Int) {
        guard generation == loadGeneration else { return }
        isPreparing = false
        guard let p = prepared.player else {
            player = nil
            duration = 0
            currentTime = 0
            refreshActiveSegment()
            return
        }
        p.rate = playbackRate
        p.delegate = self
        player = p
        duration = p.duration
        currentTime = 0
        refreshActiveSegment()
    }

    public func togglePlayPause() {
        guard let p = player else { return }
        if p.isPlaying {
            p.pause()
            setPlaying(false)
            stopTimer()
            currentTime = p.currentTime
        } else {
            p.rate = playbackRate
            p.play()
            setPlaying(true)
            startTimer()
        }
        refreshActiveSegment()
    }

    public func seek(to time: Double, autoPlay: Bool = true) {
        guard let p = player else { return }
        let clamped = max(0, min(p.duration, time))
        p.currentTime = clamped
        currentTime = clamped
        if autoPlay && !p.isPlaying {
            p.rate = playbackRate
            p.play()
            setPlaying(true)
            startTimer()
        }
        refreshActiveSegment()
    }

    public func stop() {
        loadGeneration += 1
        isPreparing = false
        stopTimer()
        player?.stop()
        player = nil
        setPlaying(false)
        currentTime = 0
        duration = 0
        refreshActiveSegment()
    }

    private func setPlaying(_ value: Bool) {
        if isPlaying != value { isPlaying = value }
    }

    private func refreshActiveSegment() {
        let next: UUID? = isPlaying ? PlaybackSegmentLookup.activeSegmentID(at: currentTime, in: spans) : nil
        if activeSegmentID != next { activeSegmentID = next }
    }

    private func tick() {
        guard let p = player else { return }
        let time = p.currentTime
        if currentTime != time { currentTime = time }
        setPlaying(p.isPlaying)
        refreshActiveSegment()
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.tick()
            }
        }
        t.tolerance = Self.tickInterval / 4
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.setPlaying(false)
            self.currentTime = 0
            self.stopTimer()
            self.refreshActiveSegment()
        }
    }
}
