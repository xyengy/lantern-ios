import Foundation
import SwiftUI

/// Serial background writer for the live story JSON and Documents/Stories/<id>.json so large
/// stories never block the main thread on JSON encoding / disk writes. `flush()` makes any
/// queued save visible to readers before they open or scan story files.
final class StoryFileWriter {
    static let shared = StoryFileWriter()
    private let queue = DispatchQueue(label: "lantern.story-writer", qos: .utility)
    private let storiesDir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Stories", isDirectory: true)

    /// Encode off the main thread too: snapshot the dictionary on the caller side (copy-on-write).
    func saveSnapshot(_ story: [String: Any], id: String, currentURL: URL) {
        guard !story.isEmpty else { return }
        queue.async {
            guard let data = try? JSONSerialization.data(withJSONObject: story, options: [.prettyPrinted, .sortedKeys]) else { return }
            try? data.write(to: currentURL, options: .atomic)
            if !id.isEmpty {
                try? FileManager.default.createDirectory(at: self.storiesDir, withIntermediateDirectories: true)
                try? data.write(to: self.storiesDir.appendingPathComponent(id + ".json"), options: .atomic)
            }
        }
    }

    func flush() {
        queue.sync {}
    }
}

/// Holds the iOS story (same JSON schema as PC) and runs every text feature on-device:
/// opening, actions, Continue, dice checks (locked roll), undo, regenerate, saves, phone, guests, status, meta.
@MainActor
final class StoryPlayer: ObservableObject {
    /// Poked by ContentView so a starter opening written on the phone is cached like the PC's preset cache.
    weak var library: LibraryStore?
    @Published var story: [String: Any] = [:]
    @Published var beat: [String: Any]?
    @Published var busy = false
    @Published var error: String?
    @Published var rawOutput: String?
    @Published var lastStats: String = ""
    @Published var phoneBusy = false
    @Published var pendingActionText = ""
    /// Bumped whenever a different snapshot becomes the live story (open / load save point), so
    /// the screen resets its history cursor even if the last beat's timestamp happened to match.
    @Published var beatSeq = 0
    @Published var inputAssist: Bool = UserDefaults.standard.bool(forKey: "lantern.inputAssist")

