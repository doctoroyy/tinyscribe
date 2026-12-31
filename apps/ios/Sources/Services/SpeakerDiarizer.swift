import Accelerate
import AVFoundation
import Foundation

public enum SpeakerDiarizationError: LocalizedError {
    case noSpeech
    case decodingFailed(String)

    public var errorDescription: String? {
        switch self {
        case .noSpeech: return "没有可用于区分说话人的语音内容。"
        case .decodingFailed(let message): return "读取音频失败：\(message)"
        }
    }
}

public struct TranscriptSpeaker: Identifiable, Hashable, Sendable {
    public let id: String
    public var label: String
    public var segmentCount: Int
}

public extension TranscriptRecord {
    var speakers: [TranscriptSpeaker] {
        var result: [TranscriptSpeaker] = []
        for segment in segments {
            guard let id = segment.speakerID else { continue }
            if let index = result.firstIndex(where: { $0.id == id }) {
                result[index].segmentCount += 1
            } else {
                result.append(TranscriptSpeaker(id: id, label: segment.speakerLabel ?? id, segmentCount: 1))
            }
        }
        return result
    }

    @discardableResult
    public mutating func renameSpeaker(id: String, to newName: String) -> Bool {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let old = segments.first(where: { $0.speakerID == id })?.speakerLabel else { return false }
        for i in segments.indices where segments[i].speakerID == id {
            segments[i].speakerLabel = name
        }
        // Keep speaker prefixes already present in derived text consistent.
        if correctedText != nil {
            correctedText = correctedText?.replacingOccurrences(of: old + "：", with: name + "：")
        }
        if let summary = summaryText {
            let pattern = NSRegularExpression.escapedPattern(for: old) + "(?![0-9])"
            if let regex = try? NSRegularExpression(pattern: pattern) {
                summaryText = regex.stringByReplacingMatches(
                    in: summary,
                    range: NSRange(location: 0, length: (summary as NSString).length),
                    withTemplate: NSRegularExpression.escapedTemplate(for: name)
                )
            }
        }
        updatedAt = Date()
        return true
    }

    /// Builds a context-bounded summary input without unnecessarily duplicating long transcripts.
    public var summaryInput: String {
        let base = hasCorrection ? (correctedText ?? fullText) : fullText
        guard !speakers.isEmpty else { return base }
        guard hasCorrection else { return speakerTranscript }
        let labeled = speakerTranscript
        let separator = "\n\n以下是带说话人标记的原始转写，请在摘要和待办中保留对应说话人：\n"
        if base.count + separator.count + labeled.count <= 2200 {
            return base + separator + labeled
        }
        let names = speakers.map(\.label).joined(separator: "、")
        return "参与者：" + names + "\n" + labeled
    }

    public mutating func clearSpeakers() {
        for i in segments.indices {
            segments[i].speakerID = nil
            segments[i].speakerLabel = nil
        }
    }

    /// Speaker-labelled transcript used by exports and speaker-aware summarization.
    public var speakerTranscript: String {
        segments.map { segment in
            if let label = segment.speakerLabel, !label.isEmpty {
                return "\(label)：\(segment.text)"
            }
            return segment.text
        }.joined(separator: "\n")
    }
}

public enum SpeakerDiarizer {
    public static let sampleRate: Double = 16_000

