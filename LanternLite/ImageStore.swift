import Foundation
import SwiftUI
import UIKit
import ImageIO
import CoreML
import StableDiffusion

// MARK: - Local media cache + PC painting bridge (P7/P8)

@MainActor
final class ImageStore: ObservableObject {
    static let shared = ImageStore()

    @Published var version = 0
    @Published var status = ""
    /// Latest /api/image-options payload (ComfyUI model lists for the Image engine panel).
    @Published var imageOptions: [String: Any] = [:]

    private let defaults = UserDefaults.standard

    /// User-picked ComfyUI model files ("unet"/"clip"/"vae"); empty string = let the PC pick its default.
    func selectedModels() -> [String: String] {
        var out: [String: String] = [:]
        out["engine"] = (defaults.string(forKey: "lantern.selectedEngine") == "noobai") ? "noobai" : "anima"
        for (key, def) in [("unet", "lantern.selectedUnet"), ("clip", "lantern.selectedClip"), ("vae", "lantern.selectedVae")] {
            let v = (defaults.string(forKey: def) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !v.isEmpty { out[key] = v }
        }
        return out
    }

    /// GET /api/image-options (it is a GET-only endpoint on the PC; POSTing it returns 404).
    /// Also the source of truth for "ComfyUI ready" on the phone (payload `ok`).
    func fetchImageOptions() async {
        guard canPaint else {
            // PC unreachable/not configured: never leave a stale "ComfyUI ready" flag.
            if !imageOptions.isEmpty, StoryLogic.boolVal(imageOptions["ok"]) {
                var o = imageOptions
                o["ok"] = false
                imageOptions = o
            }
            return
        }
        do {
            let o = try await pcGet("api/image-options", timeout: 30)
            if !o.isEmpty { imageOptions = o }
        } catch {
            // PC offline: keep the model lists (so they're there when it returns) but mark ComfyUI not ready.
            if !imageOptions.isEmpty, StoryLogic.boolVal(imageOptions["ok"]) {
                var o = imageOptions
                o["ok"] = false
                imageOptions = o
            }
        }
    }

    var base: String {
        var s = (defaults.string(forKey: "lantern.base") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
    var token: String { SyncKeychain.readToken() ?? "" }
    var canPaint: Bool { !base.isEmpty && !token.isEmpty && URL(string: base) != nil }

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var mediaDir: URL {
        let d = docs.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    /// "/media/xxx.png" -> Documents/media/xxx.png ; "/media/characters/y.png" -> Documents/media/characters/y.png
    static func localURL(for ref: String) -> URL? {
        guard ref.hasPrefix("/media/") else { return nil }
        let rel = String(ref.dropFirst("/media/".count))
        guard !rel.isEmpty, !rel.contains("..") else { return nil }
        let url = mediaDir.appendingPathComponent(rel)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    // MARK: Fast cached decode (keeps scrolling / animations smooth)
    //
    // UIImage(contentsOfFile:) re-reads and re-decodes multi-megabyte ComfyUI PNGs every time a
    // SwiftUI body re-evaluates, which is what made scrolling and animations stutter. ImageIO's
    // thumbnailer decodes straight to a screen-sized bitmap once and caches it.

    private static let imageCache = NSCache<NSString, UIImage>()

    /// Cached, downsampled decode of a file on disk. `maxPixel` is the longest edge in points.
    static func decodedImage(path: String, maxPixel: CGFloat) -> UIImage? {
        guard maxPixel > 0 else { return nil }
        let key = "\(path)#\(Int(maxPixel))" as NSString
        if let hit = imageCache.object(forKey: key) { return hit }
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxPixel * UIScreen.main.scale),
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        let img = UIImage(cgImage: cg)
        imageCache.totalCostLimit = 128 * 1024 * 1024
        imageCache.setObject(img, forKey: key, cost: cg.bytesPerRow * cg.height)
        return img
    }

    /// Cached decode for a "/media/..." ref; pass `maxPixel` for big images (backgrounds, covers).
    static func uiImage(ref: String?, maxPixel: CGFloat = 0) -> UIImage? {
        guard let ref, let url = localURL(for: ref) else { return nil }
        return maxPixel > 0 ? decodedImage(path: url.path, maxPixel: maxPixel) : UIImage(contentsOfFile: url.path)
    }

    static func exists(_ ref: String?) -> Bool { localURL(for: ref ?? "") != nil }

    // MARK: PC requests

    private var session: URLSession {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 700
        cfg.timeoutIntervalForResource = 720
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg)
    }

    private func request(path: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest? {
        guard canPaint, let baseURL = URL(string: base) else { return nil }
        var req = URLRequest(url: baseURL.appendingPathComponent(path))
        req.httpMethod = method
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 700
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    func pcPost(_ path: String, _ body: [String: Any], timeout: TimeInterval = 700) async throws -> [String: Any] {
        guard var req = request(path: path, method: "POST", body: body) else {
            throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not signed in to your PC."])
        }
        req.timeoutInterval = timeout
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "PC returned HTTP \(http.statusCode)."])
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    func pcGet(_ path: String, timeout: TimeInterval = 25) async throws -> [String: Any] {
        guard var req = request(path: path, method: "GET", body: nil) else {
            throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not signed in to your PC."])
        }
        req.timeoutInterval = timeout
        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "PC returned HTTP \(http.statusCode)."])
        }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    /// Ask the PC to preload its chat model while the story screen is open (first reply after a
    /// paint otherwise pays Ollama's full cold-load delay). Fire-and-forget, rate-limited.
    private var lastWarmAt: TimeInterval = 0
    func warmPCModel(storyModel: String = "") {
        guard canPaint else { return }
        let now = Date().timeIntervalSince1970
        if now - lastWarmAt < 12 { return }
        lastWarmAt = now
        let m = storyModel.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: [String: Any] = m.isEmpty ? [:] : ["model": m]
        Task { _ = try? await pcPost("api/ollama/warm", body, timeout: 8) }
    }

    /// Download a /media/... file (characters are served pre-cut by the PC) into Documents/media.
    @discardableResult
    func downloadRef(_ ref: String, timeout: TimeInterval = 240) async -> Bool {
        guard ref.hasPrefix("/media/") else { return false }
        let rel = String(ref.dropFirst("/media/".count))
        guard !rel.isEmpty, !rel.contains(".."), canPaint else { return false }
        guard var req = request(path: "media/" + rel) else { return false }
        req.timeoutInterval = timeout
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { return false }
            // Validate + write off the main thread: CGImageSource creation doesn't decode pixels,
            // unlike UIImage(data:), so syncing sprites/backgrounds won't hitch the UI.
            let valid = await Task.detached(priority: .utility) { () -> Bool in
                guard data.count > 500,
                      let src = CGImageSourceCreateWithData(data as CFData, nil),
                      CGImageSourceGetCount(src) > 0 else { return false }
                return true
            }.value
            guard valid else { return false }
            let dest = Self.mediaDir.appendingPathComponent(rel)
            do {
                try await Task.detached(priority: .utility) {
                    try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: dest, options: .atomic)
                }.value
            } catch { return false }
            version += 1
            return true
        } catch { return false }
    }

