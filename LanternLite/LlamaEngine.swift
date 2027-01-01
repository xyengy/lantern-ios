import Foundation
import llama

enum LlamaError: Error, LocalizedError {
    case modelLoadFailed
    case contextFailed
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed: return "Could not load the model file."
        case .contextFailed: return "Could not create the model context."
        case .notLoaded: return "No model is loaded."
        }
    }
}

/// Thin wrapper around llama.cpp C API (v1.2.0, new batch_ext API).
actor LlamaEngine {
    private let model: OpaquePointer
    private let context: OpaquePointer
    private let vocab: OpaquePointer
    private let sampling: UnsafeMutablePointer<llama_sampler>
    private let batch: OpaquePointer

    private init(model: OpaquePointer, context: OpaquePointer) {
        self.model = model
        self.context = context
        self.vocab = llama_model_get_vocab(model)
        self.batch = llama_batch_ext_init(context)
        let sparams = llama_sampler_chain_default_params()
        self.sampling = llama_sampler_chain_init(sparams)
        llama_sampler_chain_add(self.sampling, llama_sampler_init_top_k(40))
        llama_sampler_chain_add(self.sampling, llama_sampler_init_top_p(0.9, 1))
        llama_sampler_chain_add(self.sampling, llama_sampler_init_temp(0.8))
        llama_sampler_chain_add(self.sampling, llama_sampler_init_dist(UInt32.random(in: 1...UInt32.max)))
    }

    deinit {
        llama_sampler_free(sampling)
        llama_batch_ext_free(batch)
        // Context first, then the model it references.
        llama_free(context)
        llama_model_free(model)
    }

    static func load(path: String) throws -> LlamaEngine {
        llama_backend_init()
        var model_params = llama_model_default_params()
        model_params.n_gpu_layers = 999   // all layers on Metal
        guard let model = llama_model_load_from_file(path, model_params) else {
            throw LlamaError.modelLoadFailed
        }
        var ctx_params = llama_context_default_params()
        ctx_params.n_ctx = 6144
        ctx_params.n_batch = 1024
        ctx_params.n_ubatch = 512
        ctx_params.n_threads = Int32(max(2, min(6, ProcessInfo.processInfo.processorCount - 2)))
        ctx_params.n_threads_batch = ctx_params.n_threads
        guard let context = llama_init_from_model(model, ctx_params) else {
            llama_model_free(model)
            throw LlamaError.contextFailed
        }
        return LlamaEngine(model: model, context: context)
    }

    func modelInfo() -> String {
        let buf = UnsafeMutablePointer<CChar>.allocate(capacity: 256)
        buf.initialize(repeating: 0, count: 256)
        defer { buf.deallocate() }
        let n = llama_model_desc(model, buf, 256)
        let count = max(0, min(Int(n), 255))
        return String(cString: buf) + (count > 0 ? "" : "")
    }

    // MARK: - Prompt / chat formatting

    /// Matches the GGUF's embedded Qwen chat template (verified against the blob) with thinking OFF:
    /// after `<|im_start|>assistant\n` it emits an empty think block, so the model answers directly.
    private func chatPrompt(system: String, user: String) -> String {
        let sys = system.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = "<|im_start|>system\n" + sys + "<|im_end|>\n"
        out += "<|im_start|>user\n" + user + "<|im_end|>\n"
        out += "<|im_start|>assistant\n\n\n\n"
        return out
    }

    // MARK: - Token helpers

    private func tokenize(text: String, addBOS: Bool) -> [llama_token] {
        let utf8Count = text.utf8.count
        let nMax = utf8Count + (addBOS ? 1 : 0) + 1
        let tokens = UnsafeMutablePointer<llama_token>.allocate(capacity: nMax)
        defer { tokens.deallocate() }
        let n = llama_tokenize(vocab, text, Int32(utf8Count), tokens, Int32(nMax), addBOS, false)
        guard n > 0 else { return [] }
        return Array(UnsafeBufferPointer(start: tokens, count: Int(n)))
    }

    private func tokenToPiece(_ token: llama_token) -> [CChar] {
        let buf = UnsafeMutablePointer<CChar>.allocate(capacity: 16)
        buf.initialize(repeating: 0, count: 16)
        defer { buf.deallocate() }
        let n = llama_token_to_piece(vocab, token, buf, 16, 0, false)
        if n < 0 {
            let size = Int(-n)
            let big = UnsafeMutablePointer<CChar>.allocate(capacity: size)
            big.initialize(repeating: 0, count: size)
            defer { big.deallocate() }
            let m = llama_token_to_piece(vocab, token, big, Int32(size), 0, false)
            if m <= 0 { return [] }
            return Array(UnsafeBufferPointer(start: big, count: Int(m)))
        }
        return Array(UnsafeBufferPointer(start: buf, count: Int(n)))
    }

    private func clearMemory() {
        llama_memory_clear(llama_get_memory(context), true)
    }

    // MARK: - Generation

    func generate(prompt: String, maxTokens: Int,
                  shouldCancel: @Sendable () -> Bool = { false },
                  onProgress: ((Double) -> Void)? = nil,
                  onToken: @escaping @Sendable (String) -> Void) -> (text: String, tokens: Int, seconds: Double, error: String?) {
        if shouldCancel() { return ("", 0, 0, nil) }
        clearMemory()
        let promptTokens = tokenize(text: prompt, addBOS: true)
        guard !promptTokens.isEmpty else { return ("", 0, 0, nil) }

        let nCtx = Int(llama_n_ctx(context))
        // Refuse an oversized prompt up front instead of letting the decode silently fail and
        // surfacing as an empty beat: keep at least 256 tokens of room for the reply.
        let promptBudget = max(256, nCtx - 256)
        guard promptTokens.count <= promptBudget else {
            return ("", 0, 0, "The conversation is longer than the on-device model can hold (\(promptTokens.count) tokens, limit \(promptBudget)). Undo a beat or start a new story.")
        }
        // Prefill in chunks of n_ubatch (512): 0–8% of the progress bar.
        let chunkSize = 512
        var pos: Int32 = 0
        var i = 0
        onProgress?(0.01)
        while i < promptTokens.count {
            let end = min(i + chunkSize, promptTokens.count)
            llama_batch_ext_clear(batch)
            for j in i..<end {
                let id = promptTokens[j]
                let idx = llama_batch_ext_add_token(batch, 0, id)
                if idx < 0 { continue }
                var p = pos
                llama_batch_ext_set_pos(batch, idx, &p)
                llama_batch_ext_set_output_logits(batch, idx, j == end - 1)
                pos += 1
            }
            if i < promptTokens.count && shouldCancel() { return ("", 0, 0, nil) }
            if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
                return ("", 0, 0, "The on-device model failed to read the prompt (context too long or out of memory). Undo a beat or reload the model.")
            }
            i = end
            onProgress?(0.01 + 0.07 * Double(i) / Double(promptTokens.count))
        }
        // Decode: 8–95% based on tokens written against a typical beat length (the model normally
        // stops on its own around ~500 tokens; if it runs past that the bar sits near 95% until done).
        let expected = max(64.0, Double(min(maxTokens, 560)))

        var output = ""
        var pending: [CChar] = []
        var generated = 0
        var genError: String? = nil
        let start = Date()
        let outputBudget = max(32, nCtx - Int(pos))
        let limit = min(maxTokens, outputBudget)

        while generated < limit {
            if shouldCancel() { break }
            let id = llama_sampler_sample(sampling, context, -1)
            if llama_vocab_is_eog(vocab, id) { break }
            pending.append(contentsOf: tokenToPiece(id))
            if let s = String(validatingUTF8: pending + [0]) {
                pending.removeAll()
                output += s
                onToken(s)
            } else if pending.count > 8 {
                // flush whatever decodes cleanly
                if let s = String(validatingUTF8: pending + [0]) {
                    pending.removeAll(); output += s; onToken(s)
                }
            }
            llama_batch_ext_clear(batch)
            let idx = llama_batch_ext_add_token(batch, 0, id)
            if idx >= 0 {
                var p = pos
                llama_batch_ext_set_pos(batch, idx, &p)
                llama_batch_ext_set_output_logits(batch, idx, true)
            }
            if llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) != 0 {
                genError = "The on-device model ran out of memory while writing. Try a shorter beat or restart the app."
                break
            }
            pos += 1
            generated += 1
            onProgress?(min(0.95, 0.08 + 0.87 * Double(generated) / expected))
        }
        if !pending.isEmpty, let s = String(validatingUTF8: pending + [0]) {
            output += s
            onToken(s)
        }
        // A cut-off reply (context/decode failure or the ctx window filled mid-reply) must not be
        // passed off as complete JSON: flag it so the UI can retry or explain instead of failing parse.
        if genError == nil && !shouldCancel() && generated >= limit && generated >= maxTokens {
            genError = "The reply hit the on-device length limit and was cut off."
        }
        onProgress?(1.0)
        return (output, generated, Date().timeIntervalSince(start), genError)
    }
}

