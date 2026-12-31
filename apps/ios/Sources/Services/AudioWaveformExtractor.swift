import AVFoundation
import CryptoKit
import Foundation

/// 真实音频波形提取：AVAssetReader 解码为 16 kHz 单声道 Float32 PCM，
/// 按峰值 + RMS 分桶并归一化到 0...1。任何失败都优雅降级为空数组。
enum AudioWaveformExtractor {
    static let cacheResolution = 160
    static let targetSampleRate: Double = 16_000
    /// 中间窗口长度（采样数）：0.05 s @ 16 kHz。结束后再合并到目标桶数，
    /// 因此时长估算误差或短音频都不会导致桶错位。
    static let windowSize = 800

    struct WindowStats: Equatable {
        var peak: Float = 0
        var sumSq: Float = 0
        var count: Int = 0

        mutating func add(_ sample: Float) {
            let s = sample.isFinite ? sample : 0
            let a = abs(s)
            if a > peak { peak = a }
            sumSq += s * s
            count += 1
        }

        mutating func merge(_ other: WindowStats) {
            peak = max(peak, other.peak)
            sumSq += other.sumSq
            count += other.count
        }
    }

    // MARK: - Public loading API (memory + disk cache)

    /// 返回缓存或新提取的波形（最多 160 个 0...1 采样点）。无音频 / 损坏文件返回 []。
    static func waveform(for url: URL) async -> [Float] {
        await AudioWaveformStore.shared.waveform(for: url)
    }

    /// 删除某文件对应的缓存（删除记录时调用）。
    static func removeCache(for url: URL) async {
        await AudioWaveformStore.shared.remove(for: url)
    }

    // MARK: - Extraction

    /// 同步解码提取。请在后台线程调用；失败返回 []。
    static func extract(url: URL, buckets: Int = cacheResolution) -> [Float] {
        guard buckets > 0 else { return [] }
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }

        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return [] }
        guard let reader = try? AVAssetReader(asset: asset) else { return [] }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1,
            AVSampleRateKey: targetSampleRate,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return [] }
        reader.add(output)
        guard reader.startReading() else { return [] }

        var windows: [WindowStats] = []
        var current = WindowStats()
        var buffer = [Float](repeating: 0, count: 4096)

        while let sbuf = output.copyNextSampleBuffer() {
            if Task.isCancelled {
                reader.cancelReading()
                return []
            }
            guard let block = CMSampleBufferGetDataBuffer(sbuf) else { continue }
            let length = CMBlockBufferGetDataLength(block)
            let n = length / MemoryLayout<Float>.size
            if n == 0 { continue }
            if buffer.count < n { buffer = [Float](repeating: 0, count: n) }
            let status = buffer.withUnsafeMutableBytes { ptr -> OSStatus in
                guard let base = ptr.baseAddress else { return -1 }
                return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size, destination: base)
            }
            guard status == kCMBlockBufferNoErr else { continue }

            for i in 0..<n {
                current.add(buffer[i])
                if current.count >= windowSize {
                    windows.append(current)
                    current = WindowStats()
                }
            }
        }
        if current.count > 0 { windows.append(current) }

        if reader.status == .failed { return [] }
        guard !windows.isEmpty else { return [] }
        return bucketize(windows: windows, buckets: buckets)
    }

    // MARK: - Pure PCM helpers (unit-testable)

    /// 直接从 PCM 采样计算波形（用于测试与内存中的音频）。
    static func waveform(fromPCM pcm: [Float], buckets: Int = cacheResolution, windowSize: Int = AudioWaveformExtractor.windowSize) -> [Float] {
        guard !pcm.isEmpty, buckets > 0 else { return [] }
        let size = max(1, windowSize)
        var windows: [WindowStats] = []
        windows.reserveCapacity(pcm.count / size + 1)
        var current = WindowStats()
        for s in pcm {
            current.add(s)
            if current.count >= size {
                windows.append(current)
                current = WindowStats()
            }
        }
        if current.count > 0 { windows.append(current) }
        return bucketize(windows: windows, buckets: buckets)
    }

    /// 把中间窗口合并为 `buckets` 个桶：峰值为主、RMS 为辅，再归一化。
    static func bucketize(windows: [WindowStats], buckets: Int) -> [Float] {
        guard !windows.isEmpty, buckets > 0 else { return [] }
        var merged = [WindowStats](repeating: WindowStats(), count: buckets)
        let w = windows.count
        for (i, win) in windows.enumerated() {
            // 窗口数少于桶数时，一个窗口会覆盖多个桶，保证短音频也铺满整条波形。
            let lo = min(buckets - 1, i * buckets / w)
            let hi = max(lo + 1, min(buckets, (i + 1) * buckets / w))
            for b in lo..<hi {
                merged[b].merge(win)
            }
        }
        var values = merged.map { m -> Float in
            let rms = m.count > 0 ? sqrt(m.sumSq / Float(m.count)) : 0
            return 0.6 * m.peak + 0.4 * rms * 2.2
        }
        return normalize(values)
    }

    /// 以 95 分位为参考归一化，避免单个爆音压扁其余波形；gamma 0.75 提升小音量细节；最低 0.06。
    static func normalize(_ values: [Float]) -> [Float] {
        guard !values.isEmpty else { return [] }
        let sorted = values.map { $0.isFinite ? max(0, $0) : 0 }.sorted()
        let ref = max(sorted[Int(Double(sorted.count - 1) * 0.95)], 0.0001)
        return sorted.count == values.count ? values.map { v in
            let safe = v.isFinite ? max(0, v) : 0
            let x = min(1, safe / ref)
            return min(1, max(0.06, pow(x, 0.75)))
        } : []
    }

    // MARK: - Cache key

    /// 缓存键 = 版本 + 完整路径 + 文件大小 + 修改时间（毫秒）。文件被替换后自动失效。
    static func cacheKey(path: String, size: Int64, modificationTime: TimeInterval) -> String {
        let raw = "v1|\(path)|\(size)|\(Int64((modificationTime * 1000).rounded()))"
        return SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    static func cacheKey(for url: URL) -> String {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return cacheKey(path: url.standardizedFileURL.path, size: size, modificationTime: mtime)
    }
}

