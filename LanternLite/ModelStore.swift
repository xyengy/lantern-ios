import Foundation

/// Handles finding / downloading the GGUF model from the Lantern server on the PC.
@MainActor
final class ModelStore: ObservableObject {
    @Published var modelURL: URL?
    @Published var busy = false
    @Published var status = ""
    @Published var progress: Double? = nil   // 0..1 while downloading
    @Published var error: String?

    private final class ProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
        let onProgress: @Sendable (Double) -> Void
        let onComplete: @Sendable (String?) -> Void

        init(onProgress: @escaping @Sendable (Double) -> Void,
             onComplete: @escaping @Sendable (String?) -> Void) {
            self.onProgress = onProgress
            self.onComplete = onComplete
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
            onComplete(location.path)
        }

        func urlSession(_ session: URLSession, task: URLSessionTask,
                        didCompleteWithError error: Error?) {
            if let error {
                onComplete("ERROR:" + error.localizedDescription)
            }
        }
    }

    init() {
        locate()
    }

    func locate() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for name in ["qwen35rp-q4.gguf", "model.gguf"] {
            let url = docs.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path),
               let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 100_000_000 {
                modelURL = url
                return
            }
        }
        modelURL = nil
    }

    func deleteModel() {
        if let url = modelURL { try? FileManager.default.removeItem(at: url) }
        modelURL = nil
        status = ""
        progress = nil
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
        let delegate = ProgressDelegate(
            onProgress: { p in Task { @MainActor in self.progress = p } },
            onComplete: { _ in }
        )
        let session = URLSession(configuration: .default, delegate: delegate, delegateQueue: nil)
        var req = URLRequest(url: baseURL.appendingPathComponent("api/ios/model"))
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 300
        do {
            let (tempURL, resp) = try await session.download(for: req, delegate: delegate)
            guard let http = resp as? HTTPURLResponse else {
                throw NSError(domain: "Lantern", code: 3, userInfo: [NSLocalizedDescriptionKey: "No response from server."])
            }
            guard http.statusCode == 200 else {
                throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "Server returned HTTP \(http.statusCode) while sending the model."])
            }
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let dest = docs.appendingPathComponent(fileName)
            if FileManager.default.fileExists(atPath: dest.path) { try? FileManager.default.removeItem(at: dest) }
            try FileManager.default.moveItem(at: tempURL, to: dest)
            progress = 1
            status = "Downloaded \(fileName)."
            locate()
        } catch {
            self.error = error.localizedDescription
            status = ""
            progress = nil
        }
    }
}
