import Foundation
import Darwin
import os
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

private let llmPerfLogger = Logger(subsystem: "com.doctoroyy.tinyscribe", category: "LocalLLMEngine")

/// Owns the llama.cpp model/context pointers. Every method must run on `LLMInferenceQueue`,
/// which serializes access, so the storage is safe to share across the actor boundary.
final class LLMModelStorage: @unchecked Sendable {
    var model: OpaquePointer?
    var context: OpaquePointer?
    var loadedModelPath: String?
    var loadedContextSize: UInt32 = 0
    let gate = LLMForegroundGate.shared
    /// Cancellation token of the request currently executing on the inference queue.
    let activeCancellation = LLMCancellationToken()

    deinit {
        // Free on the inference queue so we never race an in-flight decode and never block the caller.
        let ctx = context
        let mdl = model
        if ctx == nil && mdl == nil { return }
        LLMInferenceQueue.queue.async {
            if let ctx { llama_free(ctx) }
            if let mdl { llama_model_free(mdl) }
        }
    }

    var isLoaded: Bool { model != nil && context != nil }

    func freeModel() {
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
}

/// Thread-safe on-device LLM inference actor backed by llama.cpp (Metal on device, CPU on Simulator).
/// All heavy synchronous llama.cpp work is dispatched to a dedicated serial user-initiated queue so
/// inference runs on P-cores while keeping the Swift cooperative pool and main thread responsive.
public actor LocalLLMEngine {
    private let storage = LLMModelStorage()

    public init() {}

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
        get async {
            let storage = self.storage
            return (try? await LLMInferenceQueue.run { storage.isLoaded }) ?? false
        }
    }

    public var currentModelPath: String? {
        get async {
            let storage = self.storage
            return (try? await LLMInferenceQueue.run { storage.loadedModelPath }) ?? nil
        }
    }

    /// Best-effort warm-up that preloads the local model in advance without surfacing errors.
    public func prewarm(at url: URL, contextSize: UInt32 = LLMRuntimeConfig.maxContextSize) async {
        try? await loadModel(at: url, contextSize: contextSize)
    }

    public func loadModel(at url: URL, contextSize: UInt32 = LLMRuntimeConfig.maxContextSize) async throws {
        let storage = self.storage
        let token = LLMCancellationToken()
        try await withTaskCancellationHandler {
            try await LLMInferenceQueue.run {
                try token.checkCancellation()
                storage.activeCancellation.reset()
                try storage.gate.perform {
                    try Self.loadModelOnForeground(storage: storage, at: url, contextSize: contextSize, token: token)
                }
            }
        } onCancel: {
            token.cancel()
        }
    }

    private static func loadModelOnForeground(
        storage: LLMModelStorage,
        at url: URL,
        contextSize: UInt32,
        token: LLMCancellationToken
    ) throws {
        ensureBackendInitialized()

        let resolvedContext = LLMRuntimeConfig.resolvedContextSize(requested: contextSize)
        let path = url.path
        if storage.loadedModelPath == path, storage.loadedContextSize == resolvedContext, storage.isLoaded {
            return
        }

        storage.freeModel()

        guard FileManager.default.fileExists(atPath: path) else {
            throw LocalLLMError.modelFileMissing(url.lastPathComponent)
        }

        let loadStart = CFAbsoluteTimeGetCurrent()

        var modelParams = llama_model_default_params()
        #if targetEnvironment(simulator)
        modelParams.n_gpu_layers = 0
        #else
        modelParams.n_gpu_layers = 99
        #endif

        let loadMonitor = LLMLoadMonitor(gate: storage.gate, token: token)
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
            if loadMonitor.cancelledByUser { throw CancellationError() }
            if loadMonitor.aborted || !storage.gate.isAllowed { throw LocalLLMError.suspendedForBackground }
            throw LocalLLMError.modelLoadFailed(url.lastPathComponent)
        }

        if token.isCancelled {
            llama_model_free(loadedModel)
            throw CancellationError()
        }
        if !storage.gate.isAllowed {
            llama_model_free(loadedModel)
            throw LocalLLMError.suspendedForBackground
        }