/// Lock-protected cancel flag shared with the background generation loop (actor methods are
/// synchronous, so a cross-thread flag is the simplest way to stop an in-flight llama decode).
final class GenerationCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

/// Main-actor state for SwiftUI.
@MainActor
final class LlamaRunner: ObservableObject {
    @Published var loaded = false
    @Published var loading = false
    @Published var generating = false
    @Published var output = ""
    @Published var stats = ""
    @Published var progress: Double = 0
    @Published var error: String?
    // Live partial of the beat JSON while the model writes (PC stream or on-device tokens).
    @Published var streamNarration = ""
    @Published var streamDialogue = ""
    @Published var streamSpeaker = ""
    @Published var streamingActive = false
    @Published var didStreamTokens = false
    @Published var streamId = 0

    private var engine: LlamaEngine?
    private var pendingPath: String?
    private var pcStreamError: String?
    private var cancelFlag: GenerationCancelFlag?
    private var lastProgressPublish: Double = -1

    private func resetStreamState() {
        streamNarration = ""
        streamDialogue = ""
        streamSpeaker = ""
        didStreamTokens = false
        streamingActive = true
        streamId += 1
        pcStreamError = nil
    }

    /// Drop the displayed stream without touching a running generation (story switch, undo,
    /// regenerate, save-point load while a finished reveal is still settling).
    func cancelStream() {
        cancelFlag?.cancel()
        cancelFlag = nil
        streamingActive = false
        didStreamTokens = false
        streamNarration = ""
        streamDialogue = ""
        streamSpeaker = ""
        streamId += 1
    }

