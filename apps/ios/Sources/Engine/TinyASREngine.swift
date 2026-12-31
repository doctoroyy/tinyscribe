import Foundation
import CTinyASR

public struct ContextBiasing: Sendable, Equatable {
    public var title: String
    public var description: String
    public var caption: String
    public var score: Float

    public init(title: String = "", description: String = "", caption: String = "", score: Float = 1.5) {
        self.title = title
        self.description = description
        self.caption = caption
        self.score = score
    }

    public var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct LiveTranscriptionUpdate: Sendable {
    public let committedWords: [TimedWord]
    public let partialWords: [TimedWord]
    public let endOfUtterance: Bool

    public var combinedText: String {
        WordAssembler.assembleText(from: committedWords + partialWords)
    }
}

public enum TinyASRError: LocalizedError {
    case modelNotLoaded
    case loadFailed(String)
    case sessionFailed(String)
    case fileTranscriptionFailed(String)

    public var errorDescription: String? {
        switch self {
        case .modelNotLoaded: return "尚未加载语音识别模型，请先在「模型」页下载并选择模型。"
        case .loadFailed(let msg): return "模型加载失败：\(msg)"
        case .sessionFailed(let msg): return "实时识别会话启动失败：\(msg)"
        case .fileTranscriptionFailed(let msg): return "文件转录失败：\(msg)"
        }
    }
}

private struct RawWord: Decodable {
    let text: String
    let start: Double
    let end: Double
    let join: Bool?