    public static func diarize(url: URL, segments input: [TranscriptSegment]) async throws -> [TranscriptSegment] {
        let worker = Task.detached(priority: .userInitiated) { () -> [TranscriptSegment] in
            try await analyzeFile(url: url, segments: input)
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    public static func diarize(samples: [Float], segments: [TranscriptSegment]) throws -> [TranscriptSegment] {
        guard !segments.isEmpty else { throw SpeakerDiarizationError.noSpeech }
        let accumulator = Accumulator(segments: segments)
        accumulator.append(samples)
        accumulator.finish()
        try Task.checkCancellation()
        return try apply(features: accumulator.features(), to: segments)
    }

    private static func analyzeFile(url: URL, segments: [TranscriptSegment]) async throws -> [TranscriptSegment] {
        guard !segments.isEmpty else { throw SpeakerDiarizationError.noSpeech }
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        guard let track = tracks.first else {
            throw SpeakerDiarizationError.decodingFailed("文件中没有音轨")
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        guard reader.canAdd(output) else {
            throw SpeakerDiarizationError.decodingFailed("无法解码音频")
        }
        reader.add(output)
        guard reader.startReading() else {
            throw SpeakerDiarizationError.decodingFailed(reader.error?.localizedDescription ?? "无法开始读取")
        }
        let accumulator = Accumulator(segments: segments)
        while reader.status == .reading {
            if Task.isCancelled {
                reader.cancelReading()
                throw CancellationError()
            }
            let hasMore: Bool = autoreleasepool {
                guard let buffer = output.copyNextSampleBuffer() else { return false }
                guard let block = CMSampleBufferGetDataBuffer(buffer) else { return true }
                let length = CMBlockBufferGetDataLength(block)
                let count = length / MemoryLayout<Float>.size
                if count > 0 {
                    var chunk = [Float](repeating: 0, count: count)
                    chunk.withUnsafeMutableBytes { dst in
                        if let base = dst.baseAddress {
                            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base)
                        }
                    }
                    accumulator.append(chunk)
                }
                return true
            }
            if !hasMore { break }
        }
        if reader.status == .failed {
            throw SpeakerDiarizationError.decodingFailed(reader.error?.localizedDescription ?? "读取中断")
        }
        try Task.checkCancellation()
        accumulator.finish()
        return try apply(features: accumulator.features(), to: segments)
    }

    public static func cosineSimilarity(_ a: [Float], _ b: [Float]) -> Float {
        guard !a.isEmpty, a.count == b.count else { return 0 }
        var dot: Float = 0
        var aa: Float = 0
        var bb: Float = 0
        vDSP_dotpr(a, 1, b, 1, &dot, vDSP_Length(a.count))
        vDSP_dotpr(a, 1, a, 1, &aa, vDSP_Length(a.count))
        vDSP_dotpr(b, 1, b, 1, &bb, vDSP_Length(b.count))
        guard aa > 0, bb > 0 else { return 0 }
        return dot / sqrt(aa * bb)
    }

    /// Sequential cosine clustering followed by centroid refinement.
    public static func cluster(_ features: [[Float]], threshold: Float = 0.92, maxSpeakers: Int = 8) -> [Int] {
        guard !features.isEmpty else { return [] }
        var centroids: [[Float]] = []
        var counts: [Int] = []
        var assignments = [Int](repeating: 0, count: features.count)

        for (index, feature) in features.enumerated() {
            var best = -1
            var bestSimilarity = -Float.greatestFiniteMagnitude
            for (c, centroid) in centroids.enumerated() {
                let similarity = cosineSimilarity(feature, centroid)
                if similarity > bestSimilarity {
                    bestSimilarity = similarity
                    best = c
                }
            }
            if best < 0 || (bestSimilarity < threshold && centroids.count < max(1, maxSpeakers)) {
                centroids.append(feature)
                counts.append(1)
                assignments[index] = centroids.count - 1
            } else {
                assignments[index] = best
                let count = Float(counts[best])
                for j in feature.indices {
                    centroids[best][j] = (centroids[best][j] * count + feature[j]) / (count + 1)
                }
                counts[best] += 1
            }
        }

        for _ in 0..<4 {
            for index in features.indices {
                var best = assignments[index]
                var bestSimilarity = cosineSimilarity(features[index], centroids[best])
                for c in centroids.indices {
                    let similarity = cosineSimilarity(features[index], centroids[c])
                    if similarity > bestSimilarity {
                        best = c
                        bestSimilarity = similarity
                    }
                }
                assignments[index] = best
            }
            var sums = centroids.map { [Float](repeating: 0, count: $0.count) }
            var sizes = [Int](repeating: 0, count: centroids.count)
            for index in features.indices {
                let c = assignments[index]
                sizes[c] += 1
                for j in features[index].indices { sums[c][j] += features[index][j] }
            }
            for c in centroids.indices where sizes[c] > 0 {
                for j in sums[c].indices { centroids[c][j] = sums[c][j] / Float(sizes[c]) }
            }
        }

        var order: [Int: Int] = [:]
        return assignments.map { c in
            if let existing = order[c] { return existing }
            let next = order.count
            order[c] = next
            return next
        }
    }

    private static func apply(features: [[Float]?], to segments: [TranscriptSegment]) throws -> [TranscriptSegment] {
        let active = features.indices.filter { features[$0] != nil }
        guard !active.isEmpty else { throw SpeakerDiarizationError.noSpeech }
        let labels = cluster(active.map { features[$0]! })
        var result = segments
        var mapping: [Int: Int] = [:]
        for (offset, index) in active.enumerated() { mapping[index] = labels[offset] }
        var previous = labels[0]
        for index in result.indices {
            let speaker = mapping[index] ?? previous
            result[index].speakerID = "speaker-\(speaker + 1)"
            result[index].speakerLabel = "说话人 \(speaker + 1)"
            previous = speaker
        }
        return result
    }

    public static func extractFeatures(samples: [Float]) -> [Float]? {
        let segment = TranscriptSegment(startTime: 0, endTime: Double(samples.count) / sampleRate, text: "", words: [])
        let accumulator = Accumulator(segments: [segment])
        accumulator.append(samples)
        accumulator.finish()
        return accumulator.features()[0]
    }

    private final class Accumulator {
        let frameSize = 512
        let melCount = 24
        let coefficientCount = 12
        let segments: [TranscriptSegment]
        let setup: FFTSetup?
        var window: [Float]
        var filters: [[Float]]
        var dct: [[Float]]
        var pending: [Float] = []
        var consumedFrames = 0
        var cursor = 0
        var sums: [[Float]]
        var counts: [Int]
        let order: [Int]

        init(segments: [TranscriptSegment]) {
            self.segments = segments
            self.setup = vDSP_create_fftsetup(9, FFTRadix(kFFTRadix2))
            var w = [Float](repeating: 0, count: 512)
            vDSP_hann_window(&w, vDSP_Length(512), Int32(vDSP_HANN_NORM))
            window = w

            func mel(_ hz: Double) -> Double { 2595 * log10(1 + hz / 700) }
            func hz(_ m: Double) -> Double { 700 * (pow(10, m / 2595) - 1) }
            let low = mel(80)
            let high = mel(7600)
            let points = (0...25).map { hz(low + (high - low) * Double($0) / 25) }
            var bank = [[Float]](repeating: [Float](repeating: 0, count: 256), count: 24)
            for m in 0..<24 {
                for k in 1..<256 {
                    let f = Double(k) * 16_000 / 512
                    if f >= points[m] && f <= points[m + 1] {
                        bank[m][k] = Float((f - points[m]) / (points[m + 1] - points[m]))
                    } else if f > points[m + 1] && f <= points[m + 2] {
                        bank[m][k] = Float((points[m + 2] - f) / (points[m + 2] - points[m + 1]))
                    }
                }
            }
            filters = bank
            dct = (1...12).map { c in
                (0..<24).map { m in Float(cos(Double.pi * Double(c) * (Double(m) + 0.5) / 24)) }
            }
            sums = [[Float]](repeating: [Float](repeating: 0, count: 15), count: segments.count)
            counts = [Int](repeating: 0, count: segments.count)
            order = segments.indices.sorted { segments[$0].startTime < segments[$1].startTime }
        }

        deinit {
            if let setup { vDSP_destroy_fftsetup(setup) }
        }

        func append(_ samples: [Float]) {
            pending.append(contentsOf: samples)
            var offset = 0
            while pending.count - offset >= frameSize {
                process(Array(pending[offset..<(offset + frameSize)]))
                offset += frameSize
            }
            if offset > 0 { pending.removeFirst(offset) }
        }

        func finish() {
            if pending.count >= 128 {
                var frame = pending
                frame.append(contentsOf: [Float](repeating: 0, count: frameSize - frame.count))
                process(frame)
            }
            pending.removeAll()
        }

        func features() -> [[Float]?] {
            sums.indices.map { i in
                guard counts[i] > 0 else { return nil }
                var value = sums[i]
                var scale = 1 / Float(counts[i])
                vDSP_vsmul(sums[i], 1, &scale, &value, 1, vDSP_Length(value.count))
                return value
            }
        }

        private func process(_ frame: [Float]) {
            let time = (Double(consumedFrames) + 0.5) * Double(frameSize) / SpeakerDiarizer.sampleRate
            consumedFrames += 1
            while cursor < order.count && segments[order[cursor]].endTime < time {
                // Keep the final frame of each segment if rounding places its midpoint just outside.
                if time - segments[order[cursor]].endTime <= 0.016 { break }
                cursor += 1
            }
            guard cursor < order.count else { return }
            let index = order[cursor]
            let segment = segments[index]
            guard time >= segment.startTime - 0.016, time <= segment.endTime + 0.016 else { return }

            var energy: Float = 0
            vDSP_svesq(frame, 1, &energy, vDSP_Length(frameSize))
            let rms = sqrt(energy / Float(frameSize))
            guard rms > 0.003, let setup else { return }

            var windowed = [Float](repeating: 0, count: frameSize)
            vDSP_vmul(frame, 1, window, 1, &windowed, 1, vDSP_Length(frameSize))
            let half = frameSize / 2
            var real = [Float](repeating: 0, count: half)
            var imag = [Float](repeating: 0, count: half)
            var power = [Float](repeating: 0, count: half)

            real.withUnsafeMutableBufferPointer { rp in
                imag.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    windowed.withUnsafeBufferPointer { wp in
                        wp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { cp in
                            vDSP_ctoz(cp, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, 9, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                    power[0] = 0
                }
            }

            var totalPower: Float = 0
            vDSP_sve(power, 1, &totalPower, vDSP_Length(half))
            guard totalPower > 0 else { return }
            var weighted: Float = 0
            for k in 1..<half { weighted += Float(k) * power[k] }
            let centroid = weighted / totalPower / Float(half)

            var logMel = [Float](repeating: 0, count: melCount)
            for m in 0..<melCount {
                var value: Float = 0
                vDSP_dotpr(power, 1, filters[m], 1, &value, vDSP_Length(half))
                logMel[m] = log(value / totalPower + 0.00001)
            }

            var vector = [Float](repeating: 0, count: 15)
            for c in 0..<coefficientCount {
                var value: Float = 0
                vDSP_dotpr(logMel, 1, dct[c], 1, &value, vDSP_Length(melCount))
                vector[c] = value / 12
            }

            // Normalized autocorrelation estimates the fundamental voice frequency (70–400 Hz).
            var bestCorrelation: Float = 0
            var bestLag = 0
            frame.withUnsafeBufferPointer { ptr in
                guard let base = ptr.baseAddress else { return }
                for lag in 40...228 {
                    var correlation: Float = 0
                    let count = frameSize - lag
                    vDSP_dotpr(base, 1, base + lag, 1, &correlation, vDSP_Length(count))
                    correlation /= max(energy * Float(count) / Float(frameSize), 0.000001)
                    if correlation > bestCorrelation {
                        bestCorrelation = correlation
                        bestLag = lag
                    }
                }
            }
            var pitch: Float = 0
            if bestLag > 0 && bestCorrelation > 0.3 {
                let frequency = Float(SpeakerDiarizer.sampleRate) / Float(bestLag)
                pitch = (log2(frequency / 70)) / log2(Float(400) / 70)
            }

            vector[12] = centroid * 3
            vector[13] = pitch * 3
            // Positive anchor stabilizes cosine similarity; loudness contributes only slightly.
            vector[14] = 0.6 + min(0.15, max(0, (20 * log10(rms) + 50) / 400))

            for j in vector.indices { sums[index][j] += vector[j] }
            counts[index] += 1
        }
    }
}