    private func uniqueName(_ ext: String) -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12)) + "." + ext
    }

    func saveImageData(_ data: Data, ext: String, subdir: String = "") -> String? {
        let sub = subdir.isEmpty ? Self.mediaDir : Self.mediaDir.appendingPathComponent(subdir, isDirectory: true)
        try? FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
        let name = uniqueName(ext)
        let dest = sub.appendingPathComponent(name)
        guard (try? data.write(to: dest, options: .atomic)) != nil else { return nil }
        version += 1
        return subdir.isEmpty ? "/media/\(name)" : "/media/\(subdir)/\(name)"
    }

    func saveImage(_ image: UIImage, subdir: String = "", jpegQuality: CGFloat = 0.9) -> String? {
        guard let data = image.jpegData(compressionQuality: jpegQuality) else { return nil }
        return saveImageData(data, ext: "jpg", subdir: subdir)
    }

    /// PNG keeps the alpha channel of matted (transparent) character sprites.
    func savePNG(_ image: UIImage, subdir: String = "") -> String? {
        guard let data = image.pngData() else { return nil }
        return saveImageData(data, ext: "png", subdir: subdir)
    }

    /// Remove a plain white backdrop from an on-device character sprite: flood-fill near-white pixels
    /// from the image border (same idea as the PC/website cutout, simplified for generated sprites).
    nonisolated static func matteWhiteBackground(_ image: UIImage) -> UIImage? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, w * h < 6_000_000 else { return nil }
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        let bi = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: bi) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        func nearWhite(_ i: Int) -> Bool {
            let r = Int(px[i * 4]), g = Int(px[i * 4 + 1]), b = Int(px[i * 4 + 2]), a = Int(px[i * 4 + 3])
            if a < 16 { return true }
            let mn = min(r, g, b), mx = max(r, g, b)
            return mn >= 226 && (mx - mn) <= 26
        }
        var visited = [Bool](repeating: false, count: w * h)
        var stack = [Int]()
        func seed(_ i: Int) {
            if !visited[i] && nearWhite(i) {
                visited[i] = true
                stack.append(i)
            }
        }
        for x in 0..<w {
            seed(x)
            seed((h - 1) * w + x)
        }
        for y in 0..<h {
            seed(y * w)
            seed(y * w + w - 1)
        }
        while let i = stack.popLast() {
            px[i * 4] = 0; px[i * 4 + 1] = 0; px[i * 4 + 2] = 0; px[i * 4 + 3] = 0
            let x = i % w, y = i / w
            if x > 0 { seed(i - 1) }
            if x < w - 1 { seed(i + 1) }
            if y > 0 { seed(i - w) }
            if y < h - 1 { seed(i + w) }
        }
        guard let out = ctx.makeImage() else { return nil }
        return UIImage(cgImage: out)
    }

    // MARK: PC painting (B)

    func paintBackground(storyID: String, turnTS: Int, bgPrompt: String, sceneTag: String, force: Bool = false,
                         styleID: String = "") async -> (url: String, tier: String)? {
        guard canPaint, !bgPrompt.isEmpty else { return nil }
        var body: [String: Any] = [
            "story_id": storyID, "turn_ts": turnTS, "bg_prompt": bgPrompt, "scene_tag": sceneTag,
            "force": force, "save_prompt": false, "tier": "auto", "auto_advanced": true,
        ]
        // Phone-created stories aren't on the PC, so send the story's art style explicitly
        // (PC `_story_style` reads it from the server copy only when present).
        if !styleID.isEmpty { body["style_override"] = styleID }
        for (k, v) in selectedModels() { body[k] = v }
        if let auto = defaults.object(forKey: "lantern.autoAdvancedBg") as? Bool { body["auto_advanced"] = auto }
        do {
            let data = try await pcPost("api/background", body)
            guard StoryLogic.boolVal(data["ok"]), let url = data["url"] as? String, !url.isEmpty else { return nil }
            _ = await downloadRef(url)
            return (url, (data["tier"] as? String) ?? "standard")
        } catch { return nil }
    }

    /// Manual "Redo background" / "High-detail render" from the in-game scene panel (force repaint).
    /// `tier` mirrors the PC's `updateBackgroundFor`: "auto" for Redo, "advanced" for High-detail.
    func repaintBackground(storyID: String, turnTS: Int, bgPrompt: String, sceneTag: String,
                           tier: String = "auto", styleID: String = "") async -> (url: String, tier: String, fallback: Bool)? {
        guard canPaint, !bgPrompt.isEmpty else { return nil }
        var body: [String: Any] = [
            "story_id": storyID, "turn_ts": turnTS, "bg_prompt": bgPrompt, "scene_tag": sceneTag,
            "force": true, "save_prompt": true, "tier": tier, "auto_advanced": tier == "auto",
        ]
        if !styleID.isEmpty { body["style_override"] = styleID }
        for (k, v) in selectedModels() { body[k] = v }
        do {
            let data = try await pcPost("api/background", body)
            guard StoryLogic.boolVal(data["ok"]), let url = data["url"] as? String, !url.isEmpty else { return nil }
            _ = await downloadRef(url)
            return (url, (data["tier"] as? String) ?? "standard", StoryLogic.boolVal(data["fallback"]))
        } catch { return nil }
    }

    func paintCharacter(storyID: String, mood: String, guestID: String?, force: Bool = false,
                        draftName: String = "", draftRole: String = "", draftLook: String = "",
                        draftStyleID: String = "", allowDraft: Bool = true,
                        outfit: String = "") async -> (url: String, story: [String: Any]?)? {
        guard canPaint else { return nil }
        let outfitKey = outfit.trimmingCharacters(in: .whitespacesAndNewlines)
        var body: [String: Any] = ["story_id": storyID, "mood": mood, "force": force]
        if let guestID, !guestID.isEmpty { body["guest_id"] = guestID }
        // Outfit slots (story["character_outfits"][outfit]) are keyed and painted on the PC side.
        if !outfitKey.isEmpty { body["outfit"] = outfitKey }
        for (k, v) in selectedModels() { body[k] = v }
        do {
            let data = try await pcPost("api/character", body)
            if StoryLogic.boolVal(data["ok"]), let url = data["url"] as? String, !url.isEmpty {
                _ = await downloadRef(url)
                return (url, data["story"] as? [String: Any])
            }
            // /api/character needs the story to exist on the PC. Stories created on the phone
            // (or synced only to the phone) aren't there, so paint via the stateless creator
            // draft endpoint with the character description instead of leaving the beat spriteless.
            guard allowDraft, outfitKey.isEmpty,
                  StoryLogic.str(data["error"]).lowercased().contains("start a story"),
                  !(draftName.isEmpty && draftRole.isEmpty && draftLook.isEmpty) else { return nil }
            var draft: [String: Any] = [
                "name": draftName.isEmpty ? "The Stranger" : draftName,
                "role": draftRole.isEmpty ? "a mysterious stranger" : draftRole,
                "look": draftLook,
                "style_id": draftStyleID,
            ]
            for (k, v) in selectedModels() { draft[k] = v }
            let d2 = try await pcPost("api/character/draft", draft)
            guard StoryLogic.boolVal(d2["ok"]), let url2 = d2["url"] as? String, !url2.isEmpty else { return nil }
            _ = await downloadRef(url2)
            return (url2, nil)
        } catch { return nil }
    }

    // MARK: Zeta-style extras (event cuts, story recap, exports, remote media)

    /// POST /api/eventcut — paint the collectible event-cut illustration for a beat. Returns the
    /// downloaded "/media/eventcuts/..." ref plus the PC's updated gallery, or nil on any failure.
    func requestEventCut(storyID: String, turnTS: Int) async -> (url: String, gallery: [[String: Any]]?)? {
        guard canPaint, !storyID.isEmpty else { return nil }
        do {
            let data = try await pcPost("api/eventcut", ["story_id": storyID, "turn_ts": turnTS])
            guard StoryLogic.boolVal(data["ok"]), let url = data["url"] as? String, !url.isEmpty else { return nil }
            _ = await downloadRef(url, timeout: 90)
            return (url, data["gallery"] as? [[String: Any]])
        } catch { return nil }
    }

    /// POST /api/story/memory — write/refresh the story recap ("story bible"). The PC answers
    /// non-200 with `{"error": ...}`; surface that text so the sheet can show a graceful message.
    func storyMemory(storyID: String) async -> (memory: [String: Any]?, pinned: [String]?, error: String?) {
        guard var req = request(path: "api/story/memory", method: "POST", body: ["story_id": storyID]) else {
            return (nil, nil, "Connect to your PC first (Sync from PC on the start screen) so Lantern can write a recap.")
        }
        req.timeoutInterval = 240
        do {
            let (data, resp) = try await session.data(for: req)
            let obj = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
            if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
                let msg = StoryLogic.str(obj["error"])
                return (nil, nil, msg.isEmpty ? "PC returned HTTP \(http.statusCode)." : msg)
            }
            if let mem = obj["memory"] as? [String: Any], !mem.isEmpty {
                let pinned: [String]? = obj["pinned_facts"] == nil ? nil : StoryLogic.normalizePinnedFacts(obj["pinned_facts"])
                return (mem, pinned, nil)
            }
            let msg = StoryLogic.str(obj["error"])
            return (nil, nil, msg.isEmpty ? "The PC couldn't write a recap for this story yet." : msg)
        } catch {
            return (nil, nil, "Couldn't reach your PC to write the recap. Check that Lantern is running and you're on the same Wi-Fi.")
        }
    }

    /// GET a file from the PC with the session cookie (e.g. "api/story/export?id=...&format=html")
    /// and save it under the temp directory so the share sheet can hand it off. `path` may carry
    /// a query string, so the URL is built from the raw base instead of `appendingPathComponent`.
    func pcDownload(path: String) async -> URL? {
        guard canPaint, let url = URL(string: base + "/" + path) else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 300
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200, !data.isEmpty else { return nil }
            var name = "lantern-export"
            if let cd = http.value(forHTTPHeaderField: "Content-Disposition"),
               let fn = Self.filename(fromDisposition: cd) { name = fn }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lantern-exports", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(name)
            try data.write(to: dest, options: .atomic)
            return dest
        } catch { return nil }
    }

    /// GET /api/music: local story-music tracks available in the PC's data/music folder.
    func musicTracks() async -> [[String: Any]] {
        guard canPaint else { return [] }
        guard let r = try? await pcGet("api/music", timeout: 12) else { return [] }
        return (r["tracks"] as? [[String: Any]]) ?? []
    }

    /// Music tracks already downloaded to this phone (available even when the PC is offline).
    func localMusicNames() -> [String] {
        let dir = Self.mediaDir.appendingPathComponent("music", isDirectory: true)
        let files = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        return files.filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Download a local music track from the PC into Documents/media/music (plays locally after).
    func downloadMusic(name: String) async -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("..") else { return nil }
        let dir = Self.mediaDir.appendingPathComponent("music", isDirectory: true)
        let dest = dir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path) { return dest }
        guard canPaint, let enc = name.addingPercentEncoding(withAllowedCharacters: CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))),
              let url = URL(string: base + "/media/music/" + enc) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 120
        do {
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200, data.count > 200 else { return nil }
            try await Task.detached(priority: .utility) {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: dest, options: .atomic)
            }.value
            return dest
        } catch { return nil }
    }

    /// Pull a safe file name out of `attachment; filename="..."`.
    private static func filename(fromDisposition cd: String) -> String? {
        guard let r = cd.range(of: "filename=\"") else { return nil }
        let rest = cd[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        var raw = String(rest[..<end])
        for bad in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|"] { raw = raw.replacingOccurrences(of: bad, with: "_") }
        raw = raw.replacingOccurrences(of: "..", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        return raw.isEmpty ? nil : raw
    }

    /// Cached local image for a "/media/..." ref; fetches it from the PC first when it isn't on the phone yet.
    func fetchImage(ref: String, maxPixel: CGFloat = 0) async -> UIImage? {
        if let img = Self.uiImage(ref: ref, maxPixel: maxPixel) { return img }
        guard ref.hasPrefix("/media/"), canPaint else { return nil }
        _ = await downloadRef(ref, timeout: 60)
        return Self.uiImage(ref: ref, maxPixel: maxPixel)
    }

    func paintPresetCharacter(presetID: String) async -> String? {
        guard canPaint else { return nil }
        do {
            let data = try await pcPost("api/preset-character", ["preset_id": presetID])
            guard StoryLogic.boolVal(data["ok"]) else { return nil }
            var url = data["url"] as? String ?? ""
            if let chars = data["characters"] as? [String: Any], let c = chars["calm"] as? String, !c.isEmpty { url = c }
            guard !url.isEmpty else { return nil }
            _ = await downloadRef(url)
            return url
        } catch { return nil }
    }

    func paintCover(presetID: String) async -> String? {
        guard canPaint else { return nil }
        do {
            let data = try await pcPost("api/cover", ["preset_id": presetID])
            guard StoryLogic.boolVal(data["ok"]), let url = data["url"] as? String, !url.isEmpty else { return nil }
            _ = await downloadRef(url)
            return url
        } catch { return nil }
    }

    // MARK: Custom background (P8)

    static func downsample(_ image: UIImage, maxW: CGFloat = 1920, maxH: CGFloat = 1080) -> UIImage {
        let w = image.size.width, h = image.size.height
        guard w > 0, h > 0 else { return image }
        let scale = min(1.0, min(maxW / w, maxH / h))
        let nw = max(1, Int((w * scale).rounded())), nh = max(1, Int((h * scale).rounded()))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: nw, height: nh), format: fmt).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: nw, height: nh))
        }
    }

    /// PhotosPicker / Files image -> downsampled JPEG saved next to PC media; returns the "/media/..." ref.
    func saveCustomBackground(_ image: UIImage) -> String? {
        let small = Self.downsample(image)
        // Keep the file under the same /media/<name> scheme the PC uses for uploaded backgrounds.
        if let data = small.jpegData(compressionQuality: 0.88) {
            let name = uniqueName("jpg")
            let dest = Self.mediaDir.appendingPathComponent(name)
            if (try? data.write(to: dest, options: .atomic)) != nil {
                version += 1
                return "/media/\(name)"
            }
        }
        return nil
    }
}

