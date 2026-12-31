import Foundation
import llama

public enum LocalLLMError: LocalizedError {
    case modelFileMissing(String)
    case modelLoadFailed(String)
    case contextInitFailed
    case tokenizationFailed
    case decodeFailed(Int32)
    case notLoaded
    case suspendedForBackground

    public var errorDescription: String? {
        switch self {
        case .modelFileMissing(let path):
            return "未找到本地模型文件：\(path)"
        case .modelLoadFailed(let name):
            return "加载本地大模型失败（\(name)），请确认内存充足或重新下载模型。"
        case .contextInitFailed:
            return "初始化大模型推理上下文失败，请尝试关闭其他应用释放内存后重试。"
        case .tokenizationFailed:
            return "文本分词失败。"
        case .decodeFailed(let code):
            return "模型推理中断（错误码 \(code)）。"
        case .notLoaded:
            return "本地大模型尚未加载。"
        case .suspendedForBackground:
            return "已暂停 AI 修正，回到前台后自动继续。"
        }
    }
}

private let llamaBackendOnce: Void = {
    llama_log_set({ _, _, _ in }, nil)
    llama_backend_init()
}()

/// Thread-safe on-device LLM inference actor backed by llama.cpp (Metal on device, CPU on Simulator).
public actor LocalLLMEngine {
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loadedModelPath: String?
    private var loadedContextSize: UInt32 = 0
    private let gate = LLMForegroundGate.shared

    public init() {}

    deinit {
        if let ctx = context {
            llama_free(ctx)
        }
        if let mdl = model {
            llama_model_free(mdl)
        }
    }

    /// Initializes the global llama.cpp backend once. Safe to call from unit tests and app code.
    public nonisolated static func ensureBackendInitialized() {
        _ = llamaBackendOnce
    }

    /// Reports whether llama.cpp was compiled with GPU offload support (Metal on Apple platforms).
    public nonisolated static func supportsGPUOffload() -> Bool {
        ensureBackendInitialized()
        return llama_supports_gpu_offload()
    }

    public var isLoaded: Bool {
        model != nil && context != nil
    }

    public var currentModelPath: String? {
        loadedModelPath
    }

    public func loadModel(at url: URL, contextSize: UInt32 = 3072) throws {
        try gate.perform {
            try loadModelOnForeground(at: url, contextSize: contextSize)
        }
    }

    private func loadModelOnForeground(at url: URL, contextSize: UInt32) throws {
        Self.ensureBackendInitialized()

        let path = url.path
        if loadedModelPath == path, loadedContextSize == contextSize, model != nil, context != nil {
            return
        }

        freeModel()

        guard FileManager.default.fileExists(atPath: path) else {
            throw LocalLLMError.modelFileMissing(url.lastPathComponent)
        }

        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0
        #else
        modelParams.n_gpu_layers = 99
        #endif

        let loadMonitor = LLMLoadMonitor(gate: gate)
        modelParams.progress_callback = { _, userData in
            guard let userData else { return true }
            return Unmanaged<LLMLoadMonitor>.fromOpaque(userData).takeUnretainedValue().shouldContinue()
        }
        modelParams.progress_callback_user_data = Unmanaged.passUnretained(loadMonitor).toOpaque()

        let loaded = withExtendedLifetime(loadMonitor) {
            path.withCString { cPath in
                llama_model_load_from_file(cPath, modelParams)
            }
        }
        guard let loadedModel = loaded else {
            if loadMonitor.aborted || !gate.isAllowed { throw LocalLLMError.suspendedForBackground }
            throw LocalLLMError.modelLoadFailed(url.lastPathComponent)
        }

        if !gate.isAllowed {
            llama_model_free(loadedModel)
            throw LocalLLMError.suspendedForBackground
        }

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = contextSize
        ctxParams.n_batch = 512
        ctxParams.n_ubatch = 512
        let cores = ProcessInfo.processInfo.activeProcessorCount
        let threads = Int32(max(2, min(6, cores - 2)))
        ctxParams.n_threads = threads
        ctxParams.n_threads_batch = threads

        guard let loadedContext = llama_init_from_model(loadedModel, ctxParams) else {
            llama_model_free(loadedModel)
            throw LocalLLMError.contextInitFailed
        }

        self.model = loadedModel
        self.context = loadedContext
        self.loadedModelPath = path
        self.loadedContextSize = contextSize
    }

    /// Returns false if unloading was postponed because the app is in the background.
    @discardableResult
    public func unload() -> Bool {
        if model == nil && context == nil { return true }
        do {
            try gate.perform { freeModel() }
            return true
        } catch {
            return false
        }
    }

    private func freeModel() {
        if let ctx = context {
            llama_free(ctx)
            context = nil
        }
        if let mdl = model {
            llama_model_free(mdl)
            model = nil
        }
        loadedModelPath = nil
        loadedContextSize = 0
    }

    public func generate(
        prompt: String,
        maxTokens: Int = 768,
        temperature: Float = 0.15,
        topP: Float = 0.9,
        stopStrings: [String] = ["<|im_end|>", "<|endoftext|>", "<|im_start|>"],
        onPartialText: (@Sendable (String) -> Void)? = nil
    ) throws -> String {
        guard let mdl = model, let ctx = context else {
            throw LocalLLMError.notLoaded
        }
        guard let vocab = llama_model_get_vocab(mdl) else {
            throw LocalLLMError.tokenizationFailed
        }

        try gate.perform {
            if let mem = llama_get_memory(ctx) {
                llama_memory_clear(mem, true)
            }
        }

        // Tokenize prompt
        let promptTokens = try tokenize(prompt, vocab: vocab, addSpecial: true, parseSpecial: true)
        let nCtx = Int(llama_n_ctx(ctx))
        if promptTokens.isEmpty {
            throw LocalLLMError.tokenizationFailed
        }

        // Ensure we leave room for output tokens
        let maxPromptTokens = max(64, nCtx - 128)
        let effectivePrompt: [llama_token] = promptTokens.count > maxPromptTokens
            ? Array(promptTokens.suffix(maxPromptTokens))
            : promptTokens

        // Prefill prompt in chunks of n_batch (512)
        let batchSize = 512
        var offset = 0
        while offset < effectivePrompt.count {
            try Task.checkCancellation()
            let end = min(offset + batchSize, effectivePrompt.count)
            var chunk = Array(effectivePrompt[offset..<end])
            let decodeStatus: Int32 = try gate.perform {
                chunk.withUnsafeMutableBufferPointer { buf in
                    let batch = llama_batch_get_one(buf.baseAddress, Int32(buf.count))
                    let result = llama_decode(ctx, batch)
                    llama_synchronize(ctx)
                    return result
                }
            }
            if decodeStatus != 0 {
                throw LocalLLMError.decodeFailed(decodeStatus)
            }
            offset = end
        }

        // Configure deterministic-leaning sampler chain for faithful ASR correction
        let chainParams = llama_sampler_chain_default_params()
        guard let sampler = llama_sampler_chain_init(chainParams) else {
            throw LocalLLMError.contextInitFailed
        }
        defer { llama_sampler_free(sampler) }

        if temperature <= 0.01 {
            llama_sampler_chain_add(sampler, llama_sampler_init_greedy())
        } else {
            llama_sampler_chain_add(sampler, llama_sampler_init_top_k(40))
            llama_sampler_chain_add(sampler, llama_sampler_init_top_p(topP, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_min_p(0.05, 1))
            llama_sampler_chain_add(sampler, llama_sampler_init_temp(temperature))
            llama_sampler_chain_add(sampler, llama_sampler_init_dist(42))
        }

        let remainingCtx = max(32, nCtx - effectivePrompt.count - 4)
        let tokenLimit = min(maxTokens, remainingCtx)

        var pendingBytes: [UInt8] = []
        var output = ""

        for _ in 0..<tokenLimit {
            try Task.checkCancellation()

            let nextToken = try gate.perform { llama_sampler_sample(sampler, ctx, -1) }
            if llama_vocab_is_eog(vocab, nextToken) {
                break
            }
            llama_sampler_accept(sampler, nextToken)

            let pieceBytes = tokenToBytes(nextToken, vocab: vocab)
            pendingBytes.append(contentsOf: pieceBytes)

            if let decoded = consumeValidUTF8(&pendingBytes), !decoded.isEmpty {
                output.append(decoded)

                var hitStop = false
                for stop in stopStrings {
                    if let range = output.range(of: stop) {
                        output = String(output[..<range.lowerBound])
                        hitStop = true
                        break
                    }
                }
                onPartialText?(output)
                if hitStop {
                    break
                }
            }

            var single = [nextToken]
            let stepStatus: Int32 = try gate.perform {
                single.withUnsafeMutableBufferPointer { buf in
                    let batch = llama_batch_get_one(buf.baseAddress, 1)
                    let result = llama_decode(ctx, batch)
                    llama_synchronize(ctx)
                    return result
                }
            }
            if stepStatus != 0 {
                throw LocalLLMError.decodeFailed(stepStatus)
            }
        }

        if !pendingBytes.isEmpty {
            let tail = String(decoding: pendingBytes, as: UTF8.self)
            output.append(tail)
        }

        for stop in stopStrings {
            if let range = output.range(of: stop) {
                output = String(output[..<range.lowerBound])
            }
        }
        return output
    }

    private func tokenize(
        _ text: String,
        vocab: OpaquePointer,
        addSpecial: Bool,
        parseSpecial: Bool
    ) throws -> [llama_token] {
        let utf8 = Array(text.utf8)
        let cLen = Int32(utf8.count)
        let initialCap = max(32, utf8.count + 16)
        var tokens = [llama_token](repeating: 0, count: initialCap)

        let count: Int32 = text.withCString { cStr in
            tokens.withUnsafeMutableBufferPointer { buf in
                llama_tokenize(vocab, cStr, cLen, buf.baseAddress, Int32(buf.count), addSpecial, parseSpecial)
            }
        }

        if count < 0 {
            let needed = Int(-count)
            tokens = [llama_token](repeating: 0, count: needed)
            let retry: Int32 = text.withCString { cStr in
                tokens.withUnsafeMutableBufferPointer { buf in
                    llama_tokenize(vocab, cStr, cLen, buf.baseAddress, Int32(buf.count), addSpecial, parseSpecial)
                }
            }
            guard retry >= 0 else { throw LocalLLMError.tokenizationFailed }
            return Array(tokens.prefix(Int(retry)))
        }
        return Array(tokens.prefix(Int(count)))
    }

    private func tokenToBytes(_ token: llama_token, vocab: OpaquePointer) -> [UInt8] {
        var buf = [CChar](repeating: 0, count: 64)
        var n = buf.withUnsafeMutableBufferPointer { ptr in
            llama_token_to_piece(vocab, token, ptr.baseAddress, Int32(ptr.count), 0, false)
        }
        if n < 0 {
            let needed = Int(-n)
            buf = [CChar](repeating: 0, count: needed)
            n = buf.withUnsafeMutableBufferPointer { ptr in
                llama_token_to_piece(vocab, token, ptr.baseAddress, Int32(ptr.count), 0, false)
            }
        }
        guard n > 0 else { return [] }
        return buf.prefix(Int(n)).map { UInt8(bitPattern: $0) }
    }

    /// Decodes the longest valid UTF-8 prefix from `buffer`, keeping trailing incomplete multi-byte sequences.
    private func consumeValidUTF8(_ buffer: inout [UInt8]) -> String? {
        guard !buffer.isEmpty else { return nil }
        if let full = String(bytes: buffer, encoding: .utf8) {
            buffer.removeAll(keepingCapacity: true)
            return full
        }
        // Keep up to 3 trailing bytes that may be an incomplete UTF-8 character
        let maxTrim = min(3, buffer.count - 1)
        if maxTrim > 0 {
            for trim in 1...maxTrim {
                let prefixCount = buffer.count - trim
                if let valid = String(bytes: buffer[0..<prefixCount], encoding: .utf8) {
                    buffer.removeFirst(prefixCount)
                    return valid
                }
            }
        }
        return nil
    }
}

private final class LLMLoadMonitor: @unchecked Sendable {
    private let gate: LLMForegroundGate
    private let lock = NSLock()
    private var didAbort = false

    init(gate: LLMForegroundGate) { self.gate = gate }

    var aborted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didAbort
    }

    func shouldContinue() -> Bool {
        if gate.isAllowed { return true }
        lock.lock()
        didAbort = true
        lock.unlock()
        return false
    }
}
