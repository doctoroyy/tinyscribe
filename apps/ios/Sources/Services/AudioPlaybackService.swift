import AVFoundation
import Foundation
import Observation

@MainActor
@Observable
public final class AudioPlaybackService: NSObject, AVAudioPlayerDelegate {
    public private(set) var isPlaying = false
    public private(set) var currentTime: Double = 0
    public private(set) var duration: Double = 0
    public var playbackRate: Float = 1.0 {
        didSet {
            player?.rate = playbackRate
        }
    }

    private var player: AVAudioPlayer?
    private var timer: Timer?

    public override init() {
        super.init()
    }

    public func load(url: URL) {
        stop()
        do {
            // Opening a saved transcript must not disable the microphone during a recording.
            if !AudioCaptureService.isAnyRecordingActive {
                try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            }
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.enableRate = true
            p.rate = playbackRate
            p.delegate = self
            p.prepareToPlay()
            self.player = p
            self.duration = p.duration
            self.currentTime = 0
        } catch {
            self.player = nil
            self.duration = 0
            self.currentTime = 0
        }
    }

    public func togglePlayPause() {
        guard let p = player else { return }
        if p.isPlaying {
            p.pause()
            isPlaying = false
            stopTimer()
        } else {
            p.rate = playbackRate
            p.play()
            isPlaying = true
            startTimer()
        }
    }

    public func seek(to time: Double, autoPlay: Bool = true) {
        guard let p = player else { return }
        let clamped = max(0, min(p.duration, time))
        p.currentTime = clamped
        currentTime = clamped
        if autoPlay && !p.isPlaying {
            p.rate = playbackRate
            p.play()
            isPlaying = true
            startTimer()
        }
    }

    public func stop() {
        stopTimer()
        player?.stop()
        isPlaying = false
        currentTime = 0
    }

    private func startTimer() {
        stopTimer()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let p = self.player else { return }
                self.currentTime = p.currentTime
                self.isPlaying = p.isPlaying
            }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.isPlaying = false
            self?.currentTime = 0
            self?.stopTimer()
        }
    }
}