/// 内存 + 磁盘两级缓存，合并同一文件的并发请求。
actor AudioWaveformStore {
    static let shared = AudioWaveformStore()

    private let memory = NSCache<NSString, NSArray>()
    private var inFlight: [String: Task<[Float], Never>] = [:]
    private let directory: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Waveforms", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.directory = base
        memory.countLimit = 512
    }

    func waveform(for url: URL) async -> [Float] {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let k = AudioWaveformExtractor.cacheKey(for: url)
        if let cached = memory.object(forKey: k as NSString) as? [NSNumber] {
            return cached.map(\.floatValue)
        }
        let file = directory.appendingPathComponent(k).appendingPathExtension("wf")
        if let data = try? Data(contentsOf: file), data.count % 4 == 0, !data.isEmpty {
            let values = data.withUnsafeBytes { raw -> [Float] in
                (0..<(data.count / 4)).map { i in raw.loadUnaligned(fromByteOffset: i * 4, as: Float.self) }
            }
            remember(values, key: k)
            return values
        }
        if let task = inFlight[k] { return await task.value }

        let task = Task.detached(priority: .utility) { AudioWaveformExtractor.extract(url: url) }
        inFlight[k] = task
        let values = await task.value
        inFlight[k] = nil
        // 失败结果不落盘，下次可重试。
        if !values.isEmpty {
            values.withUnsafeBytes { try? Data($0).write(to: file, options: .atomic) }
            remember(values, key: k)
        }
        return values
    }

    func remove(for url: URL) {
        let k = AudioWaveformExtractor.cacheKey(for: url)
        memory.removeObject(forKey: k as NSString)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(k).appendingPathExtension("wf"))
    }

    private func remember(_ values: [Float], key: String) {
        memory.setObject(values.map { NSNumber(value: $0) } as NSArray, forKey: key as NSString)
    }
}
