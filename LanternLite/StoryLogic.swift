import Foundation

/// Port of Lantern server.py's prompt + beat-parsing logic for the iOS proof.
/// Matches server.py: run_turn (opening), calendar_context, parse_turn (subset relevant to the opening
/// beat + the fields saved back to the story JSON).
enum StoryLogic {

    // MARK: - Calendar helpers (server.py)

    private static let weekdays = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
    private static let months = ["January", "February", "March", "April", "May", "June", "July",
                                 "August", "September", "October", "November", "December"]
    private static let partNotes: [String: String] = [
        "late night": "deep night - dark, quiet and cold, most people asleep; write the scene as late night",
        "early morning": "first grey light, cold and still, hardly anyone about",
        "morning": "morning light, the day getting going",
        "afternoon": "daylight afternoon",
        "evening": "fading light, lamps coming on",
        "night": "nighttime - dark, lamps and moonlight",
    ]

    static func calendarDate(_ cal: [String: Any]?) -> Date? {
        guard let cal,
              let y = intVal(cal["year"]), let mo = intVal(cal["month"]), let d = intVal(cal["day"]),
              let h = intVal(cal["hour"]), let mi = intVal(cal["minute"]) else { return nil }
        var c = DateComponents()
        c.year = y; c.month = mo; c.day = d; c.hour = h; c.minute = mi
        var cal2 = Calendar(identifier: .gregorian)
        cal2.timeZone = TimeZone.current
        return cal2.date(from: c)
    }

    private static func intVal(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    static func normalizeCalendar(_ raw: Any?, prev: [String: Any]?, allowBackwards: Bool) -> [String: Any]? {
        guard let raw = raw as? [String: Any],
              let y = intVal(raw["year"]), let mo = intVal(raw["month"]), let d = intVal(raw["day"]),
              let h = intVal(raw["hour"]), let mi = intVal(raw["minute"]),
              (1000...9999).contains(y), (1...12).contains(mo), (1...31).contains(d),
              (0...23).contains(h), (0...59).contains(mi) else {
            return prev
        }
        let dict: [String: Any] = ["year": y, "month": mo, "day": d, "hour": h, "minute": mi]
        guard let dt = calendarDate(dict) else { return prev }
        // Reject impossible dates like Feb 31 (Calendar rolls them over; verify round-trip).
        var comps = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: dt)
        comps.calendar = Calendar(identifier: .gregorian)
        if comps.month != mo || comps.day != d { return prev }
        if let p = prev, !allowBackwards, let pdt = calendarDate(p), dt < pdt { return prev }
        return dict
    }

