import Foundation
import Security
import AVFoundation
import Darwin

/// Keychain storage for the PC passcode so the app can auto-sync on launch without asking again.
enum SyncKeychain {
    private static let service = "local.lantern.lite.sync"
    private static let account = "pcPasscode"
    private static let tokenAccount = "pcSessionToken"

    private static func saveRaw(_ account: String, _ value: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    private static func readRaw(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    private static func deleteRaw(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }

    static func save(_ value: String) { saveRaw(account, value) }
    static func read() -> String? { readRaw(account) }
    static func delete() { deleteRaw(account) }

    /// Session token lives in Keychain (never plaintext UserDefaults). Legacy copies are migrated on read.
    static func saveToken(_ value: String) {
        let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if v.isEmpty { deleteRaw(tokenAccount) } else { saveRaw(tokenAccount, v) }
        UserDefaults.standard.removeObject(forKey: "lantern.token")
    }
    static func readToken() -> String? {
        if let t = readRaw(tokenAccount), !t.isEmpty { return t }
        if let legacy = UserDefaults.standard.string(forKey: "lantern.token"), !legacy.isEmpty {
            saveRaw(tokenAccount, legacy)
            UserDefaults.standard.removeObject(forKey: "lantern.token")
            return legacy
        }
        return nil
    }
    static func deleteToken() {
        deleteRaw(tokenAccount)
        UserDefaults.standard.removeObject(forKey: "lantern.token")
    }
}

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
    /// Lowercased search haystack per saved story, built during `reload()` so typing in the
    /// saved-stories search box never re-reads every story JSON from disk on each keystroke.
    var searchHay: [String: String] = [:]
    @Published var presets: [[String: Any]] = []
    @Published var artStyles: [[String: Any]] = []
    @Published var coverURLs: [String: String] = [:]
    @Published var introsRaw: [String: Any] = [:]
    @Published var profile: [String: Any] = [:]
    static var profileURL: URL { docs.appendingPathComponent("profile.json") }
    @Published var busy = false
    @Published var status = ""
    @Published var error: String?
    /// Set when auto-sync fails because of the passcode / PC address: the pairing card reappears
    /// so the phone can be re-paired instead of failing silently every 20 s.
    @Published var syncNeedsRepair = false

    private let defaults = UserDefaults.standard
    private var lastAutoSync = Date.distantPast
    private var pushTasks: [String: Task<Void, Never>] = [:]
    private var pushGen: [String: Int] = [:]
    private var draftPushTask: Task<Void, Never>?

    /// True once the phone has connected to the PC at least once (address + token + remembered passcode):
    /// the UI can then hide the manual pairing card and stay fully automatic.
    var hasSyncCredentials: Bool {
        !savedBase.isEmpty && !savedToken.isEmpty
    }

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
    /// Starter-story opening beats + backgrounds generated on this phone (merged under the PC's
    /// synced preset_intros.json so replays reuse them instead of rewriting/repainting).
    static var localIntrosURL: URL { docs.appendingPathComponent("intros_local.json") }

    var savedBase: String { defaults.string(forKey: "lantern.base") ?? "" }
    var savedToken: String { SyncKeychain.readToken() ?? "" }

    /// Full sign-out: token, PC address, remembered passcode and sync bookkeeping are all removed
    /// so the 20 s auto-sync cannot silently log back in.
    func signOut() {
        SyncKeychain.deleteToken()
        SyncKeychain.delete()
        defaults.removeObject(forKey: "lantern.base")
        defaults.removeObject(forKey: "lantern.syncedStoryIDs")
        defaults.removeObject(forKey: "lantern.pendingDeletes")
        defaults.removeObject(forKey: "lantern.profileUpdated")
        defaults.removeObject(forKey: "lantern.profileDirty")
        pushTasks.values.forEach { $0.cancel() }
        pushTasks.removeAll()
        pushGen.removeAll()
        draftPushTask?.cancel()
        draftPushTask = nil
        defaults.removeObject(forKey: StudioDraftSync.syncedKey)
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        syncNeedsRepair = false
        busy = false
        status = ""
        error = nil
        lastAutoSync = .distantPast
    }

    /// True when a sync error means the pairing itself is wrong (passcode changed / rejected),
    /// as opposed to a transient network drop or timeout that should just retry next auto-sync.
    private func isPairingFailure(_ error: Error) -> Bool {
        let ns = error as NSError
        if ns.domain == "Lantern" {
            return ns.code == 2 || ns.code == 401 || ns.code == 403
        }
        return false
    }

    /// True when the story was deleted on the phone (tombstone queued or its file is gone):
    /// an in-flight beat / paint finishing afterwards must not resurrect it.
    func isStoryTombstoned(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        let pend = pendingDeletes
        if pend.contains(id) || pend.contains("__ALL__") { return true }
        return !FileManager.default.fileExists(atPath: Self.storiesDir.appendingPathComponent(id + ".json").path)
    }

    init() {
        seedIfNeeded()
        #if DEBUG
        // Simulator screenshot loop: `-lantern.uitest 1` seeds the fixture story + placeholder art
        // so every screen can be captured offline (no PC, no model). Never compiled into Release.
        if ProcessInfo.processInfo.arguments.contains("-lantern.uitest") { Self.seedUITestFixtures() }
        #endif
        loadLibraryMeta()
        loadProfileCache()
        reload()
    }

    #if DEBUG
    static func seedUITestFixtures() {
        let fm = FileManager.default
        let docs = Self.docs
        if let src = Bundle.main.url(forResource: "UITestStory", withExtension: "json"),
           let data = try? Data(contentsOf: src) {
            try? fm.createDirectory(at: Self.storiesDir, withIntermediateDirectories: true)
            try? data.write(to: Self.storiesDir.appendingPathComponent("uitest000001.json"), options: .atomic)
        }
        // Extra rich custom story for the Story Studio edit / Create intro screenshot pass.
        if ProcessInfo.processInfo.arguments.contains("-lantern.uitest.studio"),
           let src = Bundle.main.url(forResource: "UITestStudioStory", withExtension: "json"),
           let data = try? Data(contentsOf: src) {
            try? fm.createDirectory(at: Self.storiesDir, withIntermediateDirectories: true)
            try? data.write(to: Self.storiesDir.appendingPathComponent("uiteststudio1.json"), options: .atomic)
        }
        let media: [(String, String, String)] = [
            ("uitest_bg.png", "uitest_bg.png", "backgrounds"),
            ("uitest_cover.png", "uitest_cover.png", "backgrounds"),
            ("uitest_char.png", "uitest_char.png", "characters"),
        ]
        for (bundleName, file, sub) in media {
            guard let src = Bundle.main.url(forResource: bundleName, withExtension: nil) else { continue }
            let dir = Self.mediaDir.appendingPathComponent(sub, isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let dest = dir.appendingPathComponent(file)
            try? fm.removeItem(at: dest)
            try? fm.copyItem(at: src, to: dest)
        }
    }
    #endif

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
                let existing = d.string(forKey: "lantern.avatarFile") ?? ""
                if !existing.isEmpty,
                   let old = try? Data(contentsOf: dir.appendingPathComponent(existing)), old == data {
                    // Same photo as last time: reuse the file instead of writing a duplicate.
                    d.set("photo", forKey: "lantern.avatar")
                } else {
                    let tag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
                    let fname = "avatar-" + tag + ".jpg"
                    if (try? data.write(to: dir.appendingPathComponent(fname), options: .atomic)) != nil {
                        d.set("photo", forKey: "lantern.avatar")
                        d.set(fname, forKey: "lantern.avatarFile")
                        // Drop the replaced avatar file so old photos don't pile up in Documents/profile.
                        if !existing.isEmpty, existing != fname, existing.hasPrefix("avatar-") {
                            try? FileManager.default.removeItem(at: dir.appendingPathComponent(existing))
                        }
                    }
                }
            } else {
                // Emoji avatars were removed: any non-photo value falls back to the initial.
                d.set("", forKey: "lantern.avatar")
            }
        }
        if let im = prof["imageModel"] as? [String: Any] {
            d.set(StoryLogic.str(im["engine"]) == "noobai" ? "noobai" : "anima", forKey: "lantern.selectedEngine")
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
                        let existingFiles = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                        if let same = existingFiles.first(where: { $0 == safe + "." + ext || $0.hasPrefix(safe + "-") }),
                           let old = try? Data(contentsOf: dir.appendingPathComponent(same)), old == data {
                            imgName = same
                        } else {
                            // Content-unique name: a changed portrait gets a new path so the decoded-image cache can't serve the old face.
                            let tag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
                            let fname = safe + "-" + tag + "." + ext
                            if (try? data.write(to: dir.appendingPathComponent(fname), options: .atomic)) != nil {
                                imgName = fname
                                // Remove the replaced generated portrait(s) for this persona (only generated
                                // names: <safe>.<ext> or <safe>-<8 hex>.<ext>), never another persona's file.
                                for old in existingFiles where old != fname {
                                    var matches = old == safe + "." + ext
                                    if !matches && old.hasPrefix(safe + "-") {
                                        let rest = old.dropFirst(safe.count + 1)
                                        let parts = rest.split(separator: ".", maxSplits: 1)
                                        matches = parts.count == 2 && parts[0].count == 8
                                            && parts[0].allSatisfy { $0.isHexDigit } && String(parts[1]) == ext
                                    }
                                    if matches { try? FileManager.default.removeItem(at: dir.appendingPathComponent(old)) }
                                }
                            }
                        }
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
        if let raw = prof["statusFields"] as? [String] {
            let picked = StoryLogic.normalizeStatusFields(raw.joined(separator: ","))
            d.set(picked.joined(separator: ","), forKey: "lantern.statusFields")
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
                         ("showChoices", "lantern.showChoices"), ("quickChoices", "lantern.quickChoices"),
                         ("ambientAudio", "lantern.ambientAudio")] {
            if let v = prof[pk] as? Bool { d.set(v, forKey: lk) }
        }
        // PC semantics: `weatherFx !== false`, so a profile without the key means "on".
        d.set((prof["weatherFx"] as? Bool) ?? true, forKey: "lantern.weatherFx")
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
        // If settings were changed on the phone while the PC was unreachable, push those first;
        // never overwrite a local change that hasn't made it to the PC yet.
        if defaults.bool(forKey: "lantern.profileDirty"), !profile.isEmpty {
            await pushProfile(profile)
            if defaults.bool(forKey: "lantern.profileDirty") { return }
        }
        guard !savedBase.isEmpty, !savedToken.isEmpty else { return }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return }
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
        defaults.set(false, forKey: "lantern.profileDirty")
    }

    /// Save the shared profile to the PC (server replaces the whole profile dict, so callers
    /// merge their changed fields into the last synced profile first). The phone copy is always
    /// updated locally; if the PC is offline a dirty flag makes auto-sync push it later.
    func pushProfile(_ p: [String: Any]) async {
        guard !p.isEmpty else { return }
        profile = p
        if let raw = try? JSONSerialization.data(withJSONObject: ["profile": p], options: [.prettyPrinted]) {
            try? raw.write(to: Self.profileURL, options: .atomic)
        }
        defaults.set(true, forKey: "lantern.profileDirty")
        guard !savedToken.isEmpty else { return }
        do {
            let r = try await ImageStore.shared.pcPost("api/profile", ["profile": p], timeout: 20)
            guard StoryLogic.boolVal(r["ok"]) else { return }
            if let updated = StoryLogic.intVal(r["updated"]), updated > 0 {
                defaults.set(updated, forKey: "lantern.profileUpdated")
            }
            defaults.set(false, forKey: "lantern.profileDirty")
        } catch { /* PC offline: keep the settings on the phone; auto-sync retries */ }
    }

    // MARK: - Background story push + delete tombstones (phone -> PC)

    /// Called from StoryPlayer.save(touch: true): upload the story JSON to the PC shortly after
    /// it changes, debounced per story so rapid autosaves send only the latest copy.
    func queueStoryPush(_ story: [String: Any]) {
        guard let id = story["id"] as? String, !id.isEmpty, hasSyncCredentials else { return }
        pushTasks[id]?.cancel()
        let copy = story
        let gen = (pushGen[id] ?? 0) + 1
        pushGen[id] = gen
        pushTasks[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if Task.isCancelled { return }
            guard let self else { return }
            // A direct push (e.g. before a PC-dependent event-cut/memory/outfit call) superseded
            // this debounce: never send the older copy afterwards.
            guard self.pushGen[id] == gen else { return }
            _ = await self.postStory(copy)
            // Only clear the handle if no newer push replaced this one while it was in flight.
            if self.pushGen[id] == gen { self.pushTasks[id] = nil }
        }
    }

    /// Cancel any pending debounced push for this story, then upload the story immediately.
    /// Used before PC-dependent calls (event-cut, memory, outfit paint) that read the PC copy.
    @discardableResult
    func pushStoryNow(_ story: [String: Any]) async -> Bool {
        if let id = story["id"] as? String, !id.isEmpty {
            pushGen[id] = (pushGen[id] ?? 0) + 1
            pushTasks[id]?.cancel()
            pushTasks[id] = nil
        }
        return await postStory(story)
    }

    private func postStory(_ story: [String: Any]) async -> Bool {
        guard !savedBase.isEmpty, !savedToken.isEmpty else { return false }
        if let sid = story["id"] as? String {
            let pend = pendingDeletes
            if pend.contains(sid) || pend.contains("__ALL__") { return false } // deleted meanwhile: never resurrect
        }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return false }
        do {
            let r = try await pcPost(base: baseURL, path: "api/ios/story", token: savedToken,
                                     body: ["story": story], timeout: 25)
            return StoryLogic.boolVal(r["ok"])
        } catch { return false }
    }

    private var pendingDeletes: Set<String> {
        get { Set(defaults.stringArray(forKey: "lantern.pendingDeletes") ?? []) }
        set { defaults.set(Array(newValue), forKey: "lantern.pendingDeletes") }
    }

    private func addPendingDelete(_ id: String) {
        var set = pendingDeletes
        set.insert(id)
        pendingDeletes = set
    }

    /// Push queued phone deletions to the PC; safe to call repeatedly.
    func flushPendingDeletes() async {
        var set = pendingDeletes
        guard !set.isEmpty, !savedBase.isEmpty, !savedToken.isEmpty else { return }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return }
        if set.contains("__ALL__") {
            if (try? await pcDelete(base: baseURL, path: "api/games", token: savedToken)) == true {
                set.removeAll()
                pendingDeletes = set
                return
            }
        }
        for id in Array(set) where id != "__ALL__" {
            let enc = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
            if (try? await pcDelete(base: baseURL, path: "api/game?id=\(enc)", token: savedToken)) == true {
                set.remove(id)
            }
        }
        pendingDeletes = set
    }

    private func pcDelete(base: URL, path: String, token: String) async throws -> Bool {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") { baseStr.removeLast() }
        guard let url = URL(string: baseStr + "/" + path) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "DELETE"
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = 20
        let (_, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse else { return false }
        return http.statusCode == 200
    }

    private func seedIfNeeded() {
        // The bundled demo story is installed at most once per install (deleting it must not
        // bring it back on the next launch, and it is never auto-uploaded to the PC).
        if defaults.bool(forKey: "lantern.seedInstalled") { return }
        defaults.set(true, forKey: "lantern.seedInstalled")
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(atPath: Self.storiesDir.path),
           files.contains(where: { $0.hasSuffix(".json") }) { return }
        if let url = Bundle.main.url(forResource: "SeedStory", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let id = d["id"] as? String {
            let copy = Self.storiesDir.appendingPathComponent(id + ".json")
            if (try? data.write(to: copy, options: .atomic)) != nil {
                defaults.set(id, forKey: "lantern.seedStoryID")
            }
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
            if let c = obj["covers"] as? [String: String] ?? (obj["covers"] as? [String: Any])?["covers"] as? [String: String] {
                // Keep phone-cached thumbnails whose files are still on disk even when the PC's
                // cover map is missing entries (e.g. its cover cache was cleared): syncing must
                // never wipe thumbnails that already exist on the phone.
                var merged: [String: String] = [:]
                for (pid, path) in coverURLs {
                    let name = (path as NSString).lastPathComponent
                    if FileManager.default.fileExists(atPath: Self.coversDir.appendingPathComponent(name).path) {
                        merged[pid] = path
                    }
                }
                for (pid, path) in c { merged[pid] = path }
                coverURLs = merged
                coverFileCache.removeAll(); coverFileMiss.removeAll()
            }
            introsRaw = (obj["intros"] as? [String: Any]) ?? [:]
        }
        introsRaw = mergeLocalIntros(into: introsRaw)
    }

    // MARK: Local starter-intro cache (server.py preset_cache_store_intro / _store_bg equivalent)

    private static func introPlayerKey(_ name: String, _ pronouns: String) -> String {
        name.trimmingCharacters(in: .whitespaces).lowercased() + "|" + pronouns.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private func readLocalIntros() -> [String: Any] {
        if let data = try? Data(contentsOf: Self.localIntrosURL),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let presets = d["presets"] as? [String: Any] {
            return presets
        }
        return [:]
    }

    private func writeLocalIntros(_ presets: [String: Any]) {
        let doc: [String: Any] = ["presets": presets]
        if let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted]) {
            try? data.write(to: Self.localIntrosURL, options: .atomic)
        }
    }

    /// Fill gaps in the synced intros with phone-generated openings/backgrounds (PC values win
    /// where they exist, except a missing background is filled from the local cache).
    private func mergeLocalIntros(into base: [String: Any]) -> [String: Any] {
        let lpres = readLocalIntros()
        guard !lpres.isEmpty else { return base }
        var out = base
        var pres = (out["presets"] as? [String: Any]) ?? [:]
        for (pid, lv) in lpres {
            guard let lslot = lv as? [String: Any],
                  let lintros = lslot["intros"] as? [String: Any], !lintros.isEmpty else { continue }
            var slot = (pres[pid] as? [String: Any]) ?? [:]
            var intros = (slot["intros"] as? [String: Any]) ?? [:]
            for (key, lev) in lintros {
                guard let le = lev as? [String: Any] else { continue }
                var entry = (intros[key] as? [String: Any]) ?? [:]
                if ((entry["turn"] as? [String: Any])?.isEmpty ?? true),
                   let t = le["turn"] as? [String: Any], !t.isEmpty {
                    entry["turn"] = t
                }
                let ebg = entry["bg_image"] as? String ?? ""
                if ebg.isEmpty, let lbg = le["bg_image"] as? String, !lbg.isEmpty {
                    entry["bg_image"] = lbg
                }
                if entry["updated"] == nil, let u = le["updated"] { entry["updated"] = u }
                if !entry.isEmpty { intros[key] = entry }
            }
            slot["intros"] = intros
            pres[pid] = slot
        }
        out["presets"] = pres
        return out
    }

    /// Remember a starter opening written on the phone (same rules as server.py's cache:
    /// strip ts/next_action/bg_image from the turn; only keep beats that have text).
    func storePresetIntro(presetID: String, playerName: String, pronouns: String, turn: [String: Any]) {
        let pid = presetID.trimmingCharacters(in: .whitespaces)
        guard !pid.isEmpty, pid != "custom", !turn.isEmpty else { return }
        var clean = turn
        let bg = clean["bg_image"] as? String ?? ""
        for k in ["ts", "next_action", "bg_image"] { clean.removeValue(forKey: k) }
        let text = (clean["narration"] as? String ?? "") + (clean["dialogue"] as? String ?? "")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        var pres = readLocalIntros()
        var slot = (pres[pid] as? [String: Any]) ?? [:]
        var intros = (slot["intros"] as? [String: Any]) ?? [:]
        let key = Self.introPlayerKey(playerName, pronouns)
        var entry = (intros[key] as? [String: Any]) ?? [:]
        // A cached opening is permanent: once it has text it is never replaced or removed.
        // (Its background may be repainted later via storePresetIntroBg, never cleared here.)
        let existingTurn = entry["turn"] as? [String: Any]
        let existingText = ((existingTurn?["narration"] as? String ?? "") +
                            (existingTurn?["dialogue"] as? String ?? ""))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if existingText.isEmpty { entry["turn"] = clean }
        if !bg.isEmpty { entry["bg_image"] = bg }
        let now = Int(Date().timeIntervalSince1970)
        if entry["created"] == nil { entry["created"] = now }
        entry["updated"] = now
        intros[key] = entry
        slot["intros"] = intros
        slot["updated"] = now
        pres[pid] = slot
        writeLocalIntros(pres)
        introsRaw = mergeLocalIntros(into: introsRaw)
    }

    /// Remember the background painted for the reused opening of a starter story.
    func storePresetIntroBg(presetID: String, playerName: String, pronouns: String, bgImage: String, prompt: String) {
        let pid = presetID.trimmingCharacters(in: .whitespaces)
        guard !pid.isEmpty, pid != "custom", !bgImage.isEmpty else { return }
        var pres = readLocalIntros()
        guard var slot = pres[pid] as? [String: Any],
              var intros = slot["intros"] as? [String: Any] else { return }
        let key = Self.introPlayerKey(playerName, pronouns)
        var entry = (intros[key] as? [String: Any]) ?? [:]
        if ((entry["turn"] as? [String: Any])?.isEmpty ?? true),
           let rp = introsRaw["presets"] as? [String: Any],
           let rslot = rp[pid] as? [String: Any],
           let rintros = rslot["intros"] as? [String: Any],
           let re = rintros[key] as? [String: Any],
           let rt = re["turn"] as? [String: Any], !rt.isEmpty {
            // Opening came from the PC's synced cache: start a local entry so its background sticks.
            entry["turn"] = rt
            if let rb = re["bg_image"] { entry["bg_image"] = rb }
        }
        guard let t = entry["turn"] as? [String: Any], !t.isEmpty else { return }
        let cachedPrompt = t["bg_prompt"] as? String ?? ""
        if !cachedPrompt.isEmpty && !prompt.isEmpty && cachedPrompt != prompt { return }
        entry["bg_image"] = bgImage
        let now = Int(Date().timeIntervalSince1970)
        entry["updated"] = now
        intros[key] = entry
        slot["intros"] = intros
        slot["updated"] = now
        pres[pid] = slot
        writeLocalIntros(pres)
        introsRaw = mergeLocalIntros(into: introsRaw)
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

    // Cached cover lookups (the starter grid asks for 25 covers on every body pass; a disk
    // existence check per card per pass was wasted work while scrolling).
    private var coverFileCache: [String: URL] = [:]
    private var coverFileMiss: Set<String> = []
    private var coverBackfillTask: Task<Void, Never>?

    /// Background starter-thumbnail backfill. The PC's cover index can be empty (cache cleared),
    /// and repainting 25 covers takes minutes — far longer than a sync should block. This walks
    /// the presets without a local thumbnail, asks the PC to paint/cache each one (`POST
    /// /api/cover`, instant when cached) and downloads it as soon as it's ready, saving the map
    /// after every cover. Each thumbnail pops into the start screen immediately and an interrupted
    /// run (app backgrounded / closed) simply resumes on the next start-screen refresh or sync.
    func ensureCovers() {
        guard coverBackfillTask == nil, !savedToken.isEmpty, !savedBase.isEmpty else { return }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return }
        let token = savedToken
        let pids = presets.compactMap { $0["id"] as? String }.filter { !$0.isEmpty && $0 != "custom" }
        guard !pids.isEmpty else { return }
        coverBackfillTask = Task { [weak self] in
            await self?.runCoverBackfill(base: baseURL, token: token, pids: pids)
            self?.coverBackfillTask = nil
        }
    }

    private func hasLocalCover(_ pid: String) -> Bool {
        guard let path = coverURLs[pid] else { return false }
        let name = (path as NSString).lastPathComponent
        return FileManager.default.fileExists(atPath: Self.coversDir.appendingPathComponent(name).path)
    }

    private func runCoverBackfill(base: URL, token: String, pids: [String]) async {
        for pid in pids {
            if Task.isCancelled { return }
            if hasLocalCover(pid) { continue }
            if let path = coverURLs[pid] {
                // Mapped but the file is missing locally: just re-download it.
                let rel = path.hasPrefix("/") ? String(path.dropFirst()) : path
                if let data = try? await pcGet(base: base, path: rel, token: token, timeout: 120), data.count > 1000,
                   (try? data.write(to: Self.coversDir.appendingPathComponent((path as NSString).lastPathComponent), options: .atomic)) != nil {
                    coverFileCache.removeAll(); coverFileMiss.removeAll()
                    coverURLs[pid] = path // re-publish so the card re-renders with the new file
                    persistCoverMap()
                }
                continue
            }
            let res: [String: Any]
            do {
                res = try await pcPost(base: base, path: "api/cover", token: token,
                                       body: ["preset_id": pid], timeout: 620)
            } catch {
                return // PC unreachable: stop this run, retry on next foreground/sync.
            }
            // ComfyUI offline / paint failed: stop without hammering the PC for every preset.
            guard StoryLogic.boolVal(res["ok"]), let url = res["url"] as? String, !url.isEmpty else { return }
            let name = (url as NSString).lastPathComponent
            let dest = Self.coversDir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: dest.path) {
                let rel = url.hasPrefix("/") ? String(url.dropFirst()) : url
                guard let data = try? await pcGet(base: base, path: rel, token: token, timeout: 180),
                      data.count > 1000,
                      (try? data.write(to: dest, options: .atomic)) != nil else { return }
            }
            coverURLs[pid] = url
            coverFileCache.removeAll(); coverFileMiss.removeAll()
            persistCoverMap()
        }
    }

    private func persistCoverMap() {
        guard FileManager.default.fileExists(atPath: Self.libraryURL.path),
              let data = try? Data(contentsOf: Self.libraryURL),
              var j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        j["covers"] = ["covers": coverURLs]
        if let out = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]) {
            try? out.write(to: Self.libraryURL, options: .atomic)
        }
    }

    func coverFile(_ presetID: String) -> URL? {
        if let hit = coverFileCache[presetID] { return hit }
        if coverFileMiss.contains(presetID) { return nil }
        guard let path = coverURLs[presetID] else {
            coverFileMiss.insert(presetID)
            return nil
        }
        let name = (path as NSString).lastPathComponent
        let url = Self.coversDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) {
            coverFileCache[presetID] = url
            return url
        }
        coverFileMiss.insert(presetID)
        return nil
    }

    /// Imported stories can carry their original story's `preset_id`. If this phone already has a
    /// different saved story for that starter, reload()'s one-per-preset dedupe would delete one of
    /// them: mark the imported copy as custom so the existing save stays untouched.
    func avoidImportedPresetCollision(_ story: inout [String: Any], id: String) {
        let pid = StoryLogic.str(story["preset_id"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pid.isEmpty, pid != "custom" else { return }
        if stories.contains(where: { $0.id != id && ($0.preset_id ?? "") == pid }) {
            story["preset_id"] = "custom"
            return
        }
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: Self.storiesDir, includingPropertiesForKeys: nil) else { return }
        for url in files where url.pathExtension.lowercased() == "json" {
            if url.deletingPathExtension().lastPathComponent == id { continue }
            guard let data = try? Data(contentsOf: url),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            let other = StoryLogic.str(obj["preset_id"]).trimmingCharacters(in: .whitespacesAndNewlines)
            if other == pid {
                story["preset_id"] = "custom"
                return
            }
        }
    }

    func reload() {
        // Make any queued background story save visible before scanning the folder.
        StoryFileWriter.shared.flush()
        var out: [StorySummary] = []
        var hayByID: [String: String] = [:]
        let fm = FileManager.default
        if let files = try? fm.contentsOfDirectory(at: Self.storiesDir, includingPropertiesForKeys: nil) {
            // Read every story file first, then collapse duplicate copies of the same specific story.
            // A starter story is one saved story per preset (e.g. only one "The Understudy"), never
            // several copies with new ids; duplicate files are removed keeping the most progressed one.
            var entries: [(url: URL, id: String, updated: Int, turns: Int, created: Int, preset: String, summary: StorySummary, hay: String)] = []
            for url in files where url.pathExtension.lowercased() == "json" {
                guard let data = try? Data(contentsOf: url),
                      let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let id = d["id"] as? String else { continue }
                let desc = (d["description"] as? String) ?? ""
                let turns = (d["turns"] as? [[String: Any]])?.count ?? 0
                let updated = StoryLogic.intVal(d["updated"]) ?? 0
                let created = StoryLogic.intVal(d["created"]) ?? 0
                let pid = d["preset_id"] as? String ?? ""
                let summary = StorySummary(
                    id: id,
                    title: d["title"] as? String ?? "Untitled",
                    description: desc.isEmpty ? (d["premise"] as? String ?? "") : desc,
                    accent: d["accent"] as? String,
                    palette: d["palette"] as? [String],
                    character_name: d["character_name"] as? String,
                    updated: updated,
                    turns: turns,
                    preset_id: pid.isEmpty ? nil : pid,
                    cover_image: d["cover_image"] as? String)
                var hayParts: [String] = [summary.title, summary.character_name ?? "", desc,
                                          StoryLogic.str(d["player_name"]), StoryLogic.str(d["character_role"]),
                                          StoryLogic.str(d["current_scene"])]
                if let lastTurn = (d["turns"] as? [[String: Any]])?.last {
                    hayParts.append(StoryLogic.str(lastTurn["scene_name"]))
                }
                entries.append((url, id, updated, turns, created, pid, summary, hayParts.joined(separator: " ").lowercased()))
            }
            // Best copy first: most beats, then newest updated, then newest created.
            entries.sort {
                if $0.turns != $1.turns { return $0.turns > $1.turns }
                if $0.updated != $1.updated { return $0.updated > $1.updated }
                return $0.created > $1.created
            }
            var seenIDs = Set<String>()
            var seenPresets = Set<String>()
            for e in entries {
                var duplicate = seenIDs.contains(e.id)
                let isPreset = !e.preset.isEmpty && e.preset != "custom"
                if isPreset && seenPresets.contains(e.preset) { duplicate = true }
                if duplicate {
                    // Never destroy a duplicate copy: move it to Documents/Quarantine so it is
                    // hidden from the list but stays recoverable if it was the wrong pick.
                    let q = Self.docs.appendingPathComponent("Quarantine", isDirectory: true)
                    try? fm.createDirectory(at: q, withIntermediateDirectories: true)
                    let tag = String(UUID().uuidString.prefix(6))
                    let dest = q.appendingPathComponent(e.url.deletingPathExtension().lastPathComponent + "-dup-" + tag + ".json")
                    try? fm.moveItem(at: e.url, to: dest)
                    continue
                }
                seenIDs.insert(e.id)
                if isPreset { seenPresets.insert(e.preset) }
                out.append(e.summary)
                hayByID[e.id] = e.hay
            }
        }
        searchHay = hayByID
        stories = out.sorted { ($0.updated ?? 0) > ($1.updated ?? 0) }
    }

    /// The single saved story for a starter preset (empty for custom / unknown presets).
    func savedStoryID(forPreset pid: String) -> String? {
        guard !pid.isEmpty, pid != "custom" else { return nil }
        return stories.first(where: { ($0.preset_id ?? "") == pid })?.id
    }

    func storyDict(id: String) -> [String: Any]? {
        StoryFileWriter.shared.flush()
        let url = Self.storiesDir.appendingPathComponent(id + ".json")
        guard let data = try? Data(contentsOf: url),
              let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return d
    }

    /// Save a story dict (new story / updated meta) into Documents/Stories.
    func storeStory(_ story: [String: Any]) {
        guard let id = story["id"] as? String,
              let data = try? JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted]) else { return }
        StoryFileWriter.shared.flush()
        try? data.write(to: Self.storiesDir.appendingPathComponent(id + ".json"), options: .atomic)
        reload()
    }

    /// Delete one saved story from the phone and push the same deletion to the PC in the background.
    func deleteStory(id: String) {
        guard !id.isEmpty else { return }
        pushGen[id] = (pushGen[id] ?? 0) + 1
        pushTasks[id]?.cancel()
        pushTasks[id] = nil
        StoryFileWriter.shared.flush()
        try? FileManager.default.removeItem(at: Self.storiesDir.appendingPathComponent(id + ".json"))
        if !savedBase.isEmpty && !savedToken.isEmpty {
            addPendingDelete(id)
            Task { await flushPendingDeletes() }
        }
        reload()
    }

    /// Windows Saved stories toolbar "Delete all" (also clears every story on the PC when synced).
    func deleteAllStories() {
        let fm = FileManager.default
        pushTasks.values.forEach { $0.cancel() }
        pushTasks.removeAll()
        for k in pushGen.keys { pushGen[k] = (pushGen[k] ?? 0) + 1 }
        if let files = try? fm.contentsOfDirectory(at: Self.storiesDir, includingPropertiesForKeys: nil) {
            for u in files where u.pathExtension.lowercased() == "json" {
                try? fm.removeItem(at: u)
            }
        }
        defaults.removeObject(forKey: "lantern.lastStoryID")
        if !savedBase.isEmpty && !savedToken.isEmpty {
            var set = pendingDeletes
            set.insert("__ALL__")
            pendingDeletes = set
            Task { await flushPendingDeletes() }
        }
        reload()
    }

    // MARK: - Shared Story Studio draft sync (phone <-> PC, last write wins)

    /// Debounced push of a locally edited draft to the PC.
    func scheduleDraftPush(delayMs: UInt64 = 700) {
        guard hasSyncCredentials else { return }
        draftPushTask?.cancel()
        draftPushTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: delayMs * 1_000_000)
            if Task.isCancelled { return }
            await self?.pushDraftIfDirty()
        }
    }

    private func pushDraftIfDirty() async {
        let ud = UserDefaults.standard
        let updated = ud.double(forKey: StudioDraftSync.updatedKey)
        let synced = ud.double(forKey: StudioDraftSync.syncedKey)
        guard updated > synced else { return }
        await pushDraft(updated: updated)
    }

    private func pushDraft(updated: Double) async {
        guard !savedBase.isEmpty, !savedToken.isEmpty else { return }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return }
        let ud = UserDefaults.standard
        let deleted = ud.bool(forKey: StudioDraftSync.deletedKey)
        var body: [String: Any] = ["updated": Int(updated), "deleted": deleted]
        if !deleted, let raw = StudioDraftSync.rawDraftJSON(), let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            body["draft"] = obj
        } else {
            body["draft"] = NSNull()
        }
        guard let res = try? await pcPost(base: baseURL, path: "api/ios/draft", token: savedToken,
                                          body: body, timeout: 20),
              StoryLogic.boolVal(res["ok"]) else { return }
        if StoryLogic.boolVal(res["accepted"]) {
            let serverUpdated = (res["updated"] as? NSNumber)?.doubleValue ?? updated
            if abs(ud.double(forKey: StudioDraftSync.updatedKey) - updated) < 0.5 {
                ud.set(max(ud.double(forKey: StudioDraftSync.syncedKey), serverUpdated),
                       forKey: StudioDraftSync.syncedKey)
            } else {
                // A newer local edit landed while the push was in flight: send it too.
                scheduleDraftPush(delayMs: 150)
            }
        } else {
            // The other device has a newer draft: adopt it.
            applyDraftServerState(res, notify: true)
        }
    }

    private func applyDraftServerState(_ res: [String: Any], notify: Bool) {
        let ud = UserDefaults.standard
        let serverUpdated = (res["updated"] as? NSNumber)?.doubleValue ?? 0
        let draftObj = res["draft"] as? [String: Any]
        let deleted = StoryLogic.boolVal(res["deleted"]) || draftObj == nil
        for k in ud.dictionaryRepresentation().keys where k.hasPrefix("lantern.draft.") && k != StudioStore.key {
            ud.removeObject(forKey: k)
        }
        if !deleted, let obj = draftObj,
           let d = try? JSONSerialization.data(withJSONObject: obj),
           let raw = String(data: d, encoding: .utf8) {
            ud.set(raw, forKey: StudioStore.key)
        } else {
            ud.removeObject(forKey: StudioStore.key)
        }
        ud.set(serverUpdated, forKey: StudioDraftSync.updatedKey)
        ud.set(serverUpdated, forKey: StudioDraftSync.syncedKey)
        ud.set(deleted, forKey: StudioDraftSync.deletedKey)
        if notify { NotificationCenter.default.post(name: .lanternDraftSynced, object: nil) }
    }

    /// Reconcile the phone's draft with the PC copy from `/api/ios/library` (or a push rejection).
    func mergeDraftFromServer(_ sv: [String: Any]) async {
        guard !sv.isEmpty else { return }
        let ud = UserDefaults.standard
        let serverUpdated = (sv["updated"] as? NSNumber)?.doubleValue ?? 0
        var localUpdated = ud.double(forKey: StudioDraftSync.updatedKey)
        let synced = ud.double(forKey: StudioDraftSync.syncedKey)
        let localDeleted = ud.bool(forKey: StudioDraftSync.deletedKey)
        let localHas = StudioDraftSync.localHasContent()

        // Phone draft created before draft sync existed (no timestamp yet).
        if localUpdated <= 0, localHas, !localDeleted, serverUpdated <= 0 {
            localUpdated = max(StudioDraftSync.nowMs(), 1)
            ud.set(localUpdated, forKey: StudioDraftSync.updatedKey)
            ud.set(false, forKey: StudioDraftSync.deletedKey)
            await pushDraft(updated: localUpdated)
            return
        }
        // Unpushed local edit / deletion newer than the PC copy: push it (server rejects if PC is newer).
        if localUpdated > max(synced, serverUpdated) {
            await pushDraft(updated: localUpdated)
            return
        }
        // Pre-sync local draft and a synced PC copy already exists: PC copy wins.
        if localUpdated <= 0, serverUpdated > 0, synced <= 0 {
            applyDraftServerState(sv, notify: true)
            return
        }
        if serverUpdated > synced, serverUpdated >= localUpdated {
            applyDraftServerState(sv, notify: true)
        }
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
        let rawInput = rawBase.trimmingCharacters(in: .whitespacesAndNewlines)
        let pick = rawInput.isEmpty ? savedBase : rawInput
        guard !pick.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error = "Enter your PC's address (for example http://192.168.1.x:7777)."
            return
        }
        let base = normalize(pick)
        guard let baseURL = URL(string: base), baseURL.host != nil else { error = "That server address doesn't look right."; return }
        var token = ""
        do {
            // First ask whether the PC has a passcode at all. Without one the server lets LAN
            // clients straight in (Windows `_authed` is true when no passcode is configured).
            var stReq = URLRequest(url: baseURL.appendingPathComponent("api/auth/status"))
            stReq.timeoutInterval = 15
            let (stData, stResp) = try await URLSession.shared.data(for: stReq)
            guard let stHttp = stResp as? HTTPURLResponse, stHttp.statusCode == 200,
                  let stJson = try? JSONSerialization.jsonObject(with: stData) as? [String: Any] else {
                throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "No response from the PC at \(base)."])
            }
            let configured = (stJson["configured"] as? Bool) ?? true
            if !configured {
                token = "open"
            } else {
                if passcode.isEmpty {
                    throw NSError(domain: "Lantern", code: 2, userInfo: [NSLocalizedDescriptionKey: "This PC is protected — enter its passcode."])
                }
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
                if token.isEmpty {
                    // Fall back to the shared cookie jar when Set-Cookie isn't exposed.
                    token = HTTPCookieStorage.shared.cookies(for: baseURL)?
                        .first(where: { $0.name == "lantern_session" })?.value ?? ""
                }
                if token.isEmpty { throw NSError(domain: "Lantern", code: 2, userInfo: [NSLocalizedDescriptionKey: "Signed in but no session came back."]) }
            }
        } catch {
            self.error = error.localizedDescription
            status = ""
            // A network drop must not disable pushes/tombstones or hide automatic sync:
            // only a rejected passcode / auth failure needs the pairing card to reappear.
            if isPairingFailure(error) { self.syncNeedsRepair = true }
            return
        }
        let previousBase = savedBase
        if !previousBase.isEmpty, normalize(previousBase) != base {
            // Pairing a different PC: old tombstones / "deleted on PC" bookkeeping belong to the old one.
            pendingDeletes = []
            defaults.removeObject(forKey: "lantern.syncedStoryIDs")
            defaults.removeObject(forKey: "lantern.profileUpdated")
            defaults.removeObject(forKey: StudioDraftSync.syncedKey)
        }
        defaults.set(base, forKey: "lantern.base")
        SyncKeychain.saveToken(token)
        SyncKeychain.save(passcode)
        syncNeedsRepair = false
        await flushPendingDeletes()
        await fetchProfile(force: false)

        do {
            status = "Loading your library…"
            let libData = try await pcGet(base: baseURL, path: "api/ios/library", token: token)
            guard var j = try? JSONSerialization.jsonObject(with: libData) as? [String: Any],
                  let list = j["stories"] as? [[String: Any]] else {
                throw NSError(domain: "Lantern", code: 3, userInfo: [NSLocalizedDescriptionKey: "Unexpected library response from the PC."])
            }
            // Starter cover map: PC entries win, but never drop a phone-cached thumbnail whose
            // file is still on disk (the PC's cover index can be empty after a cache clear).
            let pcCovers = ((j["covers"] as? [String: Any])?["covers"] as? [String: String]) ?? [:]
            var mergedCovers: [String: String] = [:]
            for (pid, path) in coverURLs {
                let name = (path as NSString).lastPathComponent
                if FileManager.default.fileExists(atPath: Self.coversDir.appendingPathComponent(name).path) {
                    mergedCovers[pid] = path
                }
            }
            for (pid, path) in pcCovers { mergedCovers[pid] = path }
            j["covers"] = ["covers": mergedCovers]
            if let mergedData = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]) {
                try? mergedData.write(to: Self.libraryURL, options: .atomic)
            } else {
                try? libData.write(to: Self.libraryURL, options: .atomic)
            }
            loadLibraryMeta()
            // Shared Story Studio draft (phone <-> Windows) comes with the library bundle.
            if let sd = j["studio_draft"] as? [String: Any] {
                await mergeDraftFromServer(sd)
            }
            var imported = 0
            var pushed = 0
            var removedLocal = 0
            var mediaRefs = Set<String>()
            for s in list { mediaRefs.formUnion(Self.allMediaRefs(in: s)) }
            mediaRefs.formUnion(Self.allMediaRefs(in: introsRaw))
            let pcIDs = Set(list.compactMap { $0["id"] as? String })
            var pushedLocal = Set<String>()
            for (i, s) in list.enumerated() {
                guard let sid = s["id"] as? String, !sid.isEmpty else { continue }
                let dest = Self.storiesDir.appendingPathComponent(sid + ".json")
                let pcUpdated = StoryLogic.intVal(s["updated"]) ?? 0
                let pcTurns = StoryLogic.intVal(s["turns"]) ?? 0
                var localStory: [String: Any]?
                if let ld = try? Data(contentsOf: dest),
                   let lo = try? JSONSerialization.jsonObject(with: ld) as? [String: Any] {
                    localStory = lo
                    mediaRefs.formUnion(Self.allMediaRefs(in: lo))
                    let lu = StoryLogic.intVal(lo["updated"]) ?? 0
                    let lt = (lo["turns"] as? [[String: Any]])?.count ?? 0
                    // Phone has newer plays than the PC: push them up instead of pulling older data.
                    if lu > pcUpdated || (lu == pcUpdated && lt > pcTurns) {
                        if await pushStoryNow(lo) { pushedLocal.insert(sid); pushed += 1 }
                        continue
                    }
                    // Already in step: no need to download the same story JSON again.
                    if lu == pcUpdated && lt == pcTurns && lu != 0 { continue }
                }
                status = "Importing stories \(i + 1)/\(list.count)\u{2026}"
                do {
                    let sd = try await pcGet(base: baseURL, path: "api/game?id=\(sid.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? sid)", token: token)
                    if let obj = try? JSONSerialization.jsonObject(with: sd) as? [String: Any],
                       var story = obj["story"] as? [String: Any] {
                        mediaRefs.formUnion(Self.allMediaRefs(in: story))
                        var keepLocal = false
                        if let lo = localStory {
                            let lu = StoryLogic.intVal(lo["updated"]) ?? 0
                            let ru = StoryLogic.intVal(story["updated"]) ?? 0
                            let lt = (lo["turns"] as? [[String: Any]])?.count ?? 0
                            let rt = (story["turns"] as? [[String: Any]])?.count ?? 0
                            if lu > ru || (lu == ru && lt > rt) { keepLocal = true }
                        }
                        if !keepLocal {
                            if StoryLogic.boolVal(story["imported"]) || StoryLogic.boolVal(s["imported"]) {
                                avoidImportedPresetCollision(&story, id: sid)
                            }
                            let storyData = try JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted])
                            try? storyData.write(to: dest, options: .atomic)
                            imported += 1
                        }
                    }
                } catch { /* skip a story that fails */ }
            }
            // Stories on the phone that the PC list does not contain:
            //  - new phone-created stories (never synced) -> upload them to the PC;
            //  - stories that were previously synced and are now gone on the PC -> mirror the delete.
            let previouslySynced = Set(defaults.stringArray(forKey: "lantern.syncedStoryIDs") ?? [])
            let pending = pendingDeletes
            let localFiles = (try? FileManager.default.contentsOfDirectory(at: Self.storiesDir, includingPropertiesForKeys: nil)) ?? []
            for file in localFiles where file.pathExtension.lowercased() == "json" {
                let lid = file.deletingPathExtension().lastPathComponent
                if pcIDs.contains(lid) || pending.contains(lid) || pending.contains("__ALL__") { continue }
                guard let ld = try? Data(contentsOf: file),
                      let lo = try? JSONSerialization.jsonObject(with: ld) as? [String: Any] else { continue }
                if lid == defaults.string(forKey: "lantern.seedStoryID") {
                    continue // bundled demo story stays local-only; never auto-upload it
                }
                if previouslySynced.contains(lid) {
                    try? FileManager.default.removeItem(at: file)
                    removedLocal += 1
                } else if await pushStoryNow(lo) {
                    pushedLocal.insert(lid)
                    pushed += 1
                }
            }
            var nowSynced = pcIDs
            nowSynced.formUnion(pushedLocal)
            nowSynced.subtract(pending)
            defaults.set(Array(nowSynced), forKey: "lantern.syncedStoryIDs")
            // Pictures every synced story needs: backgrounds (`/media/<id>.png`), character and
            // guest sprites (`/media/characters/<id>.png`), custom covers, cached starter art.
            // Download them all now (not only when a story is opened) so stories open complete.
            let refs = mediaRefs.filter { ref in
                guard let dest = Self.localMediaURL(ref) else { return false }
                return !FileManager.default.fileExists(atPath: dest.path)
            }.sorted()
            var gotMedia = 0
            for (i, ref) in refs.enumerated() {
                guard let dest = Self.localMediaURL(ref) else { continue }
                status = "Downloading pictures \(i + 1)/\(refs.count)…"
                if let data = try? await pcGet(base: baseURL, path: String(ref.dropFirst()), token: token, timeout: 240),
                   data.count > 500 {
                    try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if (try? data.write(to: dest, options: .atomic)) != nil { gotMedia += 1 }
                }
            }
            if gotMedia > 0 { ImageStore.shared.version += 1 }
            // Cover thumbnails for the starter cards (cached in Documents/media/covers): download
            // any mapped cover file that is missing, then kick off the background backfill for
            // starters without a thumbnail so sync finishes fast and covers pop in one by one.
            var gotCovers = 0
            for (pid, path) in coverURLs {
                let name = (path as NSString).lastPathComponent
                let dest = Self.coversDir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: dest.path) { gotCovers += 1; continue }
                if let data = try? await pcGet(base: baseURL, path: path.hasPrefix("/") ? String(path.dropFirst()) : path, token: token, timeout: 240),
                   data.count > 1000, (try? data.write(to: dest, options: .atomic)) != nil {
                    gotCovers += 1
                }
                _ = pid
            }
            // Freshly downloaded cover files: drop the "missing" negative cache so cards show them now.
            coverFileCache.removeAll(); coverFileMiss.removeAll()
            // Persist the merged cover map (incl. newly painted covers) into library.json so the
            // thumbnails survive the next app launch.
            j["covers"] = ["covers": coverURLs]
            if let saved = try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted]) {
                try? saved.write(to: Self.libraryURL, options: .atomic)
            }
            reload()
            let up = pushed > 0 ? ", sent \(pushed) to your PC" : ""
            let downDeleted = removedLocal > 0 ? ", removed \(removedLocal) deleted on PC" : ""
            status = "Synced \(imported) stor\(imported == 1 ? "y" : "ies")\(up)\(downDeleted), \(gotMedia) picture\(gotMedia == 1 ? "" : "s") + \(gotCovers) cover\(gotCovers == 1 ? "" : "s")."
            syncNeedsRepair = false
            ensureCovers()
        } catch {
            self.error = error.localizedDescription
            status = ""
            if isPairingFailure(error) { syncNeedsRepair = true }
        }
    }

    /// Auto-sync when the app opens (and when it comes back to the foreground): uses the last
    /// successful PC address and the passcode remembered in Keychain after a manual Sync.
    /// Skipped until the user has done one manual sync that stored the passcode, and throttled
    /// so launch + foreground events don't fire two syncs back to back.
    func autoSyncOnLaunch(serverURL: String = "") async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-lantern.uitest") { return }
        #endif
        guard !busy, !savedBase.isEmpty else { return }
        guard let stored = SyncKeychain.read() else { return }
        guard Date().timeIntervalSince(lastAutoSync) > 15 else { return }
        lastAutoSync = Date()
        await flushPendingDeletes()
        let base = savedBase.isEmpty ? serverURL : savedBase
        await sync(baseURL: base, passcode: stored)
    }

    // MARK: - LAN auto-discovery (PC replies to UDP broadcast "LANTERN_DISCOVER" on 48899)

    /// Broadcast the discovery datagram on the local network and collect every Lantern PC that
    /// answers. Returns candidate base URLs built from each reply's source address + reported port.
    func discoverPC(timeout: TimeInterval = 2.5) async -> [String] {
        let seconds = max(0.3, timeout)
        return await withCheckedContinuation { (cont: CheckedContinuation<[String], Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                cont.resume(returning: LanternLANDiscovery.run(timeout: seconds))
            }
        }
    }

    // MARK: - Story packs & exports (PC /api/story/import, /api/story/export)

    /// Weather text from the newest saved story's latest beat (drives the ambient soundscape).
    var currentWeatherText: String {
        for s in stories {
            guard let d = storyDict(id: s.id),
                  let turns = d["turns"] as? [[String: Any]],
                  let last = turns.last else { continue }
            var st: [String: Any] = [:]
            if let x = last["status"] as? [String: Any] { st = x }
            else if let x = d["status"] as? [String: Any] { st = x }
            let w = StoryLogic.str(st["weather"])
            if !w.isEmpty { return w }
        }
        return ""
    }

    /// Import a `.lanternpack.zip` through the PC (it unpacks the zip, adds the story + its images
    /// to the PC library). The imported story and its pictures are then pulled down to this phone.
    func importStoryPack(_ data: Data) async -> (ok: Bool, message: String) {
        guard !data.isEmpty else { return (false, "That file is empty.") }
        guard data.count <= 80 * 1024 * 1024 else {
            return (false, "That pack is over 80 MB \u{2014} too large to import.")
        }
        guard !savedBase.isEmpty, !savedToken.isEmpty else {
            return (false, "Pair with your PC first \u{2014} story packs are imported on the PC.")
        }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else { return (false, "Bad PC address.") }
        do {
            let r = try await pcPost(base: baseURL, path: "api/story/import", token: savedToken,
                                     body: ["data": data.base64EncodedString()], timeout: 180)
            guard !r.isEmpty else { return (false, "Your PC didn't answer the import.") }
            if let ok = r["ok"] as? Bool, !ok {
                let e = StoryLogic.str(r["error"])
                return (false, e.isEmpty ? "Your PC couldn't import that pack." : e)
            }
            let story = (r["story"] as? [String: Any]) ?? [:]
            if let sid = story["id"] as? String, !sid.isEmpty {
                await pullStory(id: sid, baseURL: baseURL)
            }
            let title = StoryLogic.str(story["title"])
            return (true, "Imported \u{201C}\(title.isEmpty ? "your story" : title)\u{201D}.")
        } catch {
            return (false, "Import failed: \(error.localizedDescription)")
        }
    }

    /// Download one story JSON + the pictures it references from the PC (used after a pack import).
    private func pullStory(id: String, baseURL: URL) async {
        let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        guard !safe.isEmpty, safe.count <= 64 else { return }
        let enc = safe.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? safe
        guard let sd = try? await pcGet(base: baseURL, path: "api/game?id=\(enc)", token: savedToken, timeout: 60),
              let obj = try? JSONSerialization.jsonObject(with: sd) as? [String: Any],
              var story = obj["story"] as? [String: Any] else { return }
        avoidImportedPresetCollision(&story, id: safe)
        if let storyData = try? JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted]) {
            try? storyData.write(to: Self.storiesDir.appendingPathComponent(safe + ".json"), options: .atomic)
        }
        for ref in Self.allMediaRefs(in: story) {
            guard let dest = Self.localMediaURL(ref),
                  !FileManager.default.fileExists(atPath: dest.path) else { continue }
            if let data = try? await pcGet(base: baseURL, path: String(ref.dropFirst()), token: savedToken, timeout: 240),
               data.count > 500 {
                try? FileManager.default.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: dest, options: .atomic)
            }
        }
        var synced = Set(defaults.stringArray(forKey: "lantern.syncedStoryIDs") ?? [])
        synced.insert(safe)
        defaults.set(Array(synced), forKey: "lantern.syncedStoryIDs")
        ImageStore.shared.version += 1
        reload()
    }

    /// GET /api/story/export?id=…&format=html|pack -> raw bytes (HTML reading copy or .lanternpack.zip).
    func exportStory(id: String, format: String) async throws -> Data {
        guard !savedBase.isEmpty, !savedToken.isEmpty else {
            throw NSError(domain: "Lantern", code: 1, userInfo: [NSLocalizedDescriptionKey: "Pair with your PC first \u{2014} exports are prepared on the PC."])
        }
        let base = normalize(savedBase)
        guard let baseURL = URL(string: base) else {
            throw NSError(domain: "Lantern", code: 6, userInfo: [NSLocalizedDescriptionKey: "Bad PC address."])
        }
        let fmt = format == "html" ? "html" : "pack"
        let enc = id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? id
        return try await pcGet(base: baseURL, path: "api/story/export?id=\(enc)&format=\(fmt)", token: savedToken, timeout: 180)
    }

    private func pcGet(base: URL, path: String, token: String, timeout: TimeInterval = 30) async throws -> Data {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") { baseStr.removeLast() }
        guard let url = URL(string: baseStr + "/" + path) else {
            throw NSError(domain: "Lantern", code: 6, userInfo: [NSLocalizedDescriptionKey: "Bad PC address."])
        }
        var req = URLRequest(url: url)
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.timeoutInterval = timeout
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "PC returned HTTP \(http.statusCode) for \(path)."])
        }
        return data
    }

    private func pcPost(base: URL, path: String, token: String, body: [String: Any],
                        timeout: TimeInterval) async throws -> [String: Any] {
        var baseStr = base.absoluteString
        while baseStr.hasSuffix("/") { baseStr.removeLast() }
        guard let url = URL(string: baseStr + "/" + path) else {
            throw NSError(domain: "Lantern", code: 6, userInfo: [NSLocalizedDescriptionKey: "Bad PC address."])
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("lantern_session=\(token)", forHTTPHeaderField: "Cookie")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        req.timeoutInterval = timeout
        let (data, resp) = try await URLSession.shared.data(for: req)
        if let http = resp as? HTTPURLResponse, http.statusCode != 200 {
            var msg = "PC returned HTTP \(http.statusCode) for \(path)."
            if let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let e = j["error"] as? String, !e.isEmpty { msg = e }
            throw NSError(domain: "Lantern", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: msg])
        }
        return ((try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
    }

    /// Every `/media/...` ref inside an arbitrary JSON value (story dicts, preset intros cache…).
    static func allMediaRefs(in value: Any) -> [String] {
        var out: [String] = []
        if let s = value as? String {
            if s.hasPrefix("/media/") { out.append(s) }
        } else if let d = value as? [String: Any] {
            for (_, v) in d { out.append(contentsOf: allMediaRefs(in: v)) }
        } else if let a = value as? [Any] {
            for v in a { out.append(contentsOf: allMediaRefs(in: v)) }
        }
        return out
    }

    /// `/media/characters/x.png` -> Documents/media/characters/x.png ; `/media/x.png` -> Documents/media/x.png
    static func localMediaURL(_ ref: String) -> URL? {
        guard ref.hasPrefix("/media/") else { return nil }
        let rel = String(ref.dropFirst("/media/".count))
        guard !rel.isEmpty, !rel.contains("..") else { return nil }
        return mediaDir.appendingPathComponent(rel)
    }
}

// MARK: - LAN discovery (UDP broadcast "LANTERN_DISCOVER" -> JSON reply on 48899)

/// BSD-socket implementation of the PC's LAN discovery: a connected NWConnection only accepts
/// datagrams from its own remote endpoint, so replies from the PC's real address would be dropped.
/// A plain UDP socket with SO_BROADCAST receives replies from any host, and recvfrom gives us the
/// sender's IP to build the candidate base URL.
enum LanternLANDiscovery {
    static let port: UInt16 = 48899
    private static let message = Array("LANTERN_DISCOVER".utf8)
    private static let targets = ["255.255.255.255", "127.0.0.1"]

    static func run(timeout: TimeInterval) -> [String] {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return [] }
        defer { _ = close(fd) }

        var on: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &on, socklen_t(MemoryLayout<Int32>.size))

        for host in targets { send(fd, to: host) }

        var out: [String] = []
        var seen = Set<String>()
        var buf = [UInt8](repeating: 0, count: 2048)
        let deadline = Date().addingTimeInterval(timeout)
        var lastSend = Date()

        while true {
            let remaining = deadline.timeIntervalSinceNow
            if remaining <= 0 { break }
            if Date().timeIntervalSince(lastSend) > 0.9 {
                lastSend = Date()
                for host in targets { send(fd, to: host) }
            }
            var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let waitMs = Int32(max(1, min(250, remaining * 1000)))
            let ready = poll(&pfd, 1, waitMs)
            if ready <= 0 { continue }

            var from = sockaddr_in()
            var fromLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &from) { p -> Int in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    buf.withUnsafeMutableBytes { raw in
                        recvfrom(fd, raw.baseAddress, raw.count, 0, sa, &fromLen)
                    }
                }
            }
            guard n > 0 else { continue }
            let data = Data(buf.prefix(Int(n)))
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  StoryLogic.str(obj["app"]).lowercased() == "lantern" else { continue }
            let reported = StoryLogic.intVal(obj["port"]) ?? 7777
            guard reported > 0, reported <= 65535 else { continue }

            var hostBuf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            var addr = from.sin_addr
            _ = inet_ntop(AF_INET, &addr, &hostBuf, socklen_t(INET_ADDRSTRLEN))
            let host = String(cString: hostBuf)
            guard !host.isEmpty, host != "0.0.0.0" else { continue }
            let url = "http://\(host):\(reported)"
            if seen.insert(url).inserted { out.append(url) }
        }
        return out
    }

    private static func send(_ fd: Int32, to host: String) {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        guard inet_pton(AF_INET, host, &addr.sin_addr) == 1 else { return }
        message.withUnsafeBytes { raw in
            _ = withUnsafePointer(to: &addr) { p in
                p.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    sendto(fd, raw.baseAddress, message.count, 0, sa, socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
    }
}

// MARK: - Procedural ambient soundscape (no audio files)

/// Offline synthesiser for the environment-aware ambient soundscape. A Swift port of the PC's
/// `buildAmbientLoop` + `detectAmbientKind` (static/extras.js): each kind is built from seeded
/// noise and sine building blocks (no audio files), sealed with a crossfaded tail so the loop
/// wraps seamlessly, RMS-normalised and peak-limited. Pure value types, no audio APIs.
enum AmbientSynth {
    static let sampleRate: Double = 44100

    static let loopSeconds: [String: Double] = [
        "room": 8, "rain": 12, "storm": 12, "snow": 12, "fog": 12, "wind": 12, "ocean": 12,
        "creek": 12, "train": 12, "plane": 10, "car": 12, "fire": 12, "tavern": 12,
        "forest": 12, "city": 12,
    ]

    static let labels: [String: String] = [
        "room": "quiet room tone", "rain": "rainfall", "storm": "rain & distant thunder",
        "snow": "snow hush & soft wind", "fog": "fog-bound hush", "wind": "wind & rustling leaves",
        "ocean": "ocean surf", "creek": "creek babble", "train": "train carriage",
        "plane": "plane cabin", "car": "car interior", "fire": "campfire crackle",
        "tavern": "tavern murmur", "forest": "forest & crickets", "city": "city traffic hum",
    ]

    /// Fold legacy weather labels into the 15 loop kinds; unknown kinds fall back to room tone.
    static func canonicalKind(_ kind: String) -> String {
        switch kind {
        case "ember": return "fire"
        case "firefly": return "forest"
        case "leaf": return "wind"
        default: return loopSeconds[kind] != nil ? kind : "room"
        }
    }

    // MARK: Scene detector (PC `detectAmbientKind` keyword order)

    private static let placeRules: [(String, String)] = [
        ("train", "\\b(train|trains|railway|railroad|railcar|locomotive|subway|metro|tram|sleeper car|train car|rail platform)\\b"),
        ("plane", "\\b(airplane|aeroplane|plane|aircraft|flight|airliner|jet|airport|runway|airborne|cockpit)\\b"),
        ("car", "\\b(car|truck|van|taxi|cab|bus|driving|highway|freeway|road trip|backseat|motorcycle|motorbike|carriage)\\b"),
        ("ocean", "\\b(ocean|sea|seaside|beach|shore|shoreline|coast|waves|surf|harbor|harbour|dock|pier|boardwalk|lighthouse|boat|ship|ferry|sailboat|deck)\\b"),
        ("creek", "\\b(creek|stream|brook|river|riverbank|waterfall|rapids|lake|lakefront|pond|watering hole)\\b"),
        ("fire", "\\b(fireplace|bonfire|campfire|camp fire|hearth|fire pit|firepit|furnace|blazing fire|crackling fire|by the fire)\\b"),
        ("tavern", "\\b(tavern|inn|pub|bar|cafe|caf\u{00E9}|coffee shop|coffeehouse|restaurant|diner|bistro|feast|banquet|festival|party|ballroom|guildhall|mess hall|banquet hall)\\b"),
        ("forest", "\\b(forest|woods|woodland|jungle|garden|meadow|grove|park|nature|thicket|orchard|clearing)\\b"),
        ("city", "\\b(city|downtown|street|alley|alleyway|neon|district|plaza|square|sidewalk|rooftop|town|village|market|marketplace|bazaar|crossroads|boulevard|avenue)\\b"),
    ]

    /// Pick a soundscape kind from the story place text + weather, mirroring the PC rule order:
    /// specific places first (train, plane, car, ocean, creek, fire, tavern, forest, city), then
    /// weather (storm, rain, snow, fog, fire, forest, wind), else quiet room tone.
    static func detectKind(location: String, scene: String, weather: String) -> String {
        let place = (location + " " + scene).lowercased()
        if !place.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            for (kind, pattern) in placeRules {
                if place.range(of: pattern, options: .regularExpression) != nil { return kind }
            }
        }
        let w = weather.lowercased()
        if !w.isEmpty {
            if containsAny(w, ["thunder", "storm", "lightning", "tempest", "squall"]) { return "storm" }
            if containsAny(w, ["rain", "drizzle", "shower", "downpour", "monsoon", "wet"]) { return "rain" }
            if containsAny(w, ["snow", "blizzard", "sleet", "frost", "hail", "flurr"]) { return "snow" }
            if containsAny(w, ["fog", "mist", "haze", "smog"]) { return "fog" }
            if containsAny(w, ["ember", "ash", "lava", "inferno", "wildfire"]) { return "fire" }
            if containsAny(w, ["firefl", "glowworm", "glow worm"]) { return "forest" }
            if containsAny(w, ["leaf", "leaves", "autumn", "windy", "gust", "gale", "breeze", "petal", "blossom"]) { return "wind" }
        }
        return "room"
    }

    private static func containsAny(_ text: String, _ needles: [String]) -> Bool {
        for n in needles where text.contains(n) { return true }
        return false
    }

    // MARK: Seeded noise + filter helpers

    private struct RNG {
        private var s: UInt32
        init(_ seed: UInt32) { s = seed == 0 ? 1 : seed }
        mutating func next() -> Float {
            s = s &+ 0x6D2B79F5
            var t = s
            t = (t ^ (t >> 15)) &* (t | 1)
            t = t ^ (t &+ ((t ^ (t >> 7)) &* (t | 61)))
            return Float(t ^ (t >> 14)) / 4294967296.0
        }
        mutating func noise() -> Float { next() * 2 - 1 }
    }

    /// FNV-1a hash of the kind string, same as the PC `ambientSeed`.
    private static func seed(_ kind: String) -> UInt32 {
        var h: UInt32 = 2166136261
        for u in kind.utf16 {
            h ^= UInt32(u)
            h = h &* 16777619
        }
        return h == 0 ? 1 : h
    }

    /// Transposed direct-form-II biquad, same coefficients as the PC `ambientBiquad`.
    private struct Biquad {
        enum Mode { case lowpass, highpass, bandpass }
        private var b0: Float
        private var b1: Float
        private var b2: Float
        private var a1: Float
        private var a2: Float
        private var z1: Float = 0
        private var z2: Float = 0

        init(_ mode: Mode, _ freq: Float, _ q: Float, _ sr: Float) {
            let w0 = 2 * Float.pi * freq / sr
            let alpha = sinf(w0) / (2 * q)
            let cw = cosf(w0)
            let rb0: Float
            let rb1: Float
            let rb2: Float
            switch mode {
            case .lowpass:
                rb0 = (1 - cw) / 2
                rb1 = 1 - cw
                rb2 = rb0
            case .highpass:
                rb0 = (1 + cw) / 2
                rb1 = -(1 + cw)
                rb2 = rb0
            case .bandpass:
                rb0 = alpha
                rb1 = 0
                rb2 = -alpha
            }
            let a0 = 1 + alpha
            b0 = rb0 / a0
            b1 = rb1 / a0
            b2 = rb2 / a0
            a1 = (-2 * cw) / a0
            a2 = (1 - alpha) / a0
        }

        mutating func process(_ x: Float) -> Float {
            let y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    /// Rolling brown-noise helper (PC `brown(smooth)`).
    private struct Brown {
        private var last: Float = 0
        private let a: Float
        init(_ smooth: Float) { a = smooth }
        mutating func process(_ w: Float) -> Float {
            last = (last + a * w) / (1 + a)
            return last * 3.2
        }
    }

    // MARK: Loop builder

    /// Pure synthesis: build one seamless looping mono buffer (L samples at `sr`) for a kind.
    static func buildLoop(kind rawKind: String, sampleRate sr: Double) -> [Float] {
        let kind = canonicalKind(rawKind)
        let secs: Double = loopSeconds[kind] ?? 12
        let L = Int(secs * sr)
        let F = Int(0.6 * sr)
        let N = L + F
        guard L > 0, F > 0, F < L else { return [] }
        let srf = Float(sr)
        let invSr = Float(1.0 / sr)
        let tau = Float.pi * 2

        var rng = RNG(seed(kind))
        var x = [Float](repeating: 0, count: N)
        var white = [Float](repeating: 0, count: N)
        for i in 0..<N { white[i] = rng.noise() }

        if kind == "room" {
            var lp = Biquad(.lowpass, 480, 0.6, srf)
            var lp2 = Biquad(.lowpass, 180, 0.5, srf)
            for i in 0..<N {
                let t = Float(i) * invSr
                let w = white[i]
                let swell = 0.88 + 0.08 * sinf(tau * t / 4) + 0.04 * sinf(tau * t * 0.25 + 1)
                let y = lp.process(w) * 0.55 + lp2.process(w) * 0.35
                x[i] = y * swell
            }
        } else if kind == "rain" || kind == "storm" {
            var hiss = Biquad(.highpass, 1100, 0.6, srf)
            var patter = Biquad(.bandpass, 2600, 0.7, srf)
            var body = Brown(0.018)
            var lp = Biquad(.lowpass, 600, 0.5, srf)
            for i in 0..<N {
                let w = white[i]
                let t = Float(i) * invSr
                let bn = body.process(w)
                let y = hiss.process(w) * 0.34 + patter.process(w) * 0.22
                    + lp.process(bn) * 0.42 * (0.85 + 0.15 * sinf(tau * t / 6))
                x[i] = y
            }
            // Individual drops tapping on roofs / puddles.
            let drops = Int(secs * 26)
            let margin = Int(0.04 * sr)
            if N > margin {
                for _ in 0..<drops {
                    let start = Int(rng.next() * Float(N - margin))
                    let len = Int((0.008 + rng.next() * 0.02) * srf)
                    let amp = 0.08 + rng.next() * 0.16
                    let f = 1400 + rng.next() * 2200
                    for j in 0..<len {
                        let tt = Float(j) * invSr
                        let v = sinf(tau * f * tt) * expf(-tt * 190) * amp * (1 - rng.next() * 0.5)
                        x[start + j] += v
                    }
                }
            }
            if kind == "storm" {
                var lpThunder = Biquad(.lowpass, 90, 0.6, srf)
                var rumble = Brown(0.006)
                for i in 0..<N {
                    let t = Float(i) * invSr
                    let sw = powf(max(Float(0), sinf(tau * t / 6 - 0.8)), 6)
                    let r = rumble.process(white[i])
                    x[i] += lpThunder.process(r) * 0.75 * sw
                }
            }
        } else if kind == "snow" {
            var lp = Biquad(.lowpass, 260, 0.5, srf)
            var b = Brown(0.012)
            var air = Biquad(.highpass, 2800, 0.5, srf)
            for i in 0..<N {
                let w = white[i]
                let t = Float(i) * invSr
                let gust = 0.55 + 0.25 * sinf(tau * t / 9) + 0.12 * sinf(tau * t / 4.3 + 1)
                let bn = b.process(w)
                x[i] = lp.process(bn) * 0.75 * gust + air.process(w) * 0.025
            }
        } else if kind == "fog" {
            var lp = Biquad(.lowpass, 170, 0.5, srf)
            var mid = Biquad(.bandpass, 330, 0.9, srf)
            var b = Brown(0.008)
            for i in 0..<N {
                let w = white[i]
                let t = Float(i) * invSr
                let sw = 0.6 + 0.25 * sinf(tau * t / 8) + 0.15 * sinf(tau * t / 3.1 + 1)
                let bn = b.process(w)
                x[i] = lp.process(bn) * 0.75 * sw + mid.process(w) * 0.06 * sw
            }
        } else if kind == "wind" || kind == "leaf" {
            var bp = Biquad(.bandpass, 480, 0.8, srf)
            var bp2 = Biquad(.bandpass, 1100, 1.1, srf)
            var b = Brown(0.01)
            var lp = Biquad(.lowpass, 220, 0.5, srf)
            var rustle = Biquad(.highpass, 3200, 0.5, srf)
            var flutter = Brown(0.25)
            for i in 0..<N {
                let w = white[i]
                let t = Float(i) * invSr
                let gust = powf(0.5 + 0.5 * sinf(tau * t / 7 + 0.3 * sinf(tau * t / 2.7)), 2)
                let fl = flutter.process(w)
                let v1 = bp.process(w) * (0.18 + 0.65 * gust)
                let v2 = bp2.process(w) * 0.15 * gust
                let bn = b.process(w)
                let v3 = lp.process(bn) * 0.35
                let v4 = rustle.process(w * (0.5 + 0.5 * fl)) * 0.16 * gust * gust
                x[i] = v1 + v2 + v3 + v4
            }
        } else if kind == "ocean" {
            var foamHp = Biquad(.highpass, 2600, 0.5, srf)
            var surfBp = Biquad(.bandpass, 520, 0.65, srf)
            var deepBp = Biquad(.bandpass, 140, 0.8, srf)
            var b = Brown(0.008)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let w = 0.5 - 0.5 * cosf(tau * t / 6) // one wave every 6 s
                let swell = powf(w, 1.7)
                let wash = powf(w, 5)
                let bn = b.process(n)
                let deep = deepBp.process(bn) * 0.5 * (0.38 + 0.62 * w)
                let surf = surfBp.process(n) * 0.95 * swell
                let foamA = foamHp.process(n) * 0.42 * wash
                let foamB = foamHp.process(n) * 0.045 * swell
                x[i] = deep + surf + foamA + foamB
            }
        } else if kind == "creek" {
            var hissBp = Biquad(.bandpass, 1550, 1.0, srf)
            var g1 = Biquad(.bandpass, 360, 6, srf)
            var g2 = Biquad(.bandpass, 620, 7, srf)
            var g3 = Biquad(.bandpass, 1040, 8, srf)
            var low = Biquad(.lowpass, 220, 0.6, srf)
            var b = Brown(0.02)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let m1 = powf(0.5 + 0.5 * sinf(tau * t * 1.33 + 1.2 * sinf(tau * t * 0.42)), 3)
                let m2 = powf(0.5 + 0.5 * sinf(tau * t * 2.17 + 0.8), 3)
                let m3 = powf(0.5 + 0.5 * sinf(tau * t * 3.01 + 1.6 * sinf(tau * t * 0.61 + 1)), 3)
                let flow = 0.78 + 0.22 * sinf(tau * t / 5)
                let h = hissBp.process(n) * 0.48
                let a1 = g1.process(n) * 1.55 * (0.35 + 0.65 * m1)
                let a2 = g2.process(n) * 1.5 * (0.3 + 0.7 * m2)
                let a3 = g3.process(n) * 1.35 * (0.25 + 0.75 * m3)
                let bn = b.process(n)
                let lo = low.process(bn) * 0.45
                x[i] = (h + a1 + a2 + a3 + lo) * flow
            }
        } else if kind == "train" {
            var rumbleLp = Biquad(.lowpass, 190, 0.6, srf)
            var swayBp = Biquad(.bandpass, 700, 0.6, srf)
            var clackBp = Biquad(.bandpass, 1100, 0.9, srf)
            var b = Brown(0.01)
            let period: Float = 0.75 // 16 clack cycles in 12 s
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let sway = 0.78 + 0.22 * sinf(tau * t / 3)
                let ph = t.truncatingRemainder(dividingBy: period)
                let d1 = ph
                let d2 = ph - 0.16
                var hit: Float = 0
                var thump: Float = 0
                if d1 >= 0 && d1 < 0.22 {
                    let e = expf(-d1 * 30)
                    hit += e
                    thump += sinf(tau * 62 * d1) * e
                }
                if d2 >= 0 && d2 < 0.22 {
                    let e = expf(-d2 * 36) * 0.72
                    hit += e
                    thump += sinf(tau * 54 * d2) * e
                }
                let bn = b.process(n)
                let rumble = rumbleLp.process(bn) * 0.95 * sway
                let swayV = swayBp.process(n) * 0.14 * sway
                let clack = clackBp.process(n) * hit * 0.85
                x[i] = rumble + swayV + clack + thump * 0.42
            }
        } else if kind == "plane" {
            var cabinBp = Biquad(.bandpass, 520, 0.45, srf)
            var airHp = Biquad(.highpass, 2300, 0.5, srf)
            var b = Brown(0.012)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let hum = sinf(tau * 68 * t) * 0.42 + sinf(tau * 68.35 * t + 0.5) * 0.22
                    + sinf(tau * 136 * t + 0.3) * 0.2 + sinf(tau * 204 * t) * 0.07
                let breath = 0.9 + 0.1 * sinf(tau * t / 5)
                let bn1 = b.process(n)
                let bn2 = b.process(n)
                let cabin = cabinBp.process(bn1) * 0.8 * breath
                x[i] = hum * 0.62 + cabin + airHp.process(n) * 0.035 + bn2 * 0.5
            }
        } else if kind == "car" {
            var roadLp = Biquad(.lowpass, 330, 0.6, srf)
            var tireBp = Biquad(.bandpass, 1500, 0.55, srf)
            var b = Brown(0.01)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let engine = sinf(tau * 42 * t) * 0.4 + sinf(tau * 42.6 * t + 0.7) * 0.2
                    + sinf(tau * 84 * t + 0.4) * 0.22 + sinf(tau * 126 * t + 0.2) * 0.08
                let rpm = 0.88 + 0.12 * sinf(tau * t / 2.4) * sinf(tau * t / 7.1 + 0.4)
                let road = 0.78 + 0.22 * sinf(tau * t / 4.2 + 0.6)
                let bn = b.process(n)
                let roadV = roadLp.process(bn) * 0.9 * road
                let tireV = tireBp.process(n) * 0.12 * road
                x[i] = engine * 0.5 * rpm + roadV + tireV
            }
        } else if kind == "fire" {
            var roarBp = Biquad(.bandpass, 380, 0.55, srf)
            var b = Brown(0.015)
            var hissHp = Biquad(.highpass, 3000, 0.5, srf)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let flick = 0.72 + 0.2 * sinf(tau * t * 1.3) + 0.1 * sinf(tau * t * 3.1 + 1)
                let bn = b.process(n)
                let roar = roarBp.process(bn) * 0.85 * flick
                let body = bn * 0.4 * flick
                x[i] = roar + body + hissHp.process(n) * 0.035
            }
            // Crackle pops.
            let pops = Int(secs * 11)
            let margin = Int(0.05 * sr)
            if N > margin {
                for _ in 0..<pops {
                    let start = Int(rng.next() * Float(N - margin))
                    let len = Int((0.004 + rng.next() * 0.016) * srf)
                    let amp = 0.25 + rng.next() * 0.85
                    let decay = 120 + rng.next() * 260
                    for j in 0..<len {
                        let tt = Float(j) * invSr
                        x[start + j] += (rng.next() * 2 - 1) * amp * expf(-tt * decay)
                    }
                }
            }
        } else if kind == "tavern" {
            var m1 = Biquad(.bandpass, 360, 0.85, srf)
            var m2 = Biquad(.bandpass, 780, 1.2, srf)
            var lowBp = Biquad(.bandpass, 150, 0.7, srf)
            var b = Brown(0.012)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let mur = 0.46 + 0.2 * sinf(tau * 2.1 * t + 0.4) + 0.15 * sinf(tau * 3.3 * t + 1.2)
                    + 0.1 * sinf(tau * 4.7 * t) + 0.09 * sinf(tau * 5.9 * t + 2)
                let mur2 = 0.4 + 0.2 * sinf(tau * 1.7 * t + 2.1) + 0.16 * sinf(tau * 2.9 * t + 0.2)
                    + 0.1 * sinf(tau * 4.1 * t + 1.1)
                let v1 = m1.process(n) * 0.95 * mur
                let v2 = m2.process(n) * 0.55 * mur2
                let bn1 = b.process(n)
                let bn2 = b.process(n)
                let low = lowBp.process(bn1) * 0.45
                x[i] = v1 + v2 + low + bn2 * 0.25
            }
            // Occasional glass / mug clinks.
            let clinks = 9
            let margin = Int(0.35 * sr)
            if N > margin {
                for _ in 0..<clinks {
                    let start = Int(rng.next() * Float(N - margin))
                    let len = Int(0.32 * srf)
                    let amp = 0.05 + rng.next() * 0.1
                    let f1 = 1800 + rng.next() * 1200
                    let f2 = f1 * (1.47 + rng.next() * 0.2)
                    for j in 0..<len {
                        let tt = Float(j) * invSr
                        let e = expf(-tt * 11)
                        x[start + j] += (sinf(tau * f1 * tt) + sinf(tau * f2 * tt) * 0.5) * e * amp
                    }
                }
            }
        } else if kind == "forest" {
            var windBp = Biquad(.bandpass, 560, 0.5, srf)
            var b = Brown(0.01)
            // (period, carrier Hz, phase, trill Hz) for the three cricket voices.
            let voices: [(Float, Float, Float, Float)] = [
                (0.9, 4200, 0.0, 30), (1.27, 3850, 1.7, 26), (1.61, 4650, 3.1, 34),
            ]
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let wind = 0.3 + 0.22 * sinf(tau * t / 8 + 1) + 0.1 * sinf(tau * t / 3.3)
                var cr: Float = 0
                for (vi, v) in voices.enumerated() {
                    let pulse = powf(max(Float(0), sinf(tau * t / v.0 + v.2)), 14)
                    let gate = 0.55 + 0.45 * sinf(tau * v.3 * t + v.2)
                    cr += sinf(tau * v.1 * t + Float(vi)) * pulse * gate
                }
                let wv = windBp.process(n) * wind * 0.55
                let bn = b.process(n)
                x[i] = wv + bn * 0.3 * (0.7 + 0.3 * wind) + cr * 0.13
            }
        } else if kind == "city" {
            var rumbleLp = Biquad(.lowpass, 200, 0.6, srf)
            var passBp = Biquad(.bandpass, 520, 0.45, srf)
            var airHp = Biquad(.highpass, 2400, 0.5, srf)
            var b = Brown(0.01)
            for i in 0..<N {
                let n = white[i]
                let t = Float(i) * invSr
                let sw = 0.45 + 0.25 * sinf(tau * t / 6) + 0.18 * sinf(tau * t / 3.7 + 1.2)
                let pass = powf(0.5 + 0.5 * sinf(tau * t / 4 + 0.8), 4)
                let bn1 = b.process(n)
                let bn2 = b.process(n)
                let rumble = rumbleLp.process(bn1) * 0.85
                let passing = passBp.process(n) * 0.42 * pass
                x[i] = rumble + passing + airHp.process(n) * 0.02 + bn2 * 0.3 * sw
            }
        } else {
            var lp = Biquad(.lowpass, 420, 0.6, srf)
            var b = Brown(0.02)
            for i in 0..<N {
                x[i] = lp.process(b.process(white[i])) * 0.8
            }
        }

        // Seal the loop: crossfade the extra tail into the head so the wrap point is continuous.
        var out = [Float](repeating: 0, count: L)
        let fden = Float(F)
        for i in 0..<F {
            let a = Float(i) / fden
            out[i] = x[i] * a + x[L + i] * (1 - a)
        }
        for i in F..<L { out[i] = x[i] }

        // Level: RMS-normalise so each environment sits at a similar loudness, then soft-limit peaks.
        var sum: Float = 0
        for v in out { sum += v * v }
        let rms = max(sqrtf(sum / Float(L)), 0.0001)
        let gain = 0.19 / rms
        for i in 0..<L {
            let v = out[i] * gain
            out[i] = v > 0.95 ? 0.95 : (v < -0.95 ? -0.95 : v)
        }
        return out
    }
}