        var ctxParams = llama_context_default_params()
        ctxParams.n_ctx = resolvedContext
        ctxParams.n_batch = LLMRuntimeConfig.batchSize
        ctxParams.n_ubatch = LLMRuntimeConfig.microBatchSize
        ctxParams.flash_attn_type = LLAMA_FLASH_ATTN_TYPE_AUTO
        let threads = Int32(LLMRuntimeConfig.recommendedThreadCount(
            processorCount: ProcessInfo.processInfo.activeProcessorCount
        ))
        ctxParams.n_threads = threads
        ctxParams.n_threads_batch = threads

        // Quantize KV cache to Q8_0 on device to cut KV memory by ~50% and reduce OOM unloads.
        #if !targetEnvironment(simulator)
        ctxParams.type_k = GGML_TYPE_Q8_0
        ctxParams.type_v = GGML_TYPE_Q8_0
        #endif

        // Abort CPU graph execution promptly when the user cancels (Metal checks happen between submissions).
        let active = storage.activeCancellation
        ctxParams.abort_callback = { userData in
            guard let userData else { return false }
            return Unmanaged<LLMCancellationToken>.fromOpaque(userData).takeUnretainedValue().isCancelled
        }
        ctxParams.abort_callback_data = Unmanaged.passUnretained(active).toOpaque()

        var loadedContext = llama_init_from_model(loadedModel, ctxParams)
        if loadedContext == nil {
            // Safe fallback to default F16 KV cache if a model/backend rejects Q8_0 KV.
            ctxParams.type_k = GGML_TYPE_F16
            ctxParams.type_v = GGML_TYPE_F16
            loadedContext = llama_init_from_model(loadedModel, ctxParams)
        }
        guard let loadedContext else {
            llama_model_free(loadedModel)
            throw LocalLLMError.contextInitFailed
        }

        storage.model = loadedModel
        storage.context = loadedContext
        storage.loadedModelPath = path
        storage.loadedContextSize = resolvedContext

