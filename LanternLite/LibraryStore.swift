import Foundation

struct StorySummary: Identifiable, Codable, Hashable {
    var id: String
    var title: String
    var description: String?
    var accent: String?
    var palette: [String]?
    var character_name: String?
    var updated: Int?
    var turns: Int?
    var preset_id: String?
    var cover_image: String?
}

struct LibraryFile: Codable {
    var generated: Int?
    var stories: [StorySummary]?
    var covers: [String: String]?
}

/// Stories on the phone + sync from the PC Lantern server (stories, presets, covers, media).
@MainActor
final class LibraryStore: ObservableObject {
    @Published var stories: [StorySummary] = []
    @Published var presets: [[String: Any]] = []
    @Published var artStyles: [[String: Any]] = []
    @Published var coverURLs: [String: String] = [:]
    @Published var introsRaw: [String: Any] = [:]
    @Published var profile: [String: Any] = [:]
    static var profileURL: URL { docs.appendingPathComponent("profile.json") }
    @Published var busy = false
    @Published var status = ""
    @Published var error: String?

    private let defaults = UserDefaults.standard

    static var docs: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }
    static var storiesDir: URL {
        let d = docs.appendingPathComponent("Stories", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var mediaDir: URL {
        let d = docs.appendingPathComponent("media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var coversDir: URL {
        let d = mediaDir.appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static var libraryURL: URL { docs.appendingPathComponent("library.json") }

    var savedBase: String { defaults.string(forKey: "lantern.base") ?? "" }
    var savedToken: String { defaults.string(forKey: "lantern.token") ?? "" }

    init() {
        seedIfNeeded()
        loadLibraryMeta()
        loadProfileCache()
        reload()
    }

    // MARK: - PC profile (name, pronouns, avatar, accent, theme, font, opacity…)

    private func loadProfileCache() {
        if let data = try? Data(contentsOf: Self.profileURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let p = obj["profile"] as? [String: Any] {
            profile = p
            applyProfileDefaults(p)
        }
    }

    func applyProfileDefaults(_ p: [String: Any]? = nil) {
        let prof = p ?? profile
        guard !prof.isEmpty else { return }
        let d = UserDefaults.standard
        if let n = prof["name"] as? String, !n.isEmpty { d.set(n, forKey: "lantern.playerName") }
        if let pr = prof["pronouns"] as? String { d.set(pr, forKey: "lantern.pronouns") }
        if let acc = prof["accent"] as? String, !acc.isEmpty { d.set(acc, forKey: "lantern.accentHex") }
        if let av = prof["avatar"] as? String, !av.isEmpty {
            if av.hasPrefix("data:image/"), let comma = av.firstIndex(of: ","),
               let data = Data(base64Encoded: String(av[av.index(after: comma)...]), options: .ignoreUnknownCharacters),
               data.count > 100 {
                // PC profile picture uploaded as a photo (data URL): store it as the phone's avatar.jpg.
                let dir = Self.docs.appendingPathComponent("profile", isDirectory: true)
                try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                if (try? data.write(to: dir.appendingPathComponent("avatar.jpg"), options: .atomic)) != nil {
                    d.set("photo", forKey: "lantern.avatar")
                }
            } else {
                d.set(av, forKey: "lantern.avatar")
            }
        }
        if let im = prof["imageModel"] as? [String: Any] {
            d.set(StoryLogic.str(im["unet"]), forKey: "lantern.selectedUnet")
            d.set(StoryLogic.str(im["clip"]), forKey: "lantern.selectedClip")
            d.set(StoryLogic.str(im["vae"]), forKey: "lantern.selectedVae")
        }
        if let personas = prof["personas"] as? [[String: Any]], !personas.isEmpty {
            // The PC profile keeps persona portraits as data:image/...;base64 URLs. Decode them next to
            // the phone's own portraits (Documents/profile/<id>.<ext>) so the roster shows the same faces.
            let dir = Self.docs.appendingPathComponent("profile", isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var clean: [[String: String]] = []
            for p in personas {
                let id = StoryLogic.str(p["id"])
                if id.isEmpty { continue }
                var imgName = ""
                let raw = StoryLogic.str(p["image"])
                if raw.hasPrefix("data:image/"), let comma = raw.firstIndex(of: ",") {
                    let b64 = String(raw[raw.index(after: comma)...])
                    if let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters), data.count > 200 {
                        let ext = raw.hasPrefix("data:image/png") ? "png" : (raw.hasPrefix("data:image/webp") ? "webp" : "jpg")
                        let safe = id.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "..", with: "_")
                        let fname = safe + "." + ext
                        if (try? data.write(to: dir.appendingPathComponent(fname), options: .atomic)) != nil { imgName = fname }
                    }
                } else if !raw.isEmpty, FileManager.default.fileExists(atPath: dir.appendingPathComponent(raw).path) {
                    imgName = raw
                }
                clean.append(["id": id, "name": StoryLogic.str(p["name"]), "pronouns": StoryLogic.str(p["pronouns"]),
                              "desc": StoryLogic.str(p["desc"]), "image": imgName])
            }
            if !clean.isEmpty, let data = try? JSONSerialization.data(withJSONObject: clean) {
                // ProfileView reads/writes this key as Data (JSON) - keep the same format.
                d.set(data, forKey: "lantern.personas")
                d.set(StoryLogic.str(prof["activePersona"]), forKey: "lantern.activePersona")
            }
        }
        for (pk, lk) in [("storyColors", "lantern.storyColors"), ("bgMotion", "lantern.bgMotion")] {
            if let v = prof[pk] as? Bool { d.set(v, forKey: lk) }
        }
        if let f = prof["font"] as? String {
            let mapped = ["bold", "sans", "serif", "mono"].contains(f) ? f : (f == "serif" ? "serif" : "bold")
            d.set(mapped, forKey: "lantern.fontDesign")
        }
        if let ts = prof["textSize"] as? String {
            let label: String
            let size: Double
            switch ts {
            case "sm", "small": label = "small"; size = 14
            case "lg", "large": label = "large"; size = 19
            case "xl": label = "large"; size = 22
            default: label = "medium"; size = 16
            }
            d.set(label, forKey: "lantern.textSize")
            d.set(size, forKey: "lantern.fontSize")
        }
        if let sp = prof["typeSpeed"] as? String, ["slow", "normal", "fast", "instant"].contains(sp) {
            d.set(sp, forKey: "lantern.textSpeed")
        }
        if let op = prof["boxOpacity"] as? NSNumber {
            // PC stores a percentage (35..96 = 35%..96%); the phone box uses 0.15…0.95 opacity.
            let raw = op.doubleValue
            let frac = raw > 1.5 ? raw / 100.0 : raw
            d.set(min(0.95, max(0.15, frac)), forKey: "lantern.boxOpacity")
        }
        for (pk, lk) in [("inputAssist", "lantern.inputAssist"), ("autoBackgrounds", "lantern.autoBackgrounds"),
                         ("autoAdvancedBg", "lantern.autoAdvancedBg"), ("autoCharacter", "lantern.autoCharacters"),
                         ("showChoices", "lantern.showChoices")] {
            if let v = prof[pk] as? Bool { d.set(v, forKey: lk) }
        }
        // PC "theme" is really the backdrop mood chip: dusk / ember / forest / ocean / ink / gray / black.
        if let th = prof["theme"] as? String {
            let moodVal = ["dusk", "ember", "forest", "ocean", "ink", "gray", "black"].contains(th) ? th : "dusk"
            d.set(moodVal, forKey: "lantern.mood")
            d.set((moodVal == "gray" || moodVal == "black") ? moodVal : "glass", forKey: "lantern.theme")
        }
    }

    /// Pull the shared profile from the PC. Unless `force` is set, a profile with the same
    /// `updated` stamp as last time is ignored so settings changed on the phone are not reverted
    /// on every launch (Sync / Done pushes keep both sides in step).
    func fetchProfile(force: Bool = false) async {
        let base = normalize(savedBase.isEmpty ? "http://192.168.1.186:7777" : savedBase)
        guard !savedToken.isEmpty, let baseURL = URL(string: base) else { return }
        guard let data = try? await pcGet(base: baseURL, path: "api/profile", token: savedToken),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = obj["profile"] as? [String: Any] else { return }
        let updated = StoryLogic.intVal(obj["updated"]) ?? 0
        if !force, updated > 0, updated == defaults.integer(forKey: "lantern.profileUpdated"), !profile.isEmpty {
            return
        }
        profile = p
        if let raw = try? JSONSerialization.data(withJSONObject: ["profile": p], options: [.prettyPrinted]) {
            try? raw.write(to: Self.profileURL, options: .atomic)
        }
        applyProfileDefaults(p)
        if updated > 0 { defaults.set(updated, forKey: "lantern.profileUpdated") }
    }

    /// Save the shared profile to the PC (server replaces the whole profile dict, so callers
    /// merge their changed fields into the last synced profile first).
    func pushProfile(_ p: [String: Any]) async {
        guard !p.isEmpty, !savedToken.isEmpty else { return }
        do {
            let r = try await ImageStore.shared.pcPost("api/profile", ["profile": p], timeout: 20)
            guard StoryLogic.boolVal(r["ok"]) else { return }
            profile = p
            if let updated = StoryLogic.intVal(r["updated"]), updated > 0 {
                defaults.set(updated, forKey: "lantern.profileUpdated")
            }
            if let raw = try? JSONSerialization.data(withJSONObject: ["profile": p], options: [.prettyPrinted]) {
                try? raw.write(to: Self.profileURL, options: .atomic)
            }
        } catch { /* PC offline: keep the settings on the phone only */ }
    }

    private func seedIfNeeded() {
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(atPath: Self.storiesDir.path),
           files.contains(where: { $0.hasSuffix(".json") }) { return }
        if let url = Bundle.main.url(forResource: "SeedStory", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = d["id"] as? String {
            let copy = Self.storiesDir.appendingPathComponent(id + ".json")
            try? data.write(to: copy, options: .atomic)
        }
    }

    /// Presets + art styles + cover map: from synced library.json, else the bundled presets.json.
    private func loadLibraryMeta() {
        var obj: [String: Any]?
        if let data = try? Data(contentsOf: Self.libraryURL),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            obj = d
        } else if let url = Bundle.main.url(forResource: "Presets", withExtension: "json"),
                  let data = try? Data(contentsOf: url),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            obj = d
        }
        if let obj {
            // Two shapes: the bundled Presets.json has { presets: [...], art_styles: [...] } at the
            // top level, while the sync bundle (/api/ios/library) embeds the whole PC presets.json
            // under "presets": { presets: [...], art_styles: [...] }. Support both.
            if let nested = obj["presets"] as? [String: Any] {
                presets = (nested["presets"] as? [[String: Any]]) ?? []
                artStyles = (nested["art_styles"] as? [[String: Any]]) ?? ((obj["art_styles"] as? [[String: Any]]) ?? [])
            } else {
                presets = (obj["presets"] as? [[String: Any]]) ?? []
                artStyles = (obj["art_styles"] as? [[String: Any]]) ?? []
            }
            if let c = obj["covers"] as? [String: String] {
                coverURLs = c
            } else if let c = (obj["covers"] as? [String: Any])?["covers"] as? [String: String] {
                coverURLs = c
            }
            introsRaw = (obj["intros"] as? [String: Any]) ?? [:]
        }
    }

    private func presetSlot(_ presetID: String) -> [String: Any] {
        guard let presets = introsRaw["presets"] as? [String: Any],
              let slot = presets[presetID] as? [String: Any] else { return [:] }
        return slot
    }

    /// Remembered starter-story opening for this player (same key format as server _player_key).
    func introFor(presetID: String, playerName: String, pronouns: String = "") -> (turn: [String: Any], bg: String)? {
        let key = playerName.trimmingCharacters(in: .whitespaces).lowercased() + "|" + pronouns.trimmingCharacters(in: .whitespaces).lowercased()
        guard let intros = presetSlot(presetID)["intros"] as? [String: Any],
              let entry = intros[key] as? [String: Any],
              let turn = entry["turn"] as? [String: Any], !turn.isEmpty else { return nil }
        return (turn, (entry["bg_image"] as? String) ?? "")
    }

    /// Cached character sprites for a starter story from earlier PC plays.
    func cachedPresetCharacter(presetID: String) -> [String: String] {
        guard let imgs = presetSlot(presetID)["character_images"] as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in imgs {
            if let s = v as? String, !s.isEmpty { out[k] = s }
        }
        return out
    }

    func coverFile(_ presetID: String) -> URL? {
        guard let path = coverURLs[presetID] else { return nil }
        let name = (path as NSString).lastPathComponent
        let url = Self.coversDir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func reload() {
        var out: [StorySummary] = []
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: Self.storiesDir, includingPropertiesForKeys: nil) {
            for url in files where url.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: url),
                      let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = d["id"] as? String else { continue }
                let desc = (d["description"] as? String) ?? ""
                out.append(StorySummary(
                    id: id,
                    title: d["title"] as? String ?? "Untitled",
                    description: desc.isEmpty ? (d["premise"] as? String ?? "") : desc,
                    accent: d["accent"] as? String,
                    palette: d["palette"] as? [String],
                    character_name: d["character_name"] as? String,
                    updated: d["updated"] as? Int ?? 0,
                    turns: (d["turns"] as? [[String: Any]])?.count ?? 0,
                    preset_id: d["preset_id"] as? String,
                    cover_image: d["cover_image"] as? String))
            }
        }
        stories = out.sorted { ($0.updated ?? 0) > ($1.updated ?? 0) }
    }

    func storyDict(id: String) -> [String: Any]? {
        let url = Self.storiesDir.appendingPathComponent(id + ".json")
        guard let data = try? Data(contentsOf: url),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return d
    }

    /// Save a story dict (new story / updated meta) into Documents/Stories.
    func storeStory(_ story: [String: Any]) {
        guard let id = story["id"] as? String,
              let data = try? JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted]) else { return }
        try? data.write(to: Self.storiesDir.appendingPathComponent(id + ".json"), options: .atomic)
        reload()
    }

    /// Delete one saved story from the phone (server.py DELETE /api/game equivalent).
    func deleteStory(id: String) {
        guard !id.isEmpty else { return }
        try? FileManager.default.removeItem(at: Self.storiesDir.appendingPathComponent(id + ".json"))
        reload()
    }

    private func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if !s.lowercased().hasPrefix("http") { s = "http://" + s }
        return s
    }

    /// Sign in (passcode) -> grab /api/ios/library -> save every PC story JSON locally + covers.
    func sync(baseURL rawBase: String, passcode: String) async {
        guard !busy else { return }
        busy = true
        error = nil
        status = "Signing in to your PC…"
        defer { busy = false }
        let base = normalize(rawBase.isEmpty ? (savedBase.isEmpty ? "http://192.168.1.186:7777" : savedBase) : rawBase)
        guard let baseURL = URL(string: base) else { error = "That server address doesn't look right."; return }
        var token = ""
        do {
            var req = URLRequest(url: baseURL.appendingPathComponent("api/auth/login"))
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: ["password": passcode, "remember": true])
            req.timeoutInterval = 20
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard let http = resp as? HTTPURLResponse else { throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "No response from the PC."]) }
            guard http.statusCode == 200 else {
                var msg = "Sign in failed (\(http.statusCode))."
                if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let e = j["error"] as? String { msg = e }
                throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
            }
            if let sc = http.value(forHTTPHeaderField: "Set-Cookie"),
               let part = sc.components(separatedBy: ";").first(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("lantern_session=") }) {
                token = String(part.trimmingCharacters(in: .whitespaces).dropFirst("lantern_session=".count))
            }
            if token.isEmpty { throw NSError(domain: "Lantern", code: 2, userInfo: [NSLocalizedDescriptionKey: "Signed in but no session came back."]) }
        } catch {
            self.error = error.localizedDescription
            status = ""
            return
        }
        defaults.set(base, forKey: "lantern.base")
        defaults.set(token, forKey: "lantern.token")
        await fetchProfile(force: true)

        do {
            status = "Loading your library…"
            let libData = try await pcGet(base: baseURL, path: "api/ios/library", token: token)
            guard let j = try? JSONSerialization.jsonObject(with: libData) as? [String: Any],
                  let list = j["stories"] as? [[String: Any]] else {
                throw NSError(domain: "Lantern", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unexpected library response from the PC."])
            }
            try? libData.write(to: Self.libraryURL, options: .atomic)
            loadLibraryMeta()
            var imported = 0
            for (i, s) in list.enumerated() {
                guard let sid = s["id"] as? String, !sid.isEmpty else { continue }
                status = "Importing stories \(i + 1)/\(list.count)…"
                do {
                    let sd = try await pcGet(base: baseURL, path: "api/game?id=\(sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? sid)", token: token)
                    if let obj = try? JSONSerialization.jsonObject(with: sd) as? [String: Any],
                       let story = obj["story"] as? [String: Any] {
                        let dest = Self.storiesDir.appendingPathComponent(sid + ".json")
                        let storyData = try JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted])
                        try? storyData.write(to: dest, options: .atomic)
                        imported += 1
                    }
                } catch { /* skip a story that fails */ }
            }
            // Cover thumbnails for the starter cards (cached in Documents/media/covers).
            let covers = coverURLs
            var gotCovers = 0
            for (pid, path) in covers {
                let name = (path as NSString).lastPathComponent
                let dest = Self.coversDir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: dest.path) { gotCovers += 1; continue }
                if let data = try? await pcGet(base: baseURL, path: path.hasPrefix("/") ? String(path.dropFirst()) : path, token: token) {
                    try? data.write(to: dest, options: .atomic)
                    gotCovers += 1
                }
                _ = pid
            }
            reload()
            status = "Synced \(imported) stor\(imported == 1 ? "y" : "ies") + \(gotCovers) cover\(gotCovers == 1 ? "" : "s") from your PC."
        } catch {
            self.error = error.localizedDescription
            status = ""
        }
    }

    private func pcGet(base: URL, path: String, token: String) async throws -> Data {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") { baseStr.removeLast() }
        guard let url = URL(string: baseStr + "/" + path) else {
            throw NSError(domain: "Lantern", code: 6, userInfo: [NSLocalizedDescriptionKey: "Bad PC address."])
        }
        var req = URLRequest(url: url)
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 30
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "PC returned HTTP \(http.statusCode) for \(path)."])
        }
        return data
    }
}