    private var currentURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("lantern-story.json")
    }

    init() {
        if let data = try? Data(contentsOf: currentURL),
           let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           (d["system_prompt"] as? String)?.isEmpty == false {
            story = d
        }
        if let turns = story["turns"] as? [[String: Any]], let last = turns.last {
            beat = last
        }
    }

    var hasStory: Bool { !story.isEmpty }
    var storyID: String { story["id"] as? String ?? "story" }
    var turns: [[String: Any]] { (story["turns"] as? [[String: Any]]) ?? [] }
    var features: [String: Bool] { StoryLogic.storyFeatures(story) }
    var calendar: [String: Any]? { story["calendar"] as? [String: Any] }
    var status: [String: String] {
        (story["status"] as? [String: String]) ?? (story["status"] as? [String: Any])?.reduce(into: [:]) { $0[$1.key] = StoryLogic.str($1.value) } ?? [:]
    }
    var phoneMessages: [[String: Any]] { (story["phone"] as? [String: Any])?["messages"] as? [[String: Any]] ?? [] }
    var saves: [[String: Any]] { (story["saves"] as? [[String: Any]]) ?? [] }
    var guests: [[String: Any]] { (story["guests"] as? [[String: Any]]) ?? [] }
    // Story extras (prompt v13): always read live from `story`, so every beat / save / undo refreshes them.
    var currentOutfit: String { StoryLogic.str(story["current_outfit"]) }
    var relationships: [[String: Any]] {
        ((story["relationships"] as? [Any])?.compactMap { $0 as? [String: Any] }) ?? []
    }
    var inventory: [String] {
        ((story["inventory"] as? [Any])?.map { StoryLogic.str($0) }) ?? []
    }
    var skills: [String: Any] { (story["skills"] as? [String: Any]) ?? [:] }
    var gallery: [[String: Any]] {
        ((story["gallery"] as? [Any])?.compactMap { $0 as? [String: Any] }) ?? []
    }
    var memory: [String: Any]? { story["memory"] as? [String: Any] }
    var parentTitle: String { StoryLogic.str(story["parent_title"]) }
    var pendingCheck: [String: Any]? { StoryLogic.pendingCheck(turns.last) }
    var lockedRoll: Int? {
        guard let last = turns.last, StoryLogic.pendingCheck(last) != nil else { return nil }
        let r = StoryLogic.intVal(last["check_roll"]) ?? 0
        return (1...6).contains(r) ? r : nil
    }

    func setInputAssist(_ on: Bool) {
        inputAssist = on
        UserDefaults.standard.set(on, forKey: "lantern.inputAssist")
    }

    /// Switch to a story dict (loaded from Documents/Stories/<id>.json).
    /// Returns false when a beat is still being written (callers must not switch screens then).
    @discardableResult
    func open(_ d: [String: Any]) -> Bool {
        guard !d.isEmpty else { return false }
        let sid = d["id"] as? String ?? ""
        // Home can be tapped while the next beat is still being written. Re-entering that same
        // story must resume the live one (never overwrite it with a stale copy); other stories
        // have to wait for the write to land.
        if busy { return !sid.isEmpty && sid == storyID }
        if !sid.isEmpty { UserDefaults.standard.set(sid, forKey: "lantern.lastStoryID") }
        story = d
        beat = turns.last
        error = nil
        rawOutput = nil
        lastStats = ""
        pendingActionText = ""
        // The profile's "AI input assist" may have changed since this object was created.
        inputAssist = UserDefaults.standard.bool(forKey: "lantern.inputAssist")
        // Windows `load_story`: older stories get a calendar and a rebuilt prompt on open; opening
        // a story does not change its `updated` timestamp.
        if (story["calendar"] as? [String: Any]) == nil { story["calendar"] = StoryLogic.nowCalendar() }
        if !StoryLogic.str(story["premise"]).isEmpty, !StoryLogic.str(story["character_role"]).isEmpty,
           (StoryLogic.intVal(story["prompt_version"]) ?? 0) < StoryLogic.promptVersion {
            StoryLogic.rebuildStoryPrompt(&story)
        }
        beat = turns.last
        beatSeq += 1
        save(touch: false)
        return true
    }

    func save(touch: Bool = true) {
        guard !story.isEmpty else { return }
        // A story deleted while its next beat was still writing must not be resurrected by a touch save.
        if touch {
            let sid = storyID
            if !sid.isEmpty, let lib = library {
                if lib.isStoryTombstoned(sid) { return }
            } else {
                let pend = Set(UserDefaults.standard.stringArray(forKey: "lantern.pendingDeletes") ?? [])
                if pend.contains(sid) || pend.contains("__ALL__") { return }
            }
        }
        if touch { story["updated"] = Int(Date().timeIntervalSince1970) }
        let snapshot = story
        let sid = storyID
        // Encode + write on a serial background queue: never blocks the UI thread on large stories.
        StoryFileWriter.shared.saveSnapshot(snapshot, id: sid, currentURL: currentURL)
        // Phone -> PC story sync: push the newest saved copy in the background so the PC has it too.
        if touch { library?.queueStoryPush(snapshot) }
    }

    private var storiesDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Stories", isDirectory: true)
    }

    private func writeStoriesFile(_ data: Data, id: String) {
        guard !id.isEmpty else { return }
        let dir = storiesDir
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? data.write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
    }

    /// Write any story dict (e.g. a branch) into Documents/Stories/<id>.json without touching the
    /// live story file. Returns true when the file was written.
    @discardableResult
    private func saveStoryDict(_ d: [String: Any]) -> Bool {
        guard let id = d["id"] as? String, !id.isEmpty,
              let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) else { return false }
        let dir = storiesDir
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try data.write(to: dir.appendingPathComponent(id + ".json"), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    // MARK: - Generation with server.py-style retries

    private func generateWithRetry(runner: LlamaRunner, messages: [(role: String, content: String)],
                                   expectReplyTo: String = "", maxTokens: Int = 520,
                                   completion: @escaping (String, Int) -> Void) {
        let firstPrompt = StoryLogic.renderChatML(messages: messages)
        runner.generate(prompt: firstPrompt, maxTokens: maxTokens) { [weak self] text, _, _ in
            // Parse success is judged by the caller; retry only on "no dialogue when the player spoke".
            if !expectReplyTo.isEmpty, let obj = StoryLogic.jsonObject(in: text),
               StoryLogic.str(obj["dialogue"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var msgs = messages
                msgs.append(("assistant", text))
                msgs.append(("user", "[The player just spoke or asked you something. Write this beat again and include the character's spoken answer in \"dialogue\" with \"speaker\" set.]"))
                runner.generate(prompt: StoryLogic.renderChatML(messages: msgs), maxTokens: maxTokens) { text2, _, _ in
                    completion(text2, 1)
                }
            } else {
                completion(text, 0)
            }
        }
    }

    // MARK: - Opening

    func writeOpening(using runner: LlamaRunner, rewrite: Bool = false) {
        guard !busy, !runner.generating, !runner.loading else { return }
        // Validate before the destructive rewrite: an early return after clearing turns/art would
        // otherwise wipe the old opening without a backup restore.
        guard (story["system_prompt"] as? String)?.isEmpty == false else {
            error = "This story has no system prompt."
            return
        }
        // The opening scene is permanent: it can never be removed or rewritten. Only a story
        // that somehow has no opening text yet may write one.
        let existingTurns = (story["turns"] as? [[String: Any]]) ?? []
        let hasOpening = existingTurns.first.map { t in
            let text = (t["narration"] as? String ?? "") + (t["dialogue"] as? String ?? "")
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } ?? false
        if hasOpening {
            error = "The opening scene is permanent \u{2014} start a new story instead."
            return
        }
        let backupStory = story
        let backupBeat = beat
        if rewrite {
            // Fresh start: drop the old opening's background/scene/phone/guests/status too, so
            // nothing from the previous run leaks into the new one. Restored below if it fails.
            story["turns"] = [[String: Any]]()
            story.removeValue(forKey: "background_image")
            story.removeValue(forKey: "current_scene")
            story.removeValue(forKey: "opening_reused")
            story["phone"] = ["messages": [Any]()]
            story["guests"] = [Any]()
            story["status"] = [String: Any]()
            story["calendar"] = StoryLogic.nowCalendar()
            // Prompt v13 story extras: a fresh opening starts from a clean slate too.
            story["current_outfit"] = ""
            story["inventory"] = [String]()
            story["skills"] = [String: Any]()
            story["relationships"] = [Any]()
            story.removeValue(forKey: "memory")
            beat = nil
            save()
        }
        busy = true
        error = nil
        rawOutput = nil
        lastStats = ""
        let storySnapshot = story
        let msgs = StoryLogic.openingMessages(story)
        generateWithRetry(runner: runner, messages: [("system", msgs.system), ("user", msgs.user)], maxTokens: 520) { [weak self] text, attempt in
            guard let self else { return }
            self.rawOutput = text
            do {
                var turn = try StoryLogic.parseTurn(text, prev: nil, story: storySnapshot)
                turn["player_action"] = NSNull()
                // Start from the live story so a sprite/background saved while the opening was writing is kept.
                var updated = self.story
                updated["turns"] = [[String: Any]]()
                let studioChoiceTexts = (updated["choices"] as? [[String: Any]] ?? []).compactMap { c -> String in
                    StoryLogic.str(c["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
                }.filter { !$0.isEmpty }
                if !studioChoiceTexts.isEmpty { turn["choices"] = Array(studioChoiceTexts.prefix(4)) }
                StoryLogic.applyArrival(story: &updated, turn: &turn)
                if let bg = updated["background_image"] as? String, !bg.isEmpty, (turn["bg_image"] as? String ?? "").isEmpty {
                    turn["bg_image"] = bg
                }
                StoryLogic.applyTurnFeatures(story: &updated, turn: &turn)
                var ts = (updated["turns"] as? [[String: Any]]) ?? []
                ts.append(turn)
                updated["turns"] = ts
                if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                self.story = updated
                self.beat = turn
                self.save()
                self.rememberPresetIntro(updated, turn)
                self.lastStats = runner.stats
                self.error = nil
                self.busy = false
            } catch {
                if attempt == 0 {
                    // One more try: the first reply may have been cut off or malformed.
                    runner.generate(prompt: StoryLogic.openingPrompt(storySnapshot), maxTokens: 1200) { text2, _, _ in
                        self.rawOutput = text2
                        do {
                            var turn = try StoryLogic.parseTurn(text2, prev: nil, story: storySnapshot)
                            turn["player_action"] = NSNull()
                            var updated = self.story
                            updated["turns"] = [[String: Any]]()
                            let studioChoiceTexts = (updated["choices"] as? [[String: Any]] ?? []).compactMap { c -> String in
                                StoryLogic.str(c["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
                            }.filter { !$0.isEmpty }
                            if !studioChoiceTexts.isEmpty { turn["choices"] = Array(studioChoiceTexts.prefix(4)) }
                            StoryLogic.applyArrival(story: &updated, turn: &turn)
                            if let bg = updated["background_image"] as? String, !bg.isEmpty, (turn["bg_image"] as? String ?? "").isEmpty {
                                turn["bg_image"] = bg
                            }
                            StoryLogic.applyTurnFeatures(story: &updated, turn: &turn)
                            var ts = (updated["turns"] as? [[String: Any]]) ?? []
                            ts.append(turn)
                            updated["turns"] = ts
                            if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                            self.story = updated
                            self.beat = turn
                            self.save()
                            self.rememberPresetIntro(updated, turn)
                            self.lastStats = runner.stats
                            self.error = nil
                        } catch {
                            if rewrite {
                                self.story = backupStory
                                self.beat = backupBeat
                                self.save(touch: false)
                            }
                            self.error = self.beatErrorMessage(runner, text2, error)
                        }
                        self.busy = false
                    }
                } else {
                    if rewrite {
                        self.story = backupStory
                        self.beat = backupBeat
                        self.save(touch: false)
                    }
                    self.error = self.beatErrorMessage(runner, text, error)
                    self.busy = false
                }
            }
        }
    }

    /// Cache a freshly written starter opening on the phone so playing that starter again reuses
    /// the beat (and its painted background) instead of rewriting from scratch — same as the PC.
    private func rememberPresetIntro(_ updated: [String: Any], _ turn: [String: Any]) {
        let pid = StoryLogic.str(updated["preset_id"])
        guard !pid.isEmpty, pid != "custom" else { return }
        library?.storePresetIntro(presetID: pid,
                                  playerName: StoryLogic.str(updated["player_name"]),
                                  pronouns: StoryLogic.str(updated["player_pronouns"]),
                                  turn: turn)
    }

    // MARK: - Player action / Continue / dice outcome

    func sendAction(_ raw: String, using runner: LlamaRunner, isContinue: Bool = false, isChoice: Bool = false) {
        let action = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        guard !isContinue else {
            guard action.isEmpty else { return }
            advance(action: "", llmAction: StoryLogic.continueInstruction, verbatim: false, resolved: nil,
                    isContinue: true, using: runner)
            return
        }
        guard !action.isEmpty else { return }
        // Profile may have changed "AI input assist" while a story is open: read the live value.
        inputAssist = UserDefaults.standard.bool(forKey: "lantern.inputAssist")
        // Windows only forces typed free text verbatim when input assist is off; tapped choices
        // let the model write the player's spoken line.
        let verbatim = !inputAssist && !isChoice
        advance(action: action, llmAction: nil, verbatim: verbatim, resolved: nil, isContinue: false, using: runner)
    }

    /// Roll the pending check. First call rolls and locks the roll on the last beat; later calls return it.
    @discardableResult
    func rollDice() -> Int? {
        guard pendingCheck != nil, let last = turns.last else { return nil }
        if let locked = lockedRoll { return locked }
        let roll = Int.random(in: 1...6)
        var updated = story
        var ts = updated["turns"] as? [[String: Any]] ?? []
        let idx = ts.count - 1
        var t = ts[idx]
        t["check_roll"] = roll
        ts[idx] = t
        updated["turns"] = ts
        story = updated
        save()
        return roll
    }

    /// Send the locked dice roll result to the model.
    func resolveCheck(using runner: LlamaRunner) {
        guard let check = pendingCheck, let roll = rollDice(), let turn = turns.last else {
            if pendingCheck == nil { error = "There is no dice check waiting right now." }
            return
        }
        let target = StoryLogic.intVal(check["target"]) ?? 0
        let trait = StoryLogic.str(check["trait"]).isEmpty ? "Luck" : StoryLogic.str(check["trait"])
        let success = roll >= target
        let critical = roll == 6 ? "success" : (roll == 1 ? "failure" : "")
        let verdict = critical == "success" ? "Critical success" : (critical == "failure" ? "Critical failure" : (success ? "Success" : "Failure"))
        var resolved = check
        resolved["roll"] = roll
        resolved["success"] = success
        resolved["critical"] = critical
        _ = turn
        let action = "\u{1F3B2} \(trait) check \u{2014} rolled \(roll) of 6 vs \(target)+: \(verdict)"
        let llm = StoryLogic.checkInstruction(check, roll: roll, success: success)
        advance(action: action, llmAction: llm, verbatim: false, resolved: resolved, isContinue: false, using: runner)
    }

    private func advance(action: String, llmAction: String?, verbatim: Bool, resolved: [String: Any]?,
                         isContinue: Bool, using runner: LlamaRunner) {
        guard !busy, !runner.generating, !runner.loading else { return }
        let snapshotTurns = turns
        guard let prev = snapshotTurns.last else {
            error = "Write the opening beat first."
            return
        }
        let pending = StoryLogic.pendingCheck(prev)
        if pending != nil && resolved == nil {
            error = "This moment calls for a dice roll - roll the dice to see what happens."
            return
        }
        busy = true
        error = nil
        rawOutput = nil
        lastStats = ""
        pendingActionText = action
        let storySnapshot = story
        let baseTurns = snapshotTurns.count
        let expects = (resolved == nil && !isContinue) ? action : ""
        let msgs = StoryLogic.actionMessages(storySnapshot, action: action, llmAction: llmAction, verbatimInput: verbatim)
        generateWithRetry(runner: runner, messages: msgs.messages, expectReplyTo: StoryLogic.playerExpectsReply(expects) ? expects : "", maxTokens: 520) { [weak self] text, _ in
            guard let self else { return }
            self.pendingActionText = ""
            self.rawOutput = text
            do {
                var turn = try StoryLogic.parseTurn(text, prev: prev, story: storySnapshot)
                if isContinue && resolved == nil { turn["player_say"] = "" }
                if verbatim {
                    turn["player_say"] = action
                    turn["player_verbatim"] = true
                }
                if let llmAction { turn["player_action"] = action.isEmpty ? NSNull() : action } else { turn["player_action"] = action }
                // Merge into the LIVE story: saves, title/features and art saved while the beat was
                // writing must survive the commit (only turns + beat-owned feature state change).
                var updated = self.story
                var ts = (updated["turns"] as? [[String: Any]]) ?? []
                if ts.count != baseTurns { throw NSError(domain: "Lantern", code: 20, userInfo: [NSLocalizedDescriptionKey: "The story moved on while the model was writing."]) }
                if let resolved, let lastTurn = ts.last, StoryLogic.pendingCheck(lastTurn) != nil {
                    ts[ts.count - 1]["check_result"] = resolved
                    ts[ts.count - 1]["check_roll"] = resolved["roll"]
                    turn["check"] = [String: Any]()
                }
                if !ts.isEmpty {
                    ts[ts.count - 1]["next_action"] = llmAction ?? action
                }
                updated["turns"] = ts
                StoryLogic.applyArrival(story: &updated, turn: &turn)
                StoryLogic.applyTurnFeatures(story: &updated, turn: &turn)
                ts = (updated["turns"] as? [[String: Any]]) ?? []
                ts.append(turn)
                updated["turns"] = ts
                if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                self.story = updated
                self.beat = turn
                self.save()
                self.lastStats = runner.stats
                self.error = nil
                self.busy = false
            } catch {
                self.error = self.beatErrorMessage(runner, text, error)
                self.busy = false
            }
        }
    }

    private func beatErrorMessage(_ runner: LlamaRunner, _ text: String, _ error: Error) -> String {
        if let re = runner.error, !re.isEmpty {
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return re }
            return "\(re) The reply was not a usable story beat: \(error.localizedDescription)"
        }
        return "The model didn't return a usable story beat: \(error.localizedDescription)"
    }

    // MARK: - Undo (server.py handle_undo)

    func undo() {
        guard !busy else { return }
        var ts = turns
        guard ts.count > 1 else {
            error = "Nothing to undo \u{2014} this is the opening scene."
            return
        }
        var updated = story
        let removed = ts.removeLast()
        var last = ts[ts.count - 1]
        last.removeValue(forKey: "next_action")
        if let cr = last["check_result"] as? [String: Any], let crRoll = StoryLogic.intVal(cr["roll"]), (1...6).contains(crRoll) {
            let hasLock = (1...6).contains(StoryLogic.intVal(last["check_roll"]) ?? 0)
            if !hasLock { last["check_roll"] = crRoll }
        }
        last.removeValue(forKey: "check_result")
        ts[ts.count - 1] = last
        updated["turns"] = ts
        StoryLogic.rollbackTurnFeatures(story: &updated, removed: removed, remaining: ts)
        StoryLogic.pruneGuests(story: &updated, turns: ts)
        pruneGalleryForTurns(&updated)
        pruneMemoryForTurns(&updated)
        // Keep the current background if the beat we land on has no explicit bg_image of its own
        // (matches server.py handle_undo: backgrounds are never removed by undo).
        let undoneBg = StoryLogic.str(ts.last?["bg_image"])
        updated["background_image"] = undoneBg.isEmpty ? StoryLogic.str(updated["background_image"]) : undoneBg
        updated["current_scene"] = StoryLogic.str(ts.last?["scene_name"])
        story = updated
        beat = ts.last
        error = nil
        rawOutput = nil
        save()
    }

    // MARK: - Regenerate last beat (server.py handle_regenerate)

    func regenerate(using runner: LlamaRunner) {
        guard !busy, !runner.generating, !runner.loading else { return }
        var ts = turns
        guard ts.count >= 2 else {
            error = "There's nothing to regenerate yet - the opening scene is only written once."
            return
        }
        let last = ts[ts.count - 1]
        if StoryLogic.pendingCheck(last) != nil {
            error = "This moment is waiting on the dice - see the outcome first."
            return
        }
        let prev = ts[ts.count - 2]
        let prevAction = prev["next_action"] as? String
        let action = last["player_action"] as? String
        if prevAction == nil && action == nil {
            error = "This beat has no action to replay."
            return
        }
        let verbatim = StoryLogic.boolVal(last["player_verbatim"]) && !(action ?? "").isEmpty
        var trimmed = story
        var remaining = Array(ts.dropLast())
        let removedLast = last
        trimmed["turns"] = remaining
        StoryLogic.rollbackTurnFeatures(story: &trimmed, removed: removedLast, remaining: remaining)
        let tsCount = ts.count
        let llmAction = (prevAction != nil && prevAction != action) ? prevAction : nil
        let act = action ?? ""
        let msgs = StoryLogic.actionMessages(trimmed, action: act, llmAction: llmAction, verbatimInput: verbatim)
        busy = true
        error = nil
        rawOutput = nil
        lastStats = ""
        generateWithRetry(runner: runner, messages: msgs.messages,
                          expectReplyTo: StoryLogic.playerExpectsReply(act) ? act : "", maxTokens: 520) { [weak self] text, _ in
            guard let self else { return }
            self.rawOutput = text
            do {
                var turn = try StoryLogic.parseTurn(text, prev: remaining.last, story: trimmed)
                if verbatim {
                    turn["player_say"] = act
                    turn["player_verbatim"] = true
                }
                if turn["player_action"] == nil || turn["player_action"] is NSNull { turn["player_action"] = action ?? NSNull() }
                // Merge into the live story so saves / metadata edited while the beat was rewriting survive.
                var updated = self.story
                if ((updated["turns"] as? [[String: Any]])?.count ?? 0) != tsCount {
                    throw NSError(domain: "Lantern", code: 20, userInfo: [NSLocalizedDescriptionKey: "The story moved on while the model was writing."])
                }
                for k in ["guests", "phone", "status", "calendar", "current_outfit", "inventory", "skills", "relationships",
                          "sudden_event", "current_bgm"] {
                    if let v = trimmed[k] { updated[k] = v }
                }
                updated["turns"] = remaining
                StoryLogic.applyArrival(story: &updated, turn: &turn)
                if let prevTurn = remaining.last, prevTurn["check_result"] is [String: Any] {
                    turn["check"] = [String: Any]()
                }
                StoryLogic.applyTurnFeatures(story: &updated, turn: &turn)
                remaining = (updated["turns"] as? [[String: Any]]) ?? []
                remaining.append(turn)
                updated["turns"] = remaining
                StoryLogic.pruneGuests(story: &updated, turns: remaining)
                // server.py handle_regenerate: after replacing the last beat rebuild relationships from
                // the full (remaining + rewritten) turn list.
                StoryLogic.recomputeRelationships(story: &updated)
                pruneGalleryForTurns(&updated)
                pruneMemoryForTurns(&updated, dropEnd: true)
                if let scene = turn["scene_name"] as? String { updated["current_scene"] = scene }
                self.story = updated
                self.beat = turn
                self.save()
                self.lastStats = runner.stats
                self.error = nil
                self.busy = false
            } catch {
                self.error = self.beatErrorMessage(runner, text, error)
                self.busy = false
            }
        }
    }

    // MARK: - Saves (server.py handle_saves)

    private func saveSummary(_ e: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for k in ["id", "label", "created", "scene_name", "turn_count", "background_image"] { out[k] = e[k] }
        return out
    }

    func createSave(label: String = "") {
        guard !busy else { return }
        var saves = self.saves
        guard saves.count < StoryLogic.saveLimit else {
            error = "You already have \(StoryLogic.saveLimit) save points for this story. Delete one first."
            return
        }
        let last = turns.last ?? [:]
        var lab = label.trimmingCharacters(in: .whitespacesAndNewlines)
        if lab.isEmpty { lab = StoryLogic.str(last["scene_name"]).isEmpty ? "Save point" : StoryLogic.str(last["scene_name"]) }
        let snapshot = saveSnapshot()
        let now = Int(Date().timeIntervalSince1970)
        var entry: [String: Any] = ["id": String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10)),
                                    "label": String(lab.prefix(48)), "created": now]
        for (k, v) in snapshot { entry[k] = v }
        saves.append(entry)
        story["saves"] = saves
        save()
        error = nil
    }

    private func saveSnapshot() -> [String: Any] {
        let ts = turns
        let last = ts.last ?? [:]
        return [
            "turns": ts,
            "background_image": StoryLogic.str(story["background_image"]),
            "character_image": StoryLogic.str(story["character_image"]),
            "character_images": story["character_images"] ?? [String: Any](),
            "character_mood": StoryLogic.str(story["character_mood"]),
            "character_prompt": StoryLogic.str(story["character_prompt"]),
            "model": StoryLogic.str(story["model"]),
            "model_auto": StoryLogic.boolVal(story["model_auto"]),
            "scene_name": StoryLogic.str(last["scene_name"]),
            "turn_count": ts.count,
            "phone": story["phone"] ?? ["messages": [Any]()],
            "status": story["status"] ?? [String: Any](),
            "calendar": story["calendar"] ?? [String: Any](),
            "guests": story["guests"] ?? [Any](),
            "current_outfit": currentOutfit,
            "inventory": inventory,
            "skills": skills,
            "relationships": relationships,
            "gallery": story["gallery"] ?? [Any](),
            "pinned_facts": story["pinned_facts"] ?? [Any](),
            "memory": story["memory"] ?? [String: Any](),
            "roleplay_style": story["roleplay_style"] ?? [String: Any](),
            "lorebook": story["lorebook"] ?? [Any](),
            "event_cut_rules": story["event_cut_rules"] ?? [Any](),
            "sudden_event": story["sudden_event"] ?? [String: Any](),
            "current_bgm": StoryLogic.str(story["current_bgm"]),
            "character_outfits": story["character_outfits"] ?? [String: Any](),
        ]
    }

    func loadSave(_ id: String) {
        guard !busy else { return }
        guard var saves = story["saves"] as? [[String: Any]],
              let entry = saves.first(where: { StoryLogic.str($0["id"]) == id }) else {
            error = "Save point not found."
            return
        }
        var updated = story
        let ts = (entry["turns"] as? [[String: Any]]) ?? []
        updated["turns"] = ts
        for k in ["background_image", "character_image", "character_mood", "character_prompt"] {
            updated[k] = entry[k] ?? ""
        }
        updated["character_images"] = entry["character_images"] ?? [String: Any]()
        if let phone = entry["phone"] as? [String: Any] { updated["phone"] = phone }
        if let st = entry["status"] as? [String: Any] { updated["status"] = st }
        if StoryLogic.calendarDate(entry["calendar"] as? [String: Any]) != nil {
            updated["calendar"] = StoryLogic.normalizeCalendar(entry["calendar"], prev: nil, allowBackwards: true) ?? updated["calendar"]
        }
        if !StoryLogic.str(entry["model"]).isEmpty {
            updated["model"] = entry["model"]
            updated["model_auto"] = entry["model_auto"]
        }
        // Prompt v13 story extras + guests (older save points fall back to empty, like server.py).
        if let gs = entry["guests"] as? [Any] {
            updated["guests"] = gs.compactMap { $0 as? [String: Any] }
        } else {
            StoryLogic.pruneGuests(story: &updated, turns: ts)
        }
        updated["current_outfit"] = StoryLogic.str(entry["current_outfit"])
        if let inv = entry["inventory"] as? [Any] {
            updated["inventory"] = inv.map { StoryLogic.str($0) }
        } else {
            updated["inventory"] = [String]()
        }
        if let sk = entry["skills"] as? [String: Any] {
            updated["skills"] = sk
        } else {
            updated["skills"] = [String: Any]()
        }
        if let g = entry["gallery"] as? [Any] { updated["gallery"] = g }
        if let pf = entry["pinned_facts"] as? [Any] { updated["pinned_facts"] = pf }
        if let mem = entry["memory"] as? [String: Any] {
            if mem.isEmpty { updated.removeValue(forKey: "memory") } else { updated["memory"] = mem }
        }
        if let rs = entry["roleplay_style"] as? [String: Any] { updated["roleplay_style"] = rs }
        if let lb = entry["lorebook"] as? [Any] { updated["lorebook"] = lb }
        if let ec = entry["event_cut_rules"] as? [Any] { updated["event_cut_rules"] = ec }
        if let se = entry["sudden_event"] as? [String: Any] { updated["sudden_event"] = se }
        updated["current_bgm"] = StoryLogic.str(entry["current_bgm"])
        if let co = entry["character_outfits"] as? [String: Any] { updated["character_outfits"] = co }
        StoryLogic.recomputeRelationships(story: &updated)
        pruneGalleryForTurns(&updated)
        pruneMemoryForTurns(&updated)
        story = updated
        saves = (story["saves"] as? [[String: Any]]) ?? saves
        beat = ts.last
        beatSeq += 1
        error = nil
        rawOutput = nil
        save()
    }

    func deleteSave(_ id: String) {
        guard var saves = story["saves"] as? [[String: Any]] else { return }
        let before = saves.count
        saves.removeAll { StoryLogic.str($0["id"]) == id }
        if saves.count == before {
            error = "Save point not found."
            return
        }
        story["saves"] = saves
        error = nil
        save()
    }

    func deleteAllSaves() {
        guard !saves.isEmpty else { return }
        story["saves"] = [[String: Any]]()
        error = nil
        save()
    }

    // MARK: - Image results (P7/P8)

    /// Attach a painted/uploaded background to the beat it was made for (never to a newer beat).
    /// `fromDirector` is true for automatic paints of the live beat, so a starter story's opening
    /// background is remembered in the local intro cache (PC preset_cache_store_bg equivalent).
    func setBackgroundImage(_ url: String, turnTS: Int, fromDirector: Bool = false, renderTier: String = "") {
        guard !url.isEmpty else { return }
        var updated = story
        var ts = (updated["turns"] as? [[String: Any]]) ?? []
        // Strictly attach to the exact beat it was painted for: a late repaint that lands after
        // Undo/Regenerate removed that beat (or from another story) must never overwrite whatever
        // beat happens to be last now.
        guard let i = ts.firstIndex(where: { StoryLogic.intVal($0["ts"]) == turnTS }) else { return }
        ts[i]["bg_image"] = url
        if !renderTier.isEmpty { ts[i]["bg_render"] = renderTier }
        updated["turns"] = ts
        if i == ts.count - 1 { updated["background_image"] = url }
        story = updated
        let newTurns = (updated["turns"] as? [[String: Any]]) ?? []
        if let b = beat, let bts = StoryLogic.intVal(b["ts"]), let nb = newTurns.first(where: { StoryLogic.intVal($0["ts"]) == bts }) {
            beat = nb
        } else {
            beat = newTurns.last
        }
        save()
        if fromDirector {
            let pid = StoryLogic.str(updated["preset_id"])
            if !pid.isEmpty, pid != "custom", newTurns.count == 1 {
                library?.storePresetIntroBg(presetID: pid,
                                            playerName: StoryLogic.str(updated["player_name"]),
                                            pronouns: StoryLogic.str(updated["player_pronouns"]),
                                            bgImage: url,
                                            prompt: StoryLogic.str(newTurns[0]["bg_prompt"]))
            }
        }
    }

    /// Merge a painted character/guest sprite result (server "story" fields, or manual update).
    func applyCharacterImage(_ url: String, mood: String, guestID: String?, serverStory: [String: Any]?) {
        var updated = story
        if let s = serverStory {
            // Merge rather than clobber: a server repaint response only describes the sprite it
            // painted, so keeping existing sprites and guest entries makes concurrent paints safe.
            if let newImgs = s["character_images"] as? [String: Any] {
                var imgs = (updated["character_images"] as? [String: Any]) ?? [:]
                for (k, v) in newImgs { imgs[k] = v }
                updated["character_images"] = imgs
            }
            if let ci = s["character_image"] as? String, !ci.isEmpty { updated["character_image"] = ci }
            if let cm = s["character_mood"] as? String, !cm.isEmpty { updated["character_mood"] = cm }
            if let cp = s["character_prompt"] as? String, !cp.isEmpty { updated["character_prompt"] = cp }
            if let gs = s["guests"] as? [[String: Any]], !gs.isEmpty {
                var guests = (updated["guests"] as? [[String: Any]]) ?? []
                for incoming in gs {
                    let gid = StoryLogic.str(incoming["id"])
                    if gid.isEmpty { continue }
                    if let i = guests.firstIndex(where: { StoryLogic.str($0["id"]) == gid }) {
                        let oldImgs = (guests[i]["images"] as? [String: Any]) ?? [:]
                        var merged = guests[i]
                        for (k, v) in incoming where !(v is NSNull) { merged[k] = v }
                        if let newImgs = incoming["images"] as? [String: Any] {
                            var imgs = oldImgs
                            for (mk, mv) in newImgs { imgs[mk] = mv }
                            merged["images"] = imgs
                        }
                        guests[i] = merged
                    } else {
                        guests.append(incoming)
                    }
                }
                updated["guests"] = guests
            }
        } else if let gid = guestID, !gid.isEmpty {
            var guests = (updated["guests"] as? [[String: Any]]) ?? []
            if let i = guests.firstIndex(where: { StoryLogic.str($0["id"]) == gid }) {
                var g = guests[i]
                var imgs = (g["images"] as? [String: Any]) ?? [:]
                imgs[mood] = url
                g["images"] = imgs
                if StoryLogic.str(g["image"]).isEmpty { g["image"] = url }
                if StoryLogic.str(g["mood"]).isEmpty { g["mood"] = mood }
                guests[i] = g
                updated["guests"] = guests
            }
        } else {
            var imgs = (updated["character_images"] as? [String: Any]) ?? [:]
            imgs[mood] = url
            updated["character_images"] = imgs
            if StoryLogic.str(updated["character_image"]).isEmpty { updated["character_image"] = url }
            if StoryLogic.str(updated["character_mood"]).isEmpty { updated["character_mood"] = mood }
        }
        story = updated
        save()
    }

    /// Replace the lead character's art (redo character from the scene panel): new base picture,
    /// older mood sprites dropped so every mood falls back to the fresh one.
    func replaceCharacterArt(_ url: String) {
        guard !url.isEmpty else { return }
        var updated = story
        updated["character_images"] = ["calm": url]
        updated["character_image"] = url
        updated["character_mood"] = "calm"
        story = updated
        save()
    }

    /// Save an edited background prompt into the beat it belongs to.
    func setBackgroundPrompt(_ prompt: String, turnTS: Int) {
        var updated = story
        var ts = (updated["turns"] as? [[String: Any]]) ?? []
        if let i = ts.firstIndex(where: { StoryLogic.intVal($0["ts"]) == turnTS }) {
            ts[i]["bg_prompt"] = prompt
            updated["turns"] = ts
            story = updated
            // Keep the live beat in step too, otherwise Scene settings reopens with the old prompt.
            if let bts = StoryLogic.intVal(beat?["ts"]), bts == turnTS { beat = ts[i] }
        } else {
            story = updated
        }
        save()
    }

    /// Patch story-level fields (art style / accent / palette after "Apply style").
    func applyStoryEdit(_ updated: [String: Any]) {
        guard !updated.isEmpty else { return }
        story = updated
        save()
    }

    // MARK: - Story meta (server.py handle_story_meta)

    func updateMeta(title: String? = nil, description: String? = nil, features: [String: Bool]? = nil) {
        var updated = story
        if let title {
            let t = String(StoryLogic.replace(title, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
            if t.isEmpty { error = "Give your story a title."; return }
            updated["title"] = t
        }
        if let description {
            updated["description"] = String(StoryLogic.replace(description, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        }
        if let features {
            var f = StoryLogic.storyFeatures(updated)
            for (k, v) in features where StoryLogic.featureDefaults[k] != nil { f[k] = v }
            updated["features"] = f
        }
        StoryLogic.rebuildStoryPrompt(&updated)
        story = updated
        error = nil
        save()
    }

    /// Save the story-direction editor (roleplay style, lorebook, sudden event, event-cut rules).
    func updateDirection(roleplayStyle: [String: Any], lorebook: [[String: Any]],
                         suddenEvent: [String: Any], eventCutRules: [String]) {
        var updated = story
        updated["roleplay_style"] = StoryLogic.normalizeRoleplayStyle(roleplayStyle)
        updated["lorebook"] = StoryLogic.normalizeLorebook(lorebook)
        if let se = StoryLogic.normalizeSuddenEventInput(suddenEvent, existing: updated["sudden_event"] as? [String: Any]) {
            updated["sudden_event"] = se
        } else {
            updated.removeValue(forKey: "sudden_event")
        }
        updated["event_cut_rules"] = eventCutRules
            .map { String(StoryLogic.replace($0, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)) }
            .filter { !$0.isEmpty }
        StoryLogic.rebuildStoryPrompt(&updated)
        story = updated
        error = nil
        save()
    }

    // MARK: - Event cuts, gallery, memory recap, branches (prompt v13 parity)

    /// Append an event-cut entry to a gallery list once (deduped by image URL), like server.py handle_eventcut.
    private func recordEventCut(_ gallery: [[String: Any]], url: String, description: String, beatTs: Any?) -> [[String: Any]] {
        var out = gallery
        guard !url.isEmpty else { return out }
        if out.contains(where: { StoryLogic.str($0["image"]) == url }) { return out }
        let desc = String(StoryLogic.replace(description, pattern: "\\s+", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        let title = String(desc.prefix(54)).trimmingCharacters(in: .whitespacesAndNewlines)
        var entry: [String: Any] = [
            "id": String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10)),
            "title": title.isEmpty ? "Event cut" : title,
            "description": desc,
            "image": url,
            "created": Int(Date().timeIntervalSince1970),
        ]
        if let beatTs, !(beatTs is NSNull), !StoryLogic.str(beatTs).isEmpty { entry["beat_ts"] = beatTs }
        out.append(entry)
        return out
    }

    /// Add a collectible event-cut CG to the story gallery (no beat changes) and save locally.
    func addGallery(url: String, description: String, beatTs: Any? = nil) {
        guard !url.isEmpty else { return }
        let desc = String(StoryLogic.replace(description, pattern: "\\s+", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        guard !desc.isEmpty else { return }
        var updated = story
        updated["gallery"] = recordEventCut(gallery, url: url, description: desc, beatTs: beatTs)
        updated["updated"] = Int(Date().timeIntervalSince1970)
        story = updated
        save()
    }

    /// server.py handle_eventcut: attach a painted event-cut CG to its beat and the gallery, then save.
    func addEventCutImage(turnTs: String, url: String, description: String) {
        guard !url.isEmpty else { return }
        var updated = story
        var ts = (updated["turns"] as? [[String: Any]]) ?? []
        let idx: Int?
        if turnTs.isEmpty {
            idx = ts.isEmpty ? nil : ts.count - 1
        } else {
            idx = ts.firstIndex(where: { StoryLogic.str($0["ts"]) == turnTs })
        }
        guard let i = idx else { return }
        let fallback = StoryLogic.str(ts[i]["event_cut"])
        let desc = String(StoryLogic.replace(description.isEmpty ? fallback : description, pattern: "\\s+", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
        guard !desc.isEmpty else { return }
        ts[i]["event_cut"] = desc
        ts[i]["event_cut_image"] = url
        updated["turns"] = ts
        updated["gallery"] = recordEventCut(gallery, url: url, description: desc, beatTs: ts[i]["ts"])
        updated["updated"] = Int(Date().timeIntervalSince1970)
        story = updated
        if let b = beat, StoryLogic.str(b["ts"]) == StoryLogic.str(ts[i]["ts"]) { beat = ts[i] }
        save()
    }

    /// Pinned canon facts for this story (server.py `pinned_facts`): user-editable, permanent,
    /// never touched by auto-recap, injected into every beat's story state.
    var pinnedFacts: [String] { StoryLogic.normalizePinnedFacts(story["pinned_facts"]) }

    func setPinnedFacts(_ facts: [String]) {
        let clean = StoryLogic.normalizePinnedFacts(facts)
        var updated = story
        if clean.isEmpty { updated.removeValue(forKey: "pinned_facts") } else { updated["pinned_facts"] = clean }
        updated["updated"] = Int(Date().timeIntervalSince1970)
        story = updated
        save()
    }

    /// Store a story-bible memory recap (server.py api_story_memory) on the story and persist it.
    /// `pinned` is the server's merged canon list (existing + AI auto-pinned); nil leaves it untouched.
    func applyMemory(_ memory: [String: Any], pinned: [String]? = nil) {
        guard !memory.isEmpty else { return }
        var updated = story
        updated["memory"] = memory
        if let pinned = pinned {
            let clean = StoryLogic.normalizePinnedFacts(pinned)
            if clean.isEmpty { updated.removeValue(forKey: "pinned_facts") } else { updated["pinned_facts"] = clean }
        }
        updated["updated"] = Int(Date().timeIntervalSince1970)
        story = updated
        save()
    }

    /// Drop gallery entries tied to beats that are no longer in the story (server.py helper).
    private func pruneGalleryForTurns(_ s: inout [String: Any]) {
        let kept = Set(((s["turns"] as? [[String: Any]]) ?? []).map { StoryLogic.str($0["ts"]) })
        let all = ((s["gallery"] as? [Any])?.compactMap { $0 as? [String: Any] }) ?? []
        s["gallery"] = all.filter { g in
            let bt = g["beat_ts"]
            if bt == nil || bt is NSNull { return true }
            return kept.contains(StoryLogic.str(bt))
        }
    }

    /// Drop a memory recap that points past the current turns (server.py helper).
    private func pruneMemoryForTurns(_ s: inout [String: Any], dropEnd: Bool = false) {
        guard let mem = s["memory"] as? [String: Any] else { return }
        let at = StoryLogic.intVal(mem["at_turn"]) ?? 0
        let n = ((s["turns"] as? [[String: Any]]) ?? []).count
        if at <= 0 || at > n || (dropEnd && at >= n) {
            s.removeValue(forKey: "memory")
        }
    }

    /// server.py api_story_branch: alternate copy truncated to the first n beats (rewind & retry).
    /// Writes Documents/Stories/<id>.json and returns the new story without switching to it.
    func branchStory(upTo n: Int) -> [String: Any]? {
        let ts = turns
        guard !ts.isEmpty else { return nil }
        let keep = max(1, min(ts.count, n))
        var new = story
        let now = Int(Date().timeIntervalSince1970)
        let newTurns = Array(ts.prefix(keep))
        new["id"] = StoryLogic.newStoryID()
        // A branch is its own story on iOS: don't let LibraryStore.reload() collapse it as a
        // duplicate of the starter preset it was branched from.
        new["preset_id"] = "custom"
        new["turns"] = newTurns
        new["saves"] = [[String: Any]]()
        let keptTS = Set(newTurns.map { StoryLogic.str($0["ts"]) })
        let allGallery = ((story["gallery"] as? [Any])?.compactMap { $0 as? [String: Any] }) ?? []
        new["gallery"] = allGallery.filter { g in
            let bt = g["beat_ts"]
            if bt == nil || bt is NSNull { return true }
            return keptTS.contains(StoryLogic.str(bt))
        }
        // Last kept beat's real timestamp bounds texts sent between beats (player/reply messages
        // have ts but no turn_ts) — mirrors server.py handle_branch.
        let cutoff = newTurns.compactMap { StoryLogic.intVal($0["ts"]) }.max() ?? now
        var phone = (new["phone"] as? [String: Any]) ?? ["messages": [Any]()]
        let allMsgs = (phone["messages"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        phone["messages"] = allMsgs.filter { m in
            let tt = m["turn_ts"]
            if let tt, !(tt is NSNull) {
                return keptTS.contains(StoryLogic.str(tt))
            }
            guard let ts = StoryLogic.intVal(m["ts"]) else { return false }
            return ts <= cutoff
        }
        new["phone"] = phone
        StoryLogic.pruneGuests(story: &new, turns: newTurns)
        let last = newTurns.last ?? [:]
        let lastBg = StoryLogic.str(last["bg_image"])
        new["background_image"] = lastBg.isEmpty ? StoryLogic.str(story["background_image"]) : lastBg
        let lastScene = StoryLogic.str(last["scene_name"])
        new["current_scene"] = lastScene.isEmpty ? StoryLogic.str(story["current_scene"]) : lastScene
        let lastOutfit = StoryLogic.str(last["outfit"])
        new["current_outfit"] = lastOutfit.isEmpty ? StoryLogic.str(story["current_outfit"]) : lastOutfit
        new["inventory"] = (last["inventory"] as? [Any])?.map { StoryLogic.str($0) } ?? inventory
        new["skills"] = (last["skills"] as? [String: Any]) ?? skills
        if let cal = last["calendar"] as? [String: Any] { new["calendar"] = cal }
        if let snap = last["status"] as? [String: Any] {
            var st: [String: String] = [:]
            for k in StoryLogic.statusKeys { st[k] = String(StoryLogic.str(snap[k]).prefix(60)) }
            new["status"] = st
        } else {
            new["status"] = StoryLogic.emptyStatus()
        }
        // A recap written after the kept beats describes future events: drop it.
        if let mem = new["memory"] as? [String: Any] {
            let at = StoryLogic.intVal(mem["at_turn"]) ?? 0
            if at <= 0 || at > keep { new.removeValue(forKey: "memory") }
        } else if new["memory"] != nil {
            new.removeValue(forKey: "memory")
        }
        StoryLogic.recomputeRelationships(story: &new)
        let trimmedTitle = StoryLogic.str(story["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = trimmedTitle.isEmpty ? "Untitled" : trimmedTitle
        new["title"] = String((baseTitle + " \u{2014} branch").prefix(60))
        new["parent_id"] = StoryLogic.str(story["id"])
        new["parent_title"] = baseTitle
        new["branched_at_turn"] = keep
        new["created"] = now
        new["updated"] = now
        guard saveStoryDict(new) else { return nil }
        library?.reload()
        library?.queueStoryPush(new)
        return new
    }

    /// Open a story dict (e.g. a freshly created branch) as the live story and persist it.
    func switchToStory(_ d: [String: Any]) {
        guard !busy, !d.isEmpty else { return }
        _ = open(d)
    }

    // MARK: - Virtual phone (server.py phone_reply / handle_phone)

    func sendPhone(_ raw: String, using runner: LlamaRunner) {
        let text = String(StoryLogic.replace(raw, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard features["phone"] == true else {
            error = "Phone messaging is turned off for this story."
            return
        }
        guard !phoneBusy, !runner.generating, !runner.loading, !text.isEmpty else { return }
        phoneBusy = true
        error = nil
        let now = Int(Date().timeIntervalSince1970)
        var updated = story
        var phone = (updated["phone"] as? [String: Any]) ?? ["messages": [Any]()]
        var msgs = (phone["messages"] as? [[String: Any]]) ?? []
        msgs.append(["from": "me", "text": text, "ts": now])
        if msgs.count > StoryLogic.phoneMaxMessages { msgs = Array(msgs.suffix(StoryLogic.phoneMaxMessages)) }
        phone["messages"] = msgs
        updated["phone"] = phone
        story = updated
        save()
        let snapshot = story
        let sid = storyID
        let charName = StoryLogic.str(story["character_name"])
        let replyMsgs = StoryLogic.phoneReplyMessages(story: snapshot, incoming: text)
        let prompt = StoryLogic.renderChatML(messages: replyMsgs)
        runner.generate(prompt: prompt, maxTokens: 140) { [weak self] out, _, _ in
            guard let self else { return }
            // The player may have gone Home and opened another story while the reply was writing:
            // only append to the story that sent the text.
            guard self.storyID == sid else { self.phoneBusy = false; return }
            let reply = StoryLogic.parsePhoneReply(out, charName: charName)
            if !reply.isEmpty {
                var fresh = self.story
                var ph = (fresh["phone"] as? [String: Any]) ?? ["messages": [Any]()]
                var mm = (ph["messages"] as? [[String: Any]]) ?? []
                mm.append(["from": "them", "text": reply, "ts": Int(Date().timeIntervalSince1970), "reply": true])
                if mm.count > StoryLogic.phoneMaxMessages { mm = Array(mm.suffix(StoryLogic.phoneMaxMessages)) }
                ph["messages"] = mm
                fresh["phone"] = ph
                self.story = fresh
                self.save()
            } else {
                self.error = "The model didn't send a text back. Try again."
            }
            self.phoneBusy = false
        }
    }
}