        let loadMs = Int((CFAbsoluteTimeGetCurrent() - loadStart) * 1000)
        llmPerfLogger.info("Loaded \(url.lastPathComponent, privacy: .public) n_ctx=\(resolvedContext) in \(loadMs)ms")
    }

    /// Returns false if unloading was postponed because the app is in the background.
    @discardableResult
    public func unload() async -> Bool {
        let storage = self.storage
        return (try? await LLMInferenceQueue.run { () -> Bool in
            if storage.model == nil && storage.context == nil { return true }
            do {
                try storage.gate.perform { storage.freeModel() }
                return true
            } catch {
                return false
            }
        }) ?? false
    }

    public func generate(
        prompt: String,
        maxTokens: Int = 768,
        temperature: Float = 0.0,
        topP: Float = 0.9,
        stopStrings: [String] = ["<|im_end|>", "<|endoftext|>", "<|im_start|>"],
        onPartialText: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        let storage = self.storage
        let token = LLMCancellationToken()
        return try await withTaskCancellationHandler {
            try await LLMInferenceQueue.run {
                try token.checkCancellation()
                storage.activeCancellation.reset()
                return try Self.generateOnQueue(
                    storage: storage,
                    token: token,
                    prompt: prompt,
                    maxTokens: maxTokens,
                    temperature: temperature,
                    topP: topP,
                    stopStrings: stopStrings,
                    onPartialText: onPartialText
                )
            }
        } onCancel: {
            token.cancel()
            // Also flag the context abort callback of the in-flight decode.
            // activeCancellation is only written from the inference queue except for cancel(), which is atomic.
            storage.activeCancellation.cancel()
        }
    }

    private static func checkStop(_ storage: LLMModelStorage, _ token: LLMCancellationToken) throws {
        try token.checkCancellation()
        try Task.checkCancellation()
        if !storage.gate.isAllowed {
            throw LocalLLMError.suspendedForBackground
        }
    }

    private static func generateOnQueue(
        storage: LLMModelStorage,
        token: LLMCancellationToken,
        prompt: String,
        maxTokens: Int,
        temperature: Float,
        topP: Float,
        stopStrings: [String],
        onPartialText: (@Sendable (String) -> Void)?
    ) throws -> String {
        guard let mdl = storage.model, let ctx = storage.context else {
            throw LocalLLMError.notLoaded
        }
        guard let vocab = llama_model_get_vocab(mdl) else {
            throw LocalLLMError.tokenizationFailed
        }
        let gate = storage.gate
        let active = storage.activeCancellation

        try checkStop(storage, token)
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

        let prefillStart = CFAbsoluteTimeGetCurrent()

        // Prefill prompt in large slices (512 tokens) without per-slice GPU sync or sched_yield stalls.
        let sliceSize = max(64, min(LLMRuntimeConfig.prefillSliceTokens, Int(llama_n_batch(ctx))))
        var offset = 0
        while offset < effectivePrompt.count {
            try checkStop(storage, token)
            let end = min(offset + sliceSize, effectivePrompt.count)
            var chunk = Array(effectivePrompt[offset..<end])
            let decodeStatus: Int32 = try gate.perform {
                chunk.withUnsafeMutableBufferPointer { buf in
                    let batch = llama_batch_get_one(buf.baseAddress, Int32(buf.count))
                    return llama_decode(ctx, batch)
                }
            }
            if decodeStatus != 0 {
                if token.isCancelled || active.isCancelled { throw CancellationError() }
                throw LocalLLMError.decodeFailed(decodeStatus)
            }
            offset = end
        }

        let decodeStart = CFAbsoluteTimeGetCurrent()

        // Fast greedy path for deterministic correction/patch tasks; low-temp sampling only for creative modes.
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
        var generatedTokens = 0

        for step in 0..<tokenLimit {
            try checkStop(storage, token)

            let nextToken = try gate.perform { llama_sampler_sample(sampler, ctx, -1) }
            if llama_vocab_is_eog(vocab, nextToken) {
                break
            }
            llama_sampler_accept(sampler, nextToken)
            generatedTokens += 1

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

            try checkStop(storage, token)
            var single = [nextToken]
            let stepStatus: Int32 = try gate.perform {
                single.withUnsafeMutableBufferPointer { buf in
                    let batch = llama_batch_get_one(buf.baseAddress, 1)
                    return llama_decode(ctx, batch)
                }
            }
            if stepStatus != 0 {
                if token.isCancelled || active.isCancelled { throw CancellationError() }
                throw LocalLLMError.decodeFailed(stepStatus)
            }

            if step % LLMRuntimeConfig.yieldEveryTokens == LLMRuntimeConfig.yieldEveryTokens - 1 {
                sched_yield()
            }
        }

        try token.checkCancellation()

        // Ensure Metal command buffers settle cleanly before returning.
        try? gate.perform {
            llama_synchronize(ctx)
        }

        let finishTime = CFAbsoluteTimeGetCurrent()
        let prefillSecs = max(0.0001, decodeStart - prefillStart)
        let decodeSecs = max(0.0001, finishTime - decodeStart)
        let prefillTps = Double(effectivePrompt.count) / prefillSecs
        let decodeTps = Double(generatedTokens) / decodeSecs
        llmPerfLogger.info("LLM perf: prefill=\(effectivePrompt.count)tok (\(Int(prefillTps)) tok/s), decode=\(generatedTokens)tok (\(String(format: "%.1f", decodeTps)) tok/s)")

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

    private static func tokenize(
        _ text: String,
        vocab: OpaquePointer,
        addSpecial: Bool,
        parseSpecial: Bool
    ) throws -> [llama_token] {
        let utf8Count = text.utf8.count
        var tokens = [llama_token](repeating: 0, count: max(16, utf8Count + 8))
        let cLen = Int32(utf8Count)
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

    private static func tokenToBytes(_ token: llama_token, vocab: OpaquePointer) -> [UInt8] {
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
    private static func consumeValidUTF8(_ buffer: inout [UInt8]) -> String? {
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
    private let token: LLMCancellationToken
    private let lock = NSLock()
    private var didAbort = false
    private var didCancel = false

    init(gate: LLMForegroundGate, token: LLMCancellationToken) {
        self.gate = gate
        self.token = token
    }

    var aborted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didAbort
    }

    var cancelledByUser: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didCancel
    }

    func shouldContinue() -> Bool {
        if token.isCancelled {
            lock.lock()
            didCancel = true
            lock.unlock()
            return false
        }
        if gate.isAllowed { return true }
        lock.lock()
        didAbort = true
        lock.unlock()
        return false
    }
}