    /// Best-effort value of a JSON string field while the beat JSON is still streaming.
    private static func partialJSONString(_ raw: String, key: String) -> String {
        let marker = "\"\(key)\""
        guard let mr = raw.range(of: marker) else { return "" }
        var i = mr.upperBound
        while i < raw.endIndex, raw[i].isWhitespace { i = raw.index(after: i) }
        guard i < raw.endIndex, raw[i] == ":" else { return "" }
        i = raw.index(after: i)
        while i < raw.endIndex, raw[i].isWhitespace { i = raw.index(after: i) }
        guard i < raw.endIndex, raw[i] == "\"" else { return "" }
        i = raw.index(after: i)
        var out = ""
        var esc = false
        while i < raw.endIndex {
            let ch = raw[i]
            if esc {
                switch ch {
                case "n": out.append("\n")
                case "t": out.append("\t")
                case "r": out.append("\r")
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "/": out.append("/")
                case "u":
                    // Decode \uXXXX (and a surrogate pair, e.g. an emoji) so the streaming text
                    // matches the final JSON-decoded beat instead of showing raw escape codes.
                    let h0 = raw.index(after: i)
                    guard let h1 = raw.index(h0, offsetBy: 4, limitedBy: raw.endIndex),
                          let code = UInt32(raw[h0..<h1], radix: 16) else {
                        out.append("u")
                        break
                    }
                    i = raw.index(before: h1)
                    if (0xD800...0xDBFF).contains(code), h1 < raw.endIndex, raw[h1] == "\\" {
                        let uIdx = raw.index(after: h1)
                        if uIdx < raw.endIndex, raw[uIdx] == "u" {
                            let l0 = raw.index(after: uIdx)
                            if let l1 = raw.index(l0, offsetBy: 4, limitedBy: raw.endIndex),
                               let low = UInt32(raw[l0..<l1], radix: 16),
                               (0xDC00...0xDFFF).contains(low) {
                                i = raw.index(before: l1)
                                let combined = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00)
                                if let sc = Unicode.Scalar(combined) { out.unicodeScalars.append(sc) }
                                break
                            }
                        }
                    }
                    if let sc = Unicode.Scalar(code) { out.unicodeScalars.append(sc) }
                default: out.append(ch)
                }
                esc = false
            } else if ch == "\\" {
                esc = true
            } else if ch == "\"" {
                break
            } else {
                out.append(ch)
            }
            i = raw.index(after: i)
        }
        return out
    }

    private func updatePartial(from raw: String) {
        let n = Self.partialJSONString(raw, key: "narration")
        let d = Self.partialJSONString(raw, key: "dialogue")
        let s = Self.partialJSONString(raw, key: "speaker")
        if !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !d.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            didStreamTokens = true
        }
        if n != streamNarration { streamNarration = n }
        if d != streamDialogue { streamDialogue = d }
        if s != streamSpeaker { streamSpeaker = s }
    }

    func load(path: String) {
        // A model switch tapped while the previous load is still running: queue it and start it
        // as soon as the current load finishes instead of silently dropping it.
        if loading { pendingPath = path; return }
        // Never swap/free the engine out from under an in-flight generation: stop it and load once done.
        if generating {
            pendingPath = path
            cancelFlag?.cancel()
            return
        }
        loading = true
        error = nil
        // Drop the previous engine while the replacement loads so generation can never run it.
        loaded = false
        engine = nil
        stats = "Loading model into memory… (first time can take 10–30 s)"
        Task.detached(priority: .userInitiated) {
            do {
                let engine = try LlamaEngine.load(path: path)
                let info = await engine.modelInfo()
                await MainActor.run {
                    if let next = self.pendingPath {
                        self.pendingPath = nil
                        self.loading = false
                        self.load(path: next)
                        return
                    }
                    self.engine = engine
                    self.loaded = true
                    self.loading = false
                    self.stats = "Loaded: \(info)"
                }
            } catch {
                await MainActor.run {
                    if let next = self.pendingPath {
                        self.pendingPath = nil
                        self.loading = false
                        self.load(path: next)
                        return
                    }
                    self.loading = false
                    self.error = error.localizedDescription
                }
            }
        }
    }

    /// PC text engine: send the exact ChatML prompt to the PC's Lantern server over Wi-Fi. The server
    /// streams NDJSON partial narration/dialogue when it can (local PC Ollama), then a final done.
    private func pcGenerate(prompt: String, maxTokens: Int) async -> (text: String, tokens: Int, model: String, seconds: Double)? {
        let d = UserDefaults.standard
        var base = (d.string(forKey: "lantern.base") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        let token = SyncKeychain.readToken() ?? ""
        guard !base.isEmpty, !token.isEmpty, let url = URL(string: base + "/api/ios/generate") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["prompt": prompt, "max_tokens": maxTokens, "stream": true])
        req.timeoutInterval = 150
        do {
            let (bytes, resp) = try await URLSession.shared.bytes(for: req)
            guard let http = resp as? HTTPURLResponse else { return nil }
            if http.statusCode != 200 {
                // A real server error (auth, model failure, timeout) is not "PC unreachable":
                // surface its message instead of silently switching to the phone model.
                var errData = Data()
                for try await b in bytes { errData.append(b) }
                if let j = try? JSONSerialization.jsonObject(with: errData) as? [String: Any],
                   let msg = j["error"] as? String, !msg.isEmpty {
                    self.pcStreamError = msg
                } else {
                    self.pcStreamError = "Your PC answered with an error (HTTP \(http.statusCode))."
                }
                return nil
            }
            let ct = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            if ct.contains("ndjson") {
                var final: [String: Any]?
                for try await line in bytes.lines {
                    guard let ld = line.data(using: .utf8),
                          let ev = try? JSONSerialization.jsonObject(with: ld) as? [String: Any] else { continue }
                    let type = ev["type"] as? String ?? ""
                    if type == "partial" {
                        let n = ev["narration"] as? String ?? ""
                        let s = ev["speaker"] as? String ?? ""
                        let dl = ev["dialogue"] as? String ?? ""
                        if !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                            !dl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            self.didStreamTokens = true
                        }
                        if n != self.streamNarration { self.streamNarration = n }
                        if s != self.streamSpeaker { self.streamSpeaker = s }
                        if dl != self.streamDialogue { self.streamDialogue = dl }
                    } else if type == "done" {
                        final = ev
                    } else if type == "error" {
                        let msg = ev["message"] as? String ?? ""
                        self.pcStreamError = msg.isEmpty ? "Your PC could not write this beat." : msg
                        return nil
                    }
                }
                guard let j = final, (j["ok"] as? Bool) == true, let text = j["text"] as? String, !text.isEmpty else {
                    if let j = final, let msg = j["error"] as? String, !msg.isEmpty { self.pcStreamError = msg }
                    return nil
                }
                let toks = (j["tokens"] as? NSNumber)?.intValue ?? 0
                let secs = (j["seconds"] as? NSNumber)?.doubleValue ?? 0
                let model = (j["model"] as? String) ?? "PC"
                return (text, toks, model, secs)
            }
            var data = Data()
            for try await b in bytes { data.append(b) }
            let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            guard let j, (j["ok"] as? Bool) == true, let text = j["text"] as? String, !text.isEmpty else {
                if let j, let msg = j["error"] as? String, !msg.isEmpty { self.pcStreamError = msg }
                return nil
            }
            let toks = (j["tokens"] as? NSNumber)?.intValue ?? 0
            let secs = (j["seconds"] as? NSNumber)?.doubleValue ?? 0
            let model = (j["model"] as? String) ?? "PC"
            return (text, toks, model, secs)
        } catch {
            return nil
        }
    }

    func generate(prompt: String, maxTokens: Int = 900,
                  completion: (@MainActor (String, Int, Double) -> Void)? = nil) {
        guard !generating else { return }
        let usePC = (UserDefaults.standard.string(forKey: "lantern.textEngine") ?? "phone") == "pc"
        if usePC, !ImageStore.shared.canPaint {
            error = "Connect to your PC first: open Library \u{2192} Sync from PC on the start screen to write on your PC over Wi-Fi."
            completion?("", 0, 0)
            return
        }
        if usePC, ImageStore.shared.canPaint {
            // PC over Wi-Fi works without any GGUF loaded on the phone; the phone model is only
            // a fallback if it happens to be loaded in memory already.
            generating = true
            output = ""
            progress = 0.05
            error = nil
            resetStreamState()
            stats = "Writing on your PC over Wi-Fi\u{2026}"
            let started = Date()
            Task { @MainActor in
                defer { self.resumePendingLoadIfNeeded() }
                if let r = await self.pcGenerate(prompt: prompt, maxTokens: maxTokens) {
                    self.generating = false
                    // Keep showing the streamed beat until its reveal catches up (no early jump to
                    // the final beat); non-streamed fast replies (cloud pool) reveal immediately.
                    self.streamingActive = self.didStreamTokens
                    self.progress = 1.0
                    self.output = r.text
                    let wall = Date().timeIntervalSince(started)
                    self.stats = String(format: "via PC (%@) \u{00B7} %d tok \u{00B7} %.1f s", r.model, r.tokens, r.seconds > 0 ? r.seconds : wall)
                    completion?(r.text, r.tokens, r.seconds > 0 ? r.seconds : wall)
                    return
                }
                if let perr = self.pcStreamError, !perr.isEmpty {
                    self.generating = false
                    self.streamingActive = false
                    self.progress = 1.0
                    self.error = perr
                    completion?("", 0, Date().timeIntervalSince(started))
                    return
                }
                if let engine = self.engine, self.loaded {
                    self.error = nil
                    self.stats = "PC not reachable \u{2014} using this phone"
                    self.streamNarration = ""
                    self.streamDialogue = ""
                    self.streamSpeaker = ""
                    self.didStreamTokens = false
                    self.streamingActive = true
                    self.generateLocal(engine: engine, prompt: prompt, maxTokens: maxTokens, completion: completion)
                } else {
                    self.generating = false
                    self.streamingActive = false
                    self.error = "Couldn't reach your PC and no phone model is loaded. Check the Wi-Fi, or pick \u{201C}Auto \u{2014} this phone\u{201D} in Profile \u{2192} AI Settings."
                    completion?("", 0, Date().timeIntervalSince(started))
                }
            }
            return
        }
        guard let engine, loaded else {
            error = "No model is loaded yet. Wait for the on-device model to finish loading, or pick \u{201C}PC over Wi-Fi\u{201D} in Profile \u{2192} AI Settings."
            completion?("", 0, 0)
            return
        }
        generating = true
        output = ""
        progress = 0
        error = nil
        resetStreamState()
        generateLocal(engine: engine, prompt: prompt, maxTokens: maxTokens, completion: completion)
    }

    /// A model load requested mid-generation waits here (see `load(path:)`).
    private func resumePendingLoadIfNeeded() {
        guard !generating, !loading, let next = pendingPath else { return }
        pendingPath = nil
        load(path: next)
    }

    private var sideBusy = false

    /// Small non-streaming helper generation (ideas suggestions): uses the loaded on-device
    /// engine without touching the story stream state or `generating`.
    func generateSide(prompt: String, maxTokens: Int = 180) async -> String {
        guard !generating, !loading, !sideBusy, let engine, loaded else { return "" }
        sideBusy = true
        defer { sideBusy = false }
        let res = await Task.detached(priority: .userInitiated) {
            await engine.generate(prompt: prompt, maxTokens: maxTokens, shouldCancel: { false },
                                  onProgress: nil, onToken: { _ in })
        }.value
        return res.text
    }

    private func generateLocal(engine: LlamaEngine, prompt: String, maxTokens: Int,
                               completion: (@MainActor (String, Int, Double) -> Void)?) {
        output = ""
        progress = 0
        lastProgressPublish = -1
        stats = "Generating\u{2026}"
        let started = Date()
        let flag = GenerationCancelFlag()
        cancelFlag = flag
        let batcher = TokenBatcher()
        Task.detached(priority: .userInitiated) {
            let result = await engine.generate(prompt: prompt, maxTokens: maxTokens,
                                               shouldCancel: { flag.isCancelled },
                                               onProgress: { p in
                Task { @MainActor in
                    if flag.isCancelled { return }
                    if self.lastProgressPublish < 0 || p - self.lastProgressPublish >= 0.02 || p >= 1.0 {
                        self.lastProgressPublish = p
                        self.progress = p
                    }
                }
            }) { piece in
                // Batch UI updates to ~12/s instead of one @Published storm per token.
                if let snap = batcher.append(piece) {
                    Task { @MainActor in
                        if flag.isCancelled { return }
                        self.output = snap
                        self.updatePartial(from: snap)
                    }
                }
            }
            let wall = Date().timeIntervalSince(started)
            let tps = result.seconds > 0 ? Double(result.tokens) / result.seconds : 0
            await MainActor.run {
                self.generating = false
                self.progress = 1.0
                self.cancelFlag = nil
                if flag.isCancelled {
                    self.resumePendingLoadIfNeeded()
                    return
                }
                self.output = result.text
                self.updatePartial(from: result.text)
                self.streamingActive = self.didStreamTokens
                self.stats = String(format: "%d tokens \u{00B7} %.1f tok/s \u{00B7} %.1f s", result.tokens, tps, wall)
                if let e = result.error, !e.isEmpty {
                    self.error = e
                }
                completion?(result.text, result.tokens, result.seconds)
                self.resumePendingLoadIfNeeded()
            }
        }
    }
}

/// Coalesces on-device token pieces so SwiftUI only publishes ~12 times per second.
final class TokenBatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var buf = ""
    private var last = 0.0
    private var lastLen = 0
    func append(_ piece: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        buf += piece
        let now = Date().timeIntervalSinceReferenceDate
        if last == 0 || now - last >= 0.08 || buf.count - lastLen >= 48 {
            last = now
            lastLen = buf.count
            return buf
        }
        return nil
    }
}