/// Soft looping soundscape for the story screen, mirroring the PC's Web Audio ambient engine:
/// one synthesised mono buffer per environment kind (room, rain, storm, snow, fog, wind, ocean,
/// creek, train, plane, car, fire, tavern, forest, city), cached and looped through
/// AVAudioPlayerNode. Uses the `.ambient` category so it mixes with other audio and respects the
/// silent switch. Nothing plays until the `ambientAudio` setting turns it on.
final class AmbientSoundscape {
    static let shared = AmbientSoundscape()

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format: AVAudioFormat
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var currentKind = ""
    private var intendedKind = ""
    private var attached = false
    private var playing = false
    private var inRecovery = false
    private var observers: [NSObjectProtocol] = []
    private(set) var enabled = false
    private(set) var weather = ""
    private(set) var scene = ""
    private(set) var location = ""
    /// Human-readable name of the environment currently sounding (empty when idle).
    private(set) var nowSounding = ""

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: AmbientSynth.sampleRate, channels: 1)!
        observeAudioLifecycle()
    }

    deinit {
        for token in observers { NotificationCenter.default.removeObserver(token) }
        observers.removeAll()
        player.stop()
        if engine.isRunning { engine.stop() }
    }

    private func observeAudioLifecycle() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification,
                                        object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            let raw = StoryLogic.intVal(note.userInfo?[AVAudioSessionInterruptionTypeKey]) ?? 0
            if let type = AVAudioSession.InterruptionType(rawValue: UInt(max(0, raw))) {
                if type == .began {
                    self.handleInterruptionBegan()
                } else if type == .ended {
                    self.recoverPlayback()
                }
            }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            self?.recoverPlayback()
        })
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange,
                                        object: nil, queue: .main) { [weak self] _ in
            self?.recoverPlayback()
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                        object: nil, queue: .main) { [weak self] _ in
            self?.recoverPlayback()
        })
    }

    /// PC `weatherKindOf`: map a weather phrase to the soundscape/weather-FX kind.
    static func kind(forWeatherText text: String) -> String {
        let w = text.lowercased()
        if w.isEmpty { return "none" }
        let rules: [(String, [String])] = [
            ("rain", ["thunder", "storm", "lightning", "tempest", "squall", "rain", "drizzle", "shower", "downpour", "monsoon", "wet"]),
            ("snow", ["snow", "blizzard", "sleet", "frost", "hail", "flurr"]),
            ("fog", ["fog", "mist", "haze", "smog"]),
            ("ember", ["ember", "ash", "lava", "inferno", "wildfire"]),
            ("firefly", ["firefl", "glowworm", "glow worm"]),
            ("leaf", ["leaf", "leaves", "autumn", "windy", "gust", "gale", "breeze", "petal", "blossom"]),
        ]
        for (kind, words) in rules {
            if words.contains(where: { w.contains($0) }) { return kind }
        }
        return "none"
    }

    /// Story-scoped soundscape API: always replaces weather/scene/location (empty values clear
    /// the old story context) and starts, switches or stops the detected environment.
    /// Buffers are built lazily and cached.
    func setStoryAmbient(_ on: Bool, weather: String, scene: String, location: String) {
        self.weather = weather
        self.scene = scene
        self.location = location
        enabled = on
        guard on else {
            intendedKind = ""
            stopPlayback()
            return
        }
        let kind = AmbientSynth.detectKind(location: location, scene: scene, weather: weather)
        intendedKind = kind
        startPlayback(kind: kind)
    }

    /// Back-compat wrapper for callers that pass their story context (or false to stop).
    func setEnabled(_ on: Bool, weather: String = "", scene: String = "", location: String = "") {
        setStoryAmbient(on, weather: weather, scene: scene, location: location)
    }

    private func ensureEngine() throws {
        if attached { return }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.prepare()
        attached = true
    }

    /// Synthesise (once) and cache the mono loop buffer for a kind.
    private func buffer(for kind: String) -> AVAudioPCMBuffer? {
        if let cached = buffers[kind] { return cached }
        let samples = AmbientSynth.buildLoop(kind: kind, sampleRate: AmbientSynth.sampleRate)
        let frames = AVAudioFrameCount(samples.count)
        guard frames > 0,
              let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let ch = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frames
        for i in 0..<samples.count { ch[i] = samples[i] }
        buffers[kind] = buf
        return buf
    }

    private func handleInterruptionBegan() {
        // Keep enabled/intendedKind so the ended notification can resume the same environment,
        // but clear playback flags so they never claim audio is sounding while interrupted.
        player.stop()
        if engine.isRunning { engine.stop() }
        playing = false
        currentKind = ""
        nowSounding = ""
    }

    /// Called after interruptions, route changes, engine reconfiguration or a media-services
    /// reset: rebuild the player pipeline and resume the intended environment when enabled.
    private func recoverPlayback() {
        guard !inRecovery, enabled, !intendedKind.isEmpty else { return }
        inRecovery = true
        defer { inRecovery = false }
        player.stop()
        if engine.isRunning { engine.stop() }
        playing = false
        currentKind = ""
        nowSounding = ""
        startPlayback(kind: intendedKind)
    }

    private func startPlayback(kind: String) {
        guard enabled, !kind.isEmpty else { return }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.ambient, mode: .default, options: [])
            try session.setActive(true)
            try ensureEngine()
            if !engine.isRunning { try engine.start() }
            if currentKind != kind {
                _ = switchTo(kind)
            } else if !player.isPlaying {
                switchTo(kind)
            }
            playing = !currentKind.isEmpty && player.isPlaying
        } catch {
            player.stop()
            playing = false
            currentKind = ""
            nowSounding = ""
        }
    }

    @discardableResult
    private func switchTo(_ kind: String) -> Bool {
        guard let buf = buffer(for: kind) else {
            player.stop()
            currentKind = ""
            nowSounding = ""
            playing = false
            return false
        }
        player.stop()
        currentKind = kind
        nowSounding = AmbientSynth.labels[kind] ?? kind
        player.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
        player.play()
        return true
    }

    private func scheduleCurrent() {
        guard !currentKind.isEmpty, let buf = buffers[currentKind] else { return }
        player.scheduleBuffer(buf, at: nil, options: [.loops], completionHandler: nil)
        player.play()
    }

    private func stopPlayback() {
        player.stop()
        if engine.isRunning { engine.stop() }
        playing = false
        currentKind = ""
        nowSounding = ""
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }
}
