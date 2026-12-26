import Foundation

/// Handles finding / downloading the GGUF model from the Lantern server on the PC.
@MainActor
final class ModelStore: ObservableObject {
    @Published var modelURL: URL?
    @Published var models: [[String: Any]] = []
    @Published var currentFile: String?
    @Published var busy = false
    @Published var status = ""
    @Published var progress: Double? = nil   // 0..1 while downloading
    @Published var error: String?

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let onProgress: @Sendable (Double) -> Void
        private let lock = NSLock()
        private var continuation: CheckedContinuation<URL, Error>?
        private var finished = false

        init(onProgress: @escaping @Sendable (Double) -> Void) {
            self.onProgress = onProgress
        }

        func setContinuation(_ c: CheckedContinuation<URL, Error>) {
            lock.lock(); continuation = c; lock.unlock()
        }

        private func takeContinuation() -> CheckedContinuation<URL, Error>? {
            lock.lock(); defer { lock.unlock() }
            if finished { return nil }
            finished = true
            let c = continuation; continuation = nil
            return c
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                        totalBytesExpectedToWrite: Int64) {
            if totalBytesExpectedToWrite > 0 {
                onProgress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
            }
        }

        func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                        didFinishDownloadingTo location: URL) {
            // Never save an HTTP error page (401/404/500 JSON) as a .gguf: it would look
            // "downloaded", then fail locate() and block every later re-download.
            if let http = downloadTask.response as? HTTPURLResponse, http.statusCode != 200 {
                let msg = "PC returned HTTP \(http.statusCode) for the model download."
                takeContinuation()?.resume(throwing: NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg]))
                return
            }
            // The temp file is deleted as soon as this method returns, so stage it synchronously.
            let staged = FileManager.default.temporaryDirectory
                .appendingPathComponent("lantern-dl-" + UUID().uuidString + ".part")
            do {
                try FileManager.default.moveItem(at: location, to: staged)
                let attrs = try? FileManager.default.attributesOfItem(atPath: staged.path)
                let size: Int64 = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                if size < 50_000_000 {
                    try? FileManager.default.removeItem(at: staged)
                    takeContinuation()?.resume(throwing: NSError(domain: "Lantern", code: 7, userInfo: [NSLocalizedDescriptionKey: "The PC's reply wasn't a model file (too small)."]))
                    return
                }
                takeContinuation()?.resume(returning: staged)
            } catch {
                takeContinuation()?.resume(throwing: error)
            }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            if let c = takeContinuation() {
                c.resume(throwing: error ?? NSError(domain: "Lantern", code: 4, userInfo: [NSLocalizedDescriptionKey: "Download finished unexpectedly."]))
            }
        }
    }

    init() {
        locate()
    }

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    /// Every GGUF model saved inside the app (a phone can hold the 9B and a smaller 4B at once).
    func downloadedModels() -> [(name: String, url: URL, size: Int64)] {
        var out: [(String, URL, Int64)] = []
        if let files = try? FileManager.default.contentsOfDirectory(at: Self.docs, includingPropertiesForKeys: [.fileSizeKey]) {
            for u in files where u.pathExtension.lowercased() == "gguf" {
                let size = (try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                if size > 50_000_000 { out.append((u.lastPathComponent, u, size)) }
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }

    func locate() {
        let d = UserDefaults.standard
        let saved = d.string(forKey: "lantern.modelFile") ?? ""
        let files = downloadedModels()
        if !saved.isEmpty, let hit = files.first(where: { $0.name == saved }) {
            modelURL = hit.url
            currentFile = hit.name
            return
        }
        for name in ["qwen35rp-q4.gguf", "model.gguf"] + files.map({ $0.name }) {
            if let hit = files.first(where: { $0.name == name }) {
                modelURL = hit.url
                currentFile = hit.name
                d.set(name, forKey: "lantern.modelFile")
                return
            }
        }
        modelURL = nil
        currentFile = nil
    }

    /// Pick an already-downloaded model (the caller then loads it with runner.load).
    func useModel(file: String) {
        UserDefaults.standard.set(file, forKey: "lantern.modelFile")
        locate()
    }

    func deleteModel() {
        if let url = modelURL { try? FileManager.default.removeItem(at: url) }
        modelURL = nil
        currentFile = nil
        locate()
        status = ""
        progress = nil
    }

    /// Ask the PC which models it can send (installed Ollama chat models + data/gguf/*.gguf).
    func fetchModels() async {
        let d = UserDefaults.standard
        let base = normalize(d.string(forKey: "lantern.base") ?? "")
        let token = d.string(forKey: "lantern.token") ?? ""
        guard !base.isEmpty, !token.isEmpty, let baseURL = URL(string: base) else {
            error = "Sync with your PC first so the phone knows its address."
            return
        }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/ios/models"))
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 30
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 { throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "PC returned HTTP \(http.statusCode)."]) }
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let list = j["models"] as? [[String: Any]] {
                models = list
                error = nil
            }
        } catch {
            self.error = "Couldn't list PC models: \(error.localizedDescription)"
        }
    }

    /// Download a specific model from the PC (e.g. a smaller 4B for faster on-device beats).
    func downloadModel(_ model: String) async {
        guard !busy else { return }
        let d = UserDefaults.standard
        let base = normalize(d.string(forKey: "lantern.base") ?? "")
        let token = d.string(forKey: "lantern.token") ?? ""
        guard !base.isEmpty, !token.isEmpty, let baseURL = URL(string: base) else {
            error = "Sync with your PC first."
            return
        }
        busy = true
        error = nil
        progress = nil
        defer { busy = false }
        let q = model.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? model
        var fileName = model.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".gguf"
        do {
            guard let infoURL = URL(string: base + "/api/ios/model-info?model=\(q)") else { throw NSError(domain: "Lantern", code: 5, userInfo: [NSLocalizedDescriptionKey: "Bad PC address."]) }
            var req = URLRequest(url: infoURL)
            req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
            req.timeoutInterval = 20
            let (data, _) = try await URLSession.shared.data(for: req)
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let fn = j["filename"] as? String, !fn.isEmpty { fileName = fn }
        } catch { /* keep fallback name */ }
        let dest = Self.docs.appendingPathComponent(fileName)
        if FileManager.default.fileExists(atPath: dest.path) {
            useModel(file: fileName)
            status = "\(fileName) is already on the phone."
            return
        }
        status = "Downloading \(fileName) — keep the app open."
        let delegate = ProgressDelegate(onProgress: { p in
            Task { @MainActor in
                self.progress = p
                self.status = String(format: "Downloading %@ — %.0f%%", fileName, p * 100)
            }
        })
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        guard let modelURLReq = URL(string: base + "/api/ios/model?model=\(q)") else {
            error = "Bad PC address."
            return
        }
        var req = URLRequest(url: modelURLReq)
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 600
        do {
            let tempURL: URL = try await withCheckedThrowingContinuation { cont in
                delegate.setContinuation(cont)
                let task = session.downloadTask(with: req)
                task.resume()
            }
            if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
            try FileManager.default.moveItem(at: tempURL, to: dest)
            session.invalidateAndCancel()
            progress = 1
            status = "Downloaded \(fileName)."
            useModel(file: fileName)
        } catch {
            session.invalidateAndCancel()
            self.error = error.localizedDescription
            status = ""
            progress = nil
        }
    }

    /// Ask the PC's Ollama to pull a model, then wait for the PC pull job to finish.
    func pullModel(_ name: String) async -> String {
        if busy { return "Another model task is running \u{2014} wait for it to finish." }
        busy = true
        error = nil
        defer { busy = false; status = "" }
        let d = UserDefaults.standard
        let base = normalize(d.string(forKey: "lantern.base") ?? "")
        let token = d.string(forKey: "lantern.token") ?? ""
        guard !base.isEmpty, !token.isEmpty, let baseURL = URL(string: base) else { return "Sync with your PC first." }
        var req = URLRequest(url: baseURL.appendingPathComponent("api/ollama/pull"))
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["name": name])
        req.timeoutInterval = 30
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            guard code == 200 else { return (j["error"] as? String) ?? "Couldn't start the pull (HTTP \(code))." }
        } catch {
            return "Couldn't reach your PC: \(error.localizedDescription)"
        }
        for _ in 0..<600 {
            if Task.isCancelled { return "Pull stopped." }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var jr = URLRequest(url: baseURL.appendingPathComponent("api/ollama/job"))
            jr.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
            jr.timeoutInterval = 20
            guard let (data, _) = try? await URLSession.shared.data(for: jr),
                  let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) else { continue }
            let st = (j["status"] as? String) ?? ""
            let detail = (j["detail"] as? String) ?? ""
            if st == "done" { return "Pulled \(name) on your PC." }
            if st == "error" { return "Pull failed: \(detail.isEmpty ? "unknown error" : detail)" }
            if let pct = j["percent"] as? Int { status = "Pulling \(name) on your PC \u{2014} \(pct)%" }
            else { status = "Pulling \(name) on your PC\u{2026} \(detail)" }
        }
        return "Still pulling \(name) on your PC \u{2014} check the Model manager again in a bit."
    }

    private func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        return s
    }

    func download(baseURL rawBase: String, passcode: String) async {
        guard !busy else { return }
        busy = true
        error = nil
        status = "Signing in to Lantern…"
        progress = nil
        defer { busy = false }

        let base = normalize(rawBase)
        guard let baseURL = URL(string: base) else { error = "That server address doesn't look right."; return }

        // 1) Sign in (passcode) -> session cookie
        var token = ""
        do {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/auth/login"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["password": passcode, "remember": true])
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "No response from server."]) }
            guard http.statusCode == 200 else {
                var msg = "Sign in failed (\(http.statusCode))."
                if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = j["error"] as? String { msg = e }
                throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            if let sc = http.value(forHTTPHeaderField: "Set-Cookie") {
                for part in sc.components(separatedBy: ";").first?.components(separatedBy: ";") ?? [] {
                    let kv = part.trimmingCharacters(in: .whitespaces)
                    if kv.hasPrefix("lantern_session=") { token = String(kv.dropFirst("lantern_session=".count)) }
                }
            }
            // fallback: cookie storage
            if token.isEmpty, let cookie = HTTPCookieStorage.shared.cookies(for: baseURL)?.first(where: { $0.name == "lantern_session" }) {
                token = cookie.value
            }
            if token.isEmpty { throw NSError(domain: "Lantern", code: 2, userInfo: [NSLocalizedDescriptionKey: "Signed in but no session cookie came back."]) }
        } catch {
            self.error = error.localizedDescription
            status = ""
            return
        }

        // Remember the PC address + session so later model downloads / PC text engine can reuse them.
        UserDefaults.standard.set(base, forKey: "lantern.base")
        UserDefaults.standard.set(token, forKey: "lantern.token")

        // 2) Ask which model + size
        var fileName = "qwen35rp-q4.gguf"
        do {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/ios/model-info"))
            req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
            req.timeoutInterval = 20
            let (data, _) = try await URLSession.shared.data(for: req)
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let fn = j["filename"] as? String, !fn.isEmpty { fileName = fn }
            }
        } catch {
            // non-fatal: use default filename, endpoint will still stream
        }

        // 3) Download the GGUF
        status = "Downloading \(fileName) — keep the app open and the phone awake."
        let delegate = ProgressDelegate(onProgress: { p in
            Task { @MainActor in
                self.progress = p
                self.status = String(format: "Downloading %@ — %.0f%%", fileName, p * 100)
            }
        })
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        var req = URLRequest(url: baseURL.appendingPathComponent("api/ios/model"))
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 300
        do {
            let tempURL: URL = try await withCheckedThrowingContinuation { cont in
                delegate.setContinuation(cont)
                let task = session.downloadTask(with: req)
                task.resume()
            }
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dest = docs.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
            try FileManager.default.moveItem(at: tempURL, to: dest)
            session.invalidateAndCancel()
            progress = 1
            status = "Downloaded \(fileName)."
            UserDefaults.standard.set(fileName, forKey: "lantern.modelFile")
            locate()
        } catch {
            session.invalidateAndCancel()
            self.error = error.localizedDescription
            status = ""
            progress = nil
        }
    }
}