// MARK: - On-device diffusion (A) — Apple ml-stable-diffusion Core ML package

@MainActor
final class OnDeviceImageEngine: ObservableObject {
    static let shared = OnDeviceImageEngine()

    @Published var busy = false
    @Published var progress: Double = 0
    @Published var status = ""

    static var modelDir: URL {
        let d = ImageStore.docs.appendingPathComponent("ImageModel", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    var isInstalled: Bool {
        let fm = FileManager.default
        let d = Self.modelDir
        let unet = fm.fileExists(atPath: d.appendingPathComponent("Unet.mlmodelc").path)
            || fm.fileExists(atPath: d.appendingPathComponent("UnetChunk1.mlmodelc").path)
        return unet && fm.fileExists(atPath: d.appendingPathComponent("TextEncoder.mlmodelc").path)
            && fm.fileExists(atPath: d.appendingPathComponent("VAEDecoder.mlmodelc").path)
            && fm.fileExists(atPath: d.appendingPathComponent("vocab.json").path)
            && fm.fileExists(atPath: d.appendingPathComponent("merges.txt").path)
    }

    /// Generate a 512x512 image with the Core ML pipeline installed in Documents/ImageModel.
    func generate(prompt: String, negative: String, seed: UInt32, steps: Int = 12) async -> UIImage? {
        guard isInstalled, !busy else { return nil }
        busy = true
        progress = 0
        status = "Loading on-device image model…"
        let dir = Self.modelDir
        let setProgress: (Double) -> Void = { v in
            Task { @MainActor in self.progress = v }
        }
        let cg: CGImage? = await Task.detached(priority: .userInitiated) {
            do {
                let cfg = MLModelConfiguration()
                cfg.computeUnits = .cpuAndNeuralEngine
                let pipeline = try StableDiffusionPipeline(resourcesAt: dir, controlNet: [], configuration: cfg,
                                                           disableSafety: true, reduceMemory: true)
                try pipeline.loadResources()
                var c = StableDiffusionPipeline.Configuration(prompt: prompt)
                c.negativePrompt = negative
                c.stepCount = steps
                c.guidanceScale = 6.5
                c.seed = seed
                c.imageCount = 1
                c.disableSafety = true
                c.schedulerType = .dpmSolverMultistepScheduler
                let imgs = try pipeline.generateImages(configuration: c) { p in
                    setProgress(Double(p.step + 1) / Double(max(1, p.stepCount)))
                    return true
                }
                return imgs.first ?? nil
            } catch {
                return nil
            }
        }.value
        busy = false
        status = ""
        guard let cg else { return nil }
        return UIImage(cgImage: cg)
    }

    /// Download the Core ML image model from the PC once (LPC: /api/ios/imgmodel files).
    func downloadFromPC() async -> String {
        guard ImageStore.shared.canPaint else { return "Sync with your PC first." }
        guard let baseURL = URL(string: ImageStore.shared.base) else { return "Bad PC address." }
        busy = true
        progress = 0
        defer { busy = false }
        do {
            let cfg = URLSessionConfiguration.default
            cfg.timeoutIntervalForRequest = 120
            let session = URLSession(configuration: cfg)
            var req = URLRequest(url: baseURL.appendingPathComponent("api/ios/imgmodel/info"))
            req.setValue("lantern_session=\(ImageStore.shared.token)", forHTTPHeaderField: "Cookie")
            let (data, resp) = try await session.data(for: req)
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
                  let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let files = info["files"] as? [[String: Any]], !files.isEmpty else {
                return "No on-device image model is hosted on the PC yet (put Core ML Stable Diffusion files in data/ios_imgmodel)."
            }
            let root = Self.modelDir
            let total = max(1, files.reduce(0) { $0 + (StoryLogic.intVal($1["size"]) ?? 0) })
            var done = 0
            for f in files {
                guard let rel = f["path"] as? String, !rel.isEmpty, !rel.contains("..") else { continue }
                status = "Downloading image model: \(rel)"
                var fr = URLRequest(url: baseURL.appendingPathComponent("api/ios/imgmodel/file"))
                fr.setValue("lantern_session=\(ImageStore.shared.token)", forHTTPHeaderField: "Cookie")
                fr.httpMethod = "POST"
                fr.setValue("application/json", forHTTPHeaderField: "Content-Type")
                fr.httpBody = try JSONSerialization.data(withJSONObject: ["path": rel])
                fr.timeoutInterval = 600
                let (fd, fresp) = try await session.data(for: fr)
                guard let fh = fresp as? HTTPURLResponse, fh.statusCode == 200 else { return "Download failed for \(rel)." }
                let dest = root.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try fd.write(to: dest, options: .atomic)
                done += StoryLogic.intVal(f["size"]) ?? fd.count
                progress = Double(done) / Double(total)
            }
            return "On-device image model installed (\(files.count) files)."
        } catch {
            return "Download failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Image director: picks PC art (B), then on-device (A), then plain backdrop

@MainActor
final class ImageDirector: ObservableObject {
    @Published var status = ""
    private var attempted: [String: Date] = [:]
    private var bgBusy = false
    private var charBusy = false

    /// True when this key has not been tried recently (failed paints/downloads retry after a pause
    /// instead of being given up for the whole session).
    private func shouldAttempt(_ key: String, cooldown: TimeInterval = 45) -> Bool {
        if let t = attempted[key], Date().timeIntervalSince(t) < cooldown { return false }
        attempted[key] = Date()
        return true
    }

    /// The background reference a beat should display: its own bg_image, else the last painted
    /// background of the same location from an earlier beat (PC `bgUrlForTurn`). Never the
    /// story's cover/latest background from another scene.
    private func beatBackgroundRef(story: [String: Any], beat: [String: Any]) -> String {
        let own = StoryLogic.str(beat["bg_image"])
        if !own.isEmpty { return own }
        let turns = (story["turns"] as? [[String: Any]]) ?? []
        guard let ts = StoryLogic.intVal(beat["ts"]),
              let idx = turns.firstIndex(where: { StoryLogic.intVal($0["ts"]) == ts }) else { return "" }
        func sceneKey(_ t: [String: Any]) -> String {
            let tag = StoryLogic.str(t["scene_tag"])
            return tag.isEmpty ? StoryLogic.str(t["scene_name"]) : tag
        }
        let tag = sceneKey(beat)
        if tag.isEmpty { return "" }
        var k = idx - 1
        while k >= 0 {
            let t = turns[k]
            if sceneKey(t) != tag { break }
            let bg = StoryLogic.str(t["bg_image"])
            if !bg.isEmpty { return bg }
            k -= 1
        }
        return ""
    }

    private let images = ImageStore.shared
    private let onDevice = OnDeviceImageEngine.shared

    func refresh(player: StoryPlayer, beat: [String: Any]?, force: Bool = false,
                 allowBackground: Bool = true, allowCharacter: Bool = true) {
        guard let beat else { return }
        let snapshot = player.story
        Task { await run(player: player, story: snapshot, beat: beat, force: force,
                         allowBackground: allowBackground, allowCharacter: allowCharacter) }
    }

    private func run(player: StoryPlayer, story: [String: Any], beat: [String: Any], force: Bool,
                     allowBackground: Bool, allowCharacter: Bool) async {
        let ts = StoryLogic.intVal(beat["ts"]) ?? 0
        // Painting outlives the story screen: results may only land if the same story is still open.
        let sid = StoryLogic.str(story["id"])
        // ---- Background ----
        let ref = beatBackgroundRef(story: story, beat: beat)
        if !ref.isEmpty {
            if !ImageStore.exists(ref), images.canPaint, shouldAttempt("dl|" + ref, cooldown: 30) {
                _ = await images.downloadRef(ref)
            }
        } else if allowBackground && !bgBusy {
            let prompt = StoryLogic.str(beat["bg_prompt"]).isEmpty ? StoryLogic.str(beat["scene_name"]) : StoryLogic.str(beat["bg_prompt"])
            if !prompt.isEmpty {
                let key = "bg|\(ts)|\(StoryLogic.str(beat["scene_tag"]))"
                if force || shouldAttempt(key, cooldown: 60) {
                    await paintBackground(player: player, story: story, beat: beat, ts: ts, prompt: prompt)
                }
            }
        }
        // ---- Character sprite ----
        guard allowCharacter, !charBusy else { return }
        let speaker = StoryLogic.str(beat["speaker"])
        let leadName = StoryLogic.str(story["character_name"])
        let styleID = StoryLogic.str(story["art_style_id"])
        let guests = (story["guests"] as? [[String: Any]]) ?? []
        var targetGuest: [String: Any]? = nil
        if !speaker.isEmpty && speaker.lowercased() != leadName.lowercased() {
            targetGuest = guests.first(where: { StoryLogic.str($0["name"]).lowercased() == speaker.lowercased() })
        }
        // PC `syncGuestStage`: a guest who just walked in (`arrive.id`) is on stage even silently.
        if targetGuest == nil, let arr = beat["arrive"] as? [String: Any] {
            let gid = StoryLogic.str(arr["id"])
            if !gid.isEmpty { targetGuest = guests.first(where: { StoryLogic.str($0["id"]) == gid }) }
        }
        let guestID: String? = targetGuest.map { StoryLogic.str($0["id"]) }
        var imagesMap: [String: Any] = guestID != nil ? ((targetGuest?["images"] as? [String: Any]) ?? [:])
                                                      : ((story["character_images"] as? [String: Any]) ?? [:])
        // Outfit-specific sprites win over the plain character_images when that outfit was painted.
        if guestID == nil {
            let outfit = StoryLogic.str(story["current_outfit"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !outfit.isEmpty, let slots = story["character_outfits"] as? [String: Any],
               let slot = slots[outfit] as? [String: Any],
               let oimgs = slot["images"] as? [String: Any], !oimgs.isEmpty {
                imagesMap = oimgs
            }
        }
        var targetName = leadName
        var draftRole = StoryLogic.str(story["character_role"])
        var draftLook = StoryLogic.str(story["character_look"])
        if let g = targetGuest {
            targetName = StoryLogic.str(g["name"])
            draftRole = StoryLogic.str(g["role"])
            draftLook = StoryLogic.str(g["look"])
        }
        // Windows never invents a new expression for a missing mood: it reuses the beat's mood
        // sprite, else calm, else any painted mood, else the base image. Only a character with NO
        // art at all gets its base `calm` portrait painted, once.
        var existingRefs: [String] = []
        for (_, v) in imagesMap { let s = StoryLogic.str(v); if !s.isEmpty { existingRefs.append(s) } }
        let baseRef = targetGuest != nil ? StoryLogic.str(targetGuest?["image"]) : StoryLogic.str(story["character_image"])
        if !baseRef.isEmpty { existingRefs.append(baseRef) }
        for ref in existingRefs {
            if !ImageStore.exists(ref), images.canPaint, shouldAttempt("dl|" + ref, cooldown: 30) {
                _ = await images.downloadRef(ref)
            }
        }
        if !existingRefs.isEmpty { return }
        let mood = "calm"
        let key = "char|\(guestID ?? "lead")|\(mood)|\(ts)"
        if !force && !shouldAttempt(key, cooldown: 60) { return }
        if images.canPaint {
            charBusy = true
            status = "Painting \(targetName.isEmpty ? "character" : targetName) on your PC\u{2026}"
            let sid = StoryLogic.str(story["id"])
            let presetID = StoryLogic.str(story["preset_id"])
            let isCustomStory = presetID.isEmpty || presetID == "custom"
            let res = await images.paintCharacter(storyID: sid, mood: mood, guestID: guestID, force: false,
                                                  draftName: targetName, draftRole: draftRole, draftLook: draftLook,
                                                  draftStyleID: styleID, allowDraft: imagesMap.isEmpty && isCustomStory)
            charBusy = false
            if let res {
                if player.storyID == sid {
                    player.applyCharacterImage(res.url, mood: mood, guestID: guestID, serverStory: res.story)
                }
                status = ""
                return
            }
        }
        // Fallback A: on-device small diffusion sprite.
        if onDevice.isInstalled {
            let look = draftLook
            let role = draftRole
            let prompt = "anime visual novel character portrait, upper body, plain pure white background, calm expression, \(targetName), \(role), \(look), single person, clean lineart"
            let negative = "multiple people, scenery, background, text, watermark, blurry"
            if let img = await onDevice.generate(prompt: prompt, negative: negative, seed: UInt32.random(in: 1...999999), steps: 10) {
                let cut: UIImage = await Task.detached(priority: .userInitiated) {
                    ImageStore.matteWhiteBackground(img) ?? img
                }.value
                if let ref = images.savePNG(cut, subdir: "characters"), player.storyID == sid {
                    player.applyCharacterImage(ref, mood: mood, guestID: guestID, serverStory: nil)
                }
            }
        }
        status = ""
    }

    private func paintBackground(player: StoryPlayer, story: [String: Any], beat: [String: Any], ts: Int, prompt: String) async {
        bgBusy = true
        defer { bgBusy = false }
        let sid = StoryLogic.str(story["id"])
        let tag = StoryLogic.str(beat["scene_tag"])
        let styleID = StoryLogic.str(story["art_style_id"])
        if images.canPaint {
            status = "Painting background on your PC\u{2026} (~30\u{2013}100 s)"
            if let res = await images.paintBackground(storyID: sid, turnTS: ts, bgPrompt: prompt, sceneTag: tag, force: false, styleID: styleID) {
                if player.storyID == sid {
                    player.setBackgroundImage(res.url, turnTS: ts, fromDirector: true, renderTier: res.tier)
                }
                status = ""
                return
            }
        }
        if onDevice.isInstalled {
            status = "Painting background on your phone\u{2026}"
            let style = StoryLogic.str(story["art_style"])
            let full = [prompt, style, "anime visual novel background, no people, empty scene, detailed"].filter { !$0.isEmpty }.joined(separator: ", ")
            let negative = "people, characters, figures, text, letters, signs, watermark, blurry"
            if let img = await onDevice.generate(prompt: full, negative: negative, seed: UInt32.random(in: 1...999999), steps: 12),
               let ref = images.saveImage(img, subdir: "ondevice"), player.storyID == sid {
                player.setBackgroundImage(ref, turnTS: ts, fromDirector: true)
            }
        }
        status = ""
    }
}