    static func calendarPhrase(_ cal: [String: Any]?) -> String {
        guard let cal, let dt = calendarDate(cal) else { return "" }
        let cal2 = Calendar(identifier: .gregorian)
        let comps = cal2.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: dt)
        let h24 = comps.hour ?? 0
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        let ampm = h24 < 12 ? "AM" : "PM"
        let minute = String(format: "%02d", comps.minute ?? 0)
        let wd = weekdays[((comps.weekday ?? 1) + 5) % 7]
        let mo = months[((comps.month ?? 1) - 1 + 12) % 12]
        return "\(wd), \(mo) \(comps.day ?? 1), \(comps.year ?? 0), \(h12):\(minute) \(ampm)"
    }

    static func partOfDay(_ hour: Int) -> String {
        let h = ((hour % 24) + 24) % 24
        if h >= 23 || h < 5 { return "late night" }
        if h < 7 { return "early morning" }
        if h < 12 { return "morning" }
        if h < 17 { return "afternoon" }
        if h < 21 { return "evening" }
        return "night"
    }

    static func calendarContext(_ cal: [String: Any]?, opening: Bool) -> String {
        let dt = calendarDate(cal) ?? Date()
        let cal2 = Calendar(identifier: .gregorian)
        let comps = cal2.dateComponents([.year, .month, .day, .hour, .minute], from: dt)
        let norm: [String: Any] = ["year": comps.year ?? 0, "month": comps.month ?? 1, "day": comps.day ?? 1,
                                   "hour": comps.hour ?? 0, "minute": comps.minute ?? 0]
        let phase = partOfDay(comps.hour ?? 0)
        let phrase = calendarPhrase(norm)
        let note = partNotes[phase] ?? phase
        if opening {
            return "[Story calendar anchor - real-world date, for the date only: \(phrase). The SETTING and the opening brief decide the time of day: "
                + "if they say midnight, late night, night, dawn, dusk, morning, noon, afternoon or evening, the opening clock MUST be at that time "
                + "(midnight = 00:00-01:00, i.e. 12:00-1:00 AM), NOT at this anchor's hour. Only if the setting gives no clue, start near the anchor's time of day. "
                + "Return the opening \"calendar\": {year, month, day, hour, minute} (24-hour clock) and write the opening to match that hour: "
                + "midnight and late night are dark and quiet, never afternoon or morning.]"
        }
        return "[Current date & time: \(phrase) (\(phase) - \(note)). Write this beat to match the time of day, and make the \"calendar\" you return match the story: "
            + "if the player's action spans time - waiting, sleeping, a journey, \"two hours later\", \"the next morning\" - add that much time to the clock "
            + "(e.g. 11:40 PM + two hours = 1:40 AM the next day); a short exchange still moves a few minutes. Never go backwards.]"
    }

    // MARK: - Prompt (server.py run_turn opening branch)

    static func openingInstruction(_ story: [String: Any]) -> String {
        let cname0 = (story["character_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cname = cname0.isEmpty ? "the lead character" : cname0
        var opening = "Begin the story now, exactly in the SETTING described above. Write a strong opening beat that hooks "
            + "the reader: set the place, time and mood in 1-3 vivid sentences of narration; bring " + cname + " on "
            + "stage with one memorable line of dialogue (set speaker to " + cname + "); plant a clear tension or "
            + "question that makes the player want to act. Do not set a check unless the opening itself is already a "
            + "moment of real danger. player_say stays \"\" on the opening. End with 2-4 choices."
        let brief0 = story["opening_brief"] as? String ?? ""
        let brief = brief0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !brief.isEmpty {
            let clipped = String(brief.prefix(600))
            opening += " Opening brief from the player (weave it in naturally): " + clipped
        }
        return opening
    }

    static func openingMessages(_ story: [String: Any]) -> (system: String, user: String) {
        let cal = story["calendar"] as? [String: Any]
        let note = calendarContext(cal, opening: true)
        var sys = (story["system_prompt"] as? String ?? "")
        sys = sys.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        sys += "\n\n" + note
        let user = note + "\n" + openingInstruction(story)
        return (sys, user)
    }

    static let verbatimInputNote = "PLAYER INPUT \u{2014} VERBATIM (input assist is OFF for this beat)\n"
        + "- The player types their own lines and actions, and the app shows that message exactly as written. "
        + "Never rewrite, correct, translate, expand, soften or paraphrase the player's words, and never guess what "
        + "they \"meant to say\".\n"
        + "- Set \"player_say\" to \"\" - the app fills in the player's exact typed message itself.\n"
        + "- Treat the player's message literally as what they say or do, and write \"narration\" and \"dialogue\" as the "
        + "reaction to it. If they ask or say something, answer it in \"dialogue\" with \"speaker\" set."

    // MARK: - ChatML prompt (Qwen template from the GGUF, thinking off)

    static func renderChatML(messages: [(role: String, content: String)]) -> String {
        var out = ""
        for m in messages {
            out += "<|im_start|>" + m.role + "\n" + m.content + "<|im_end|>\n"
        }
        out += "<|im_start|>assistant\n\n\n\n"   // empty think block = thinking off
        return out
    }

    static func openingPrompt(_ story: [String: Any]) -> String {
        let msgs = openingMessages(story)
        return renderChatML(messages: [("system", msgs.system.trimmingCharacters(in: .whitespacesAndNewlines)),
                                       ("user", msgs.user)])
    }

    /// server.py run_turn: full message list for an action beat (history + action).
    static func actionMessages(_ story: [String: Any], action: String) -> (system: String, messages: [(role: String, content: String)]) {
        let cal = story["calendar"] as? [String: Any]
        let calNote = calendarContext(cal, opening: false)
        var sys = story["system_prompt"] as? String ?? ""
        sys = sys.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        sys += "\n\n" + verbatimInputNote
        if !calNote.isEmpty { sys += "\n\n" + calNote }
        var messages: [(String, String)] = [("system", sys)]
        let history = (story["turns"] as? [[String: Any]]) ?? []
        let keep = 24
        let recent = history.count > keep ? Array(history.suffix(keep)) : history
        for (i, t) in recent.enumerated() {
            var turn = t
            if i == recent.count - 1 { turn.removeValue(forKey: "next_action") }
            messages.append(("assistant", turnToText(turn)))
            if let na = turn["next_action"] as? String, !na.isEmpty {
                messages.append(("user", na))
            }
        }
        messages.append(("user", calNote + "\n" + action))
        return (sys, messages)
    }

    static func actionPrompt(_ story: [String: Any], action: String) -> String {
        let m = actionMessages(story, action: action)
        return renderChatML(messages: m.messages)
    }

    /// server.py turn_to_text — how past beats are shown to the model as its own earlier replies.
    static func turnToText(_ t: [String: Any]) -> String {
        var lines: [String] = []
        let scene = (t["scene_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (t["scene_tag"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "unknown"
        lines.append("[scene: \(scene)]")
        let calText = calendarPhrase(t["calendar"] as? [String: Any])
        if !calText.isEmpty { lines.append("[date & time: \(calText)]") }
        if let arr = t["arrive"] as? [String: Any], let name = arr["name"] as? String, !name.isEmpty {
            let role = (arr["role"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "a new face"
            lines.append("[\(name) enters the scene: \(role)]")
        }
        if let n = t["narration"] as? String, !n.isEmpty { lines.append(n) }
        if let ps = t["player_say"] as? String, !ps.isEmpty { lines.append("Player: \"\(ps)\"") }
        if let d = t["dialogue"] as? String, !d.isEmpty {
            let sp = (t["speaker"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "???"
            lines.append("\(sp): \"\(d)\"")
        }
        if let chk = t["check"] as? [String: Any], let reason = chk["reason"] as? String, !reason.isEmpty {
            let trait = (chk["trait"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Luck"
            lines.append("[Luck check: \(reason) (\(trait) \(chk["target"] ?? 0)+)]")
        }
        if let texts = t["texts"] as? [String] {
            for tx in texts where !tx.isEmpty { lines.append("[phone text sent by the lead character: \"\(tx)\"]") }
        }
        if let st = t["status"] as? [String: Any] {
            let bits = statusKeys.compactMap { k -> String? in
                let v = (st[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : "\(k)=\(v)"
            }
            if !bits.isEmpty { lines.append("[status: " + bits.joined(separator: ", ") + "]") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - parse_turn (server.py subset)

    private static let moodValues = ["calm", "happy", "angry", "surprised", "sad"]
    private static let statusKeys = ["location", "weather", "money", "condition"]

    static func parseTurn(_ text: String, prev: [String: Any]?, story: [String: Any]) throws -> [String: Any] {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        s = replace(s, pattern: "^\\s*```(?:json)?\\s*", with: "", flags: [.caseInsensitive])
        s = replace(s, pattern: "\\s*```\\s*$", with: "")
        guard let i = s.firstIndex(of: "{"), let j = s.lastIndex(of: "}"), i < j else {
            throw NSError(domain: "Lantern", code: 10, userInfo: [NSLocalizedDescriptionKey: "The model reply contained no JSON object."])
        }
        let jsonText = String(s[i...j])
        guard let data = jsonText.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Lantern", code: 11, userInfo: [NSLocalizedDescriptionKey: "The model reply was not valid JSON."])
        }

        var narration = (obj["narration"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var dialogue = (obj["dialogue"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        var playerSay = (obj["player_say"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if narration.isEmpty && dialogue.isEmpty && playerSay.isEmpty {
            throw NSError(domain: "Lantern", code: 12, userInfo: [NSLocalizedDescriptionKey: "The model reply had no narration, player_say or dialogue."])
        }
        var speaker = (obj["speaker"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        speaker = speaker.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        let lowSpeaker = speaker.lowercased()
        if ["narrator", "none", "n/a", "unknown", "null", "-", "\u{2014}"].contains(lowSpeaker) { speaker = "" }
        if speaker.isEmpty && !dialogue.isEmpty {
            let cn = (story["character_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !cn.isEmpty { speaker = cn }
        }
        if prev == nil && !playerSay.isEmpty {
            let first = playerSay.first
            let startsQuote = first == "\"" || first == "\u{201C}" || first == "\u{2018}"
            if !startsQuote {
                narration = narration.isEmpty ? playerSay : (narration + "\n\n" + playerSay)
                playerSay = ""
            }
        }

        // choices
        var choices: [String] = []
        if let rawChoices = obj["choices"] as? [Any] {
            for item in rawChoices {
                var c: String
                if let d = item as? [String: Any] {
                    c = (d["text"] as? String) ?? (d["label"] as? String) ?? (d["choice"] as? String) ?? ""
                } else if let s2 = item as? String {
                    c = s2
                } else { continue }
                c = c.trimmingCharacters(in: .whitespacesAndNewlines)
                c = replace(c, pattern: "[\"\\u201D\\u201C]+\\s*\\.$", with: ".")
                c = c.trimmingCharacters(in: .whitespacesAndNewlines)
                c = c.trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).trimmingCharacters(in: .whitespacesAndNewlines)
                if !c.isEmpty && !choices.contains(c) { choices.append(c) }
            }
        }
        choices = Array(choices.prefix(4))
        for extra in ["Wait and listen", "Look around"] {
            if choices.count >= 2 { break }
            if !choices.contains(extra) { choices.append(extra) }
        }

        // scene
        let rawScene = replace(obj["scene_name"] as? String ?? "", pattern: "\\s+", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let sceneName = String(rawScene.prefix(80))
        let rawTag = (obj["scene_tag"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let newBgPrompt = (obj["bg_prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let moodRaw = (obj["mood"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mood = moodValues.contains(moodRaw) ? moodRaw : "calm"
        let rawTier = (obj["bg_tier"] as? String ?? "").lowercased()
        let bgTier = ["advanced", "high", "hires", "detailed"].contains(rawTier) ? "advanced" : "standard"

        let tagSrc = rawTag.isEmpty ? (sceneName.isEmpty ? "scene" : sceneName) : rawTag
        let tag = String(replace(tagSrc.lowercased(), pattern: "[^a-z0-9]+", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(48))
        let finalTag = tag.isEmpty ? "scene" : tag

        // Same-scene freeze on later beats (server.py _same_scene, compact port): keep the previous
        // scene tag/name/bg recipe so a beat in the same place reuses it.
        var outTag = finalTag
        var outSceneName = sceneName.isEmpty ? finalTag.replacingOccurrences(of: "-", with: " ").capitalized : sceneName
        var outBgPrompt = newBgPrompt.isEmpty ? sceneName : newBgPrompt
        var outBgTier = bgTier
        var outBgImage = ""
        if let prev {
            if rawTag.isEmpty && sceneName.isEmpty {
                outTag = prev["scene_tag"] as? String ?? "scene"
                outSceneName = prev["scene_name"] as? String ?? "Unknown scene"
                outBgPrompt = prev["bg_prompt"] as? String ?? ""
                outBgTier = prev["bg_tier"] as? String ?? "standard"
                outBgImage = prev["bg_image"] as? String ?? ""
            } else if sameScene(prev, tag: finalTag, name: sceneName) {
                if let pt = prev["scene_tag"] as? String, !pt.isEmpty { outTag = pt }
                if let pn = prev["scene_name"] as? String, !pn.isEmpty { outSceneName = pn }
                if let pb = prev["bg_prompt"] as? String, !pb.isEmpty { outBgPrompt = pb }
                if let pti = prev["bg_tier"] as? String, !pti.isEmpty { outBgTier = pti }
                outBgImage = prev["bg_image"] as? String ?? ""
            }
        }

        // arrive
        var arrive: [String: Any] = [:]
        if let rawArr = obj["arrive"] as? [String: Any] {
            let aName = replace(rawArr["name"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let aRole = replace(rawArr["role"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let aLook = replace(rawArr["look"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let playerName = (story["player_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let charName = (story["character_name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let bad: Set<String> = [playerName, charName, "narrator", "none", "nobody", "no one", "you"]
            if !aName.isEmpty && !bad.contains(aName.lowercased()) {
                arrive = ["name": String(aName.prefix(40)), "role": String(aRole.prefix(300)), "look": String(aLook.prefix(300))]
            }
        }

        // check
        var check: [String: Any] = [:]
        if let rawChk = obj["check"] as? [String: Any] {
            let cReason = replace(rawChk["reason"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let cTrait = replace(rawChk["trait"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let cFail = replace(rawChk["fail"] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            let cTarget = intVal(rawChk["target"]) ?? 0
            if !cReason.isEmpty && (2...6).contains(cTarget) {
                check = ["reason": String(cReason.prefix(120)), "trait": cTrait.isEmpty ? "Luck" : String(cTrait.prefix(24)),
                         "target": cTarget, "fail": String(cFail.prefix(140))]
            }
        }

        // texts
        var texts: [String] = []
        if let rawTexts = obj["texts"] as? [Any] {
            for item in rawTexts {
                var tx = ""
                if let d = item as? [String: Any] {
                    tx = (d["text"] as? String) ?? (d["message"] as? String) ?? (d["body"] as? String) ?? ""
                } else if let t = item as? String { tx = t }
                tx = replace(tx, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                tx = String(tx.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).prefix(240))
                if !tx.isEmpty && !texts.contains(tx) { texts.append(tx) }
            }
        }
        texts = Array(texts.prefix(3))

        // status
        var status: [String: String] = [:]
        let rawStatus = obj["status"] as? [String: Any] ?? [:]
        for k in statusKeys {
            let v = replace(rawStatus[k] as? String ?? "", pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            status[k] = String(v.prefix(60))
        }

        // calendar: opening may pick any time; validate against story calendar base
        let baseCal = normalizeCalendar(story["calendar"], prev: nil, allowBackwards: true)
        let cal = normalizeCalendar(obj["calendar"], prev: baseCal, allowBackwards: prev == nil) ?? baseCal ?? [:]

        return [
            "narration": narration,
            "player_say": playerSay,
            "speaker": speaker,
            "dialogue": dialogue,
            "choices": choices,
            "scene_tag": outTag,
            "scene_name": outSceneName,
            "bg_prompt": outBgPrompt,
            "bg_tier": outBgTier,
            "bg_image": outBgImage,
            "mood": mood,
            "arrive": arrive,
            "check": check,
            "texts": texts,
            "status": status,
            "calendar": cal,
            "player_action": NSNull(),
            "ts": Int(Date().timeIntervalSince1970),
        ]
    }

    // MARK: - Same-scene detection (compact port of server.py _same_scene)

    private static let sceneStopwords: Set<String> = [
        "the", "a", "an", "of", "at", "in", "on", "to", "and", "or", "by", "with", "near", "into",
        "interior", "exterior", "inside", "outside", "night", "day", "morning", "evening", "afternoon",
        "dusk", "dawn", "noon", "midnight", "late", "early", "sunrise", "sunset", "twilight", "time", "scene",
    ]

    private static func sceneCore(_ text: String?) -> Set<String> {
        guard let text, !text.isEmpty else { return [] }
        var words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { $0.count > 1 }
        words = words.map { w in
            if w.count > 3 && w.hasSuffix("s") && !w.hasSuffix("ss") { return String(w.dropLast()) }
            return w
        }
        return Set(words.filter { !sceneStopwords.contains($0) })
    }

    private static func sameScene(_ prev: [String: Any], tag: String, name: String) -> Bool {
        let prevTag = prev["scene_tag"] as? String ?? ""
        let prevName = prev["scene_name"] as? String ?? ""
        if !tag.isEmpty, tag == prevTag { return true }
        let prevSets = [sceneCore(prevTag), sceneCore(prevName)].filter { !$0.isEmpty }
        let newSets = [sceneCore(tag), sceneCore(name)].filter { !$0.isEmpty }
        for a in prevSets {
            for b in newSets {
                if a == b { return true }
                let inter = a.intersection(b)
                if inter.isEmpty { continue }
                if (inter == a || inter == b) && min(a.count, b.count) >= 2 { return true }
                if 2.0 * Double(inter.count) / Double(a.count + b.count) >= 0.7 { return true }
            }
        }
        return false
    }

    // MARK: - Regex helper

    private static func replace(_ s: String, pattern: String, with template: String,
                                flags: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: flags) else { return s }
        let range = NSRange(s.startIndex..., in: s)
        return re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: template)
    }
}