    func toTimedWord() -> TimedWord {
        TimedWord(text: text, start: start, end: end, join: join ?? false)
    }
}

private struct RawLiveEvent: Decodable {
    let type: String
    let words: [RawWord]?
    let open: [RawWord]?
    let tail: [RawWord]?
    let at: Double?
    let p: Double?
}

public actor TinyASREngine {
    public static var libraryVersion: UInt32 {
        tinyasr_version()
    }

    private var modelPtr: OpaquePointer?
    private var loadedModelPath: String?
    private var loadedParaPath: String?
    private var lidPtr: OpaquePointer?
    private var sessionPtr: OpaquePointer?

    private var committedWords: [TimedWord] = []
    private var partialWords: [TimedWord] = []

    public init() {}

    deinit {
        if let s = sessionPtr { tinyasr_session_free(s) }
        if let m = modelPtr { tinyasr_free(m) }
        if let l = lidPtr { tinylid_free(l) }
    }

    public func unload() {
        if let s = sessionPtr {
            tinyasr_session_free(s)
            sessionPtr = nil
        }
        if let m = modelPtr {
            tinyasr_free(m)
            modelPtr = nil
        }
        loadedModelPath = nil
        loadedParaPath = nil
        committedWords.removeAll()
        partialWords.removeAll()
    }

    public func loadModel(asrURL: URL, vadURL: URL, paraURL: URL? = nil) throws {
        let paraPath = paraURL?.path
        if loadedModelPath == asrURL.path && loadedParaPath == paraPath && modelPtr != nil {
            return
        }

        unload()

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let ptr = tinyasr_load_file(asrURL.path, vadURL.path, &errBuf, errBuf.count) else {
            let msg = String(cString: errBuf)
            throw TinyASRError.loadFailed(msg.isEmpty ? "无法解析模型文件" : msg)
        }

        let threads = UInt32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount)))
        tinyasr_set_threads(ptr, threads)

        if let paraURL, FileManager.default.fileExists(atPath: paraURL.path) {
            var paraErr = [CChar](repeating: 0, count: 256)
            _ = tinyasr_set_para_file(ptr, paraURL.path, &paraErr, paraErr.count)
        }

        self.modelPtr = ptr
        self.loadedModelPath = asrURL.path
        self.loadedParaPath = paraPath
    }

    public func availableLanguagesInLoadedModel() -> [String] {
        guard let m = modelPtr else { return [] }
        let count = tinyasr_lang_count(m)
        var langs: [String] = []
        for i in 0..<count {
            if let cStr = tinyasr_lang(m, i) {
                langs.append(String(cString: cStr))
            }
        }
        return langs
    }

    public func loadLanguageID(lidURL: URL, vadURL: URL?) throws {
        if lidPtr != nil { return }
        let lidData = try Data(contentsOf: lidURL)
        let ptr: OpaquePointer? = lidData.withUnsafeBytes { raw in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return nil }
            return tinylid_load(base, lidData.count)
        }
        guard let validPtr = ptr else {
            throw TinyASRError.loadFailed("无法加载语种识别模型 tinylid.bin")
        }
        let threads = UInt32(max(1, min(4, ProcessInfo.processInfo.activeProcessorCount)))
        tinylid_set_threads(validPtr, threads)

        if let vadURL, let vadData = try? Data(contentsOf: vadURL) {
            _ = vadData.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return Int32(-1) }
                return tinylid_set_vad(validPtr, base, vadData.count)
            }
        }
        self.lidPtr = validPtr
    }

    public func detectLanguage(pcm16k: [Float], candidates: [String]) -> (language: String, probability: Float)? {
        guard let lid = lidPtr, !pcm16k.isEmpty else { return nil }
        let maxSamples = min(pcm16k.count, 16_000 * 60)
        let candStr = candidates.joined(separator: ",")
        var langOut = [CChar](repeating: 0, count: 64)
        var prob: Float = 0

        let status: Int32 = pcm16k.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return -1 }
            return candStr.withCString { cCand in
                tinylid_detect(lid, base, maxSamples, cCand, &langOut, langOut.count, &prob)
            }
        }
        guard status == 1 else { return nil }
        let detected = String(cString: langOut)
        return detected.isEmpty ? nil : (detected, prob)
    }

    // MARK: - Live Streaming Session

    public func startLiveSession(
        language: String,
        beam: UInt32 = 4,
        lowCPU: Bool = false,
        context: ContextBiasing? = nil
    ) throws {
        guard let m = modelPtr else { throw TinyASRError.modelNotLoaded }
        if let existing = sessionPtr {
            tinyasr_session_free(existing)
            sessionPtr = nil
        }

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let session = language.withCString({ cLang in
            tinyasr_session_new(m, cLang, nil, beam, lowCPU ? 1 : 0, &errBuf, errBuf.count)
        }) else {
            let msg = String(cString: errBuf)
            throw TinyASRError.sessionFailed(msg.isEmpty ? "无法创建识别会话" : msg)
        }

        if let context, !context.isEmpty {
            applySessionContext(session, context: context)
        }

        self.sessionPtr = session
        self.committedWords.removeAll()
        self.partialWords.removeAll()
    }

    public func pushAudioChunk(_ samples: [Float]) -> LiveTranscriptionUpdate {
        guard let session = sessionPtr, !samples.isEmpty else {
            return LiveTranscriptionUpdate(committedWords: committedWords, partialWords: partialWords, endOfUtterance: false)
        }

        let jsonStr: String? = samples.withUnsafeBufferPointer { buf in
            guard let base = buf.baseAddress else { return nil }
            guard let cStr = tinyasr_session_push(session, base, buf.count) else { return nil }
            return String(cString: cStr)
        }

        let eou = processLiveEvents(json: jsonStr)
        return LiveTranscriptionUpdate(committedWords: committedWords, partialWords: partialWords, endOfUtterance: eou)
    }

    public func finishLiveSession() -> [TimedWord] {
        guard let session = sessionPtr else { return committedWords }
        if let cStr = tinyasr_session_finish(session) {
            _ = processLiveEvents(json: String(cString: cStr))
        }
        tinyasr_session_free(session)
        sessionPtr = nil
        partialWords.removeAll()
        return committedWords
    }

    private func processLiveEvents(json: String?) -> Bool {
        guard let json, let data = json.data(using: .utf8),
              let events = try? JSONDecoder().decode([RawLiveEvent].self, from: data) else {
            return false
        }
        var sawEOU = false
        for event in events {
            switch event.type {
            case "commit":
                if let words = event.words {
                    committedWords.append(contentsOf: words.map { $0.toTimedWord() })
                }
            case "replace":
                if let words = event.words {
                    committedWords = words.map { $0.toTimedWord() }
                }
            case "partial":
                let openW = (event.open ?? []).map { $0.toTimedWord() }
                let tailW = (event.tail ?? []).map { $0.toTimedWord() }
                partialWords = openW + tailW
            case "eou":
                if (event.p ?? 0) > 0.5 { sawEOU = true }
            default:
                break
            }
        }
        return sawEOU
    }

    // MARK: - Offline File Transcription

    public func transcribeFile(
        pcm16k: [Float],
        language: String,
        beam: UInt32 = 4,
        context: ContextBiasing? = nil,
        onProgress: @Sendable (Double, Double) -> Void
    ) throws -> [TimedWord] {
        guard let m = modelPtr else { throw TinyASRError.modelNotLoaded }

        var errBuf = [CChar](repeating: 0, count: 512)
        guard let fileCtx = language.withCString({ cLang in
            tinyasr_file_new(m, cLang, beam, &errBuf, errBuf.count)
        }) else {
            let msg = String(cString: errBuf)
            throw TinyASRError.fileTranscriptionFailed(msg.isEmpty ? "无法初始化文件转录" : msg)
        }
        defer { tinyasr_file_free(fileCtx) }

        if let context, !context.isEmpty {
            applyFileContext(fileCtx, context: context)
        }

        var allWords: [TimedWord] = []
        let chunkSamples = 16_000 * 2 // 2 seconds per push
        var offset = 0

        while offset < pcm16k.count {
            try Task.checkCancellation()
            let end = min(offset + chunkSamples, pcm16k.count)
            let count = end - offset
            pcm16k.withUnsafeBufferPointer { buf in
                guard let base = buf.baseAddress else { return }
                tinyasr_file_push(fileCtx, base.advanced(by: offset), count)
            }
            offset = end

            drainFileWords(fileCtx, into: &allWords)
            let progress = Double(max(0, tinyasr_file_progress(fileCtx)))
            let position = Double(max(0, tinyasr_file_position(fileCtx)))
            onProgress(min(0.95, progress), position)
        }

        tinyasr_file_finish(fileCtx)
        drainFileWords(fileCtx, into: &allWords)
        let finalPos = Double(max(0, tinyasr_file_position(fileCtx)))
        onProgress(1.0, finalPos)
        return allWords
    }

    private func drainFileWords(_ fileCtx: OpaquePointer, into output: inout [TimedWord]) {
        let decoder = JSONDecoder()
        while let cStr = tinyasr_file_next(fileCtx) {
            let json = String(cString: cStr)
            if let data = json.data(using: .utf8),
               let rawWords = try? decoder.decode([RawWord].self, from: data) {
                output.append(contentsOf: rawWords.map { $0.toTimedWord() })
            }
        }
    }

    private func applySessionContext(_ session: OpaquePointer, context: ContextBiasing) {
        context.title.withCString { cTitle in
            context.description.withCString { cDesc in
                context.caption.withCString { cCap in
                    tinyasr_session_set_context(
                        session,
                        context.title.isEmpty ? nil : cTitle,
                        context.description.isEmpty ? nil : cDesc,
                        context.caption.isEmpty ? nil : cCap,
                        context.score
                    )
                }
            }
        }
    }

    private func applyFileContext(_ fileCtx: OpaquePointer, context: ContextBiasing) {
        context.title.withCString { cTitle in
            context.description.withCString { cDesc in
                context.caption.withCString { cCap in
                    tinyasr_file_set_context(
                        fileCtx,
                        context.title.isEmpty ? nil : cTitle,
                        context.description.isEmpty ? nil : cDesc,
                        context.caption.isEmpty ? nil : cCap,
                        context.score
                    )
                }
            }
        }
    }
}

enum ImportLanguageDetector {
    @MainActor
    static func detect<T>(
        load: () async throws -> Void,
        detect: () async -> T?
    ) async throws -> T? {
        try Task.checkCancellation()
        try await load()
        try Task.checkCancellation()
        let result = await detect()
        try Task.checkCancellation()
        return result
    }
}

extension TinyASREngine {
    nonisolated func loadAndDetectLanguage(
        pcm16k: [Float],
        candidates: [String],
        lidURL: URL,
        vadURL: URL?
    ) async throws -> (language: String, probability: Float)? {
        let box = try await ImportLanguageDetector.detect(
            load: { try await self.loadLanguageID(lidURL: lidURL, vadURL: vadURL) },
            detect: { () async -> ImportDetectedLanguage? in
                guard let found = await self.detectLanguage(pcm16k: pcm16k, candidates: candidates) else { return nil }
                return ImportDetectedLanguage(language: found.language, probability: found.probability)
            }
        )
        guard let box else { return nil }
        return (language: box.language, probability: box.probability)
    }
}

struct ImportDetectedLanguage: Sendable {
    let language: String
    let probability: Float
}
