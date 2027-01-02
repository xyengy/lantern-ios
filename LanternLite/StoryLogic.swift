import Foundation

/// Port of Lantern server.py's prompt + beat-parsing + feature logic for iOS.
/// Matches server.py: calendar, prompt v13 (SYSTEM_TEMPLATE + feature rules + story extras + build_system_prompt),
/// run_turn message building, parse_turn, turn_to_text, dice checks, arrivals/guests, phone, status,
/// story extras (outfit, event cut, relationships, inventory, skills), story state context and memory.
enum StoryLogic {

    static let promptVersion = 14
    static let textMax = 3
    static let textChars = 240
    static let phoneMaxMessages = 300
    static let maxGuests = 6
    static let saveLimit = 12
    static let statusKeys = ["location", "weather", "money", "condition", "mood", "pose", "goal", "thought"]
    static let defaultStatusFields = ["location", "weather", "money", "condition"]
    static let statusLabels: [String: String] = [
        "location": "Location", "weather": "Weather", "money": "Money", "condition": "Condition",
        "mood": "Mood", "pose": "Pose", "goal": "Goal", "thought": "Thought",
    ]
    /// Up to 4 valid HUD fields, in the order stored in the comma-separated preference.
    static func normalizeStatusFields(_ raw: String) -> [String] {
        var out: [String] = []
        for piece in raw.split(separator: ",") {
            let k = piece.trimmingCharacters(in: .whitespacesAndNewlines)
            if statusKeys.contains(k), !out.contains(k) { out.append(k) }
            if out.count == 4 { break }
        }
        return out
    }
    static let moodValues = ["calm", "happy", "angry", "surprised", "sad"]

    // MARK: - Small helpers

    static func intVal(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let n = v as? NSNumber { return n.intValue }
        if let s = v as? String { return Int(s.trimmingCharacters(in: .whitespaces)) }
        if let d = v as? Double { return Int(d) }
        return nil
    }

    static func boolVal(_ v: Any?) -> Bool {
        if let b = v as? Bool { return b }
        if let n = v as? NSNumber { return n.boolValue }
        if let s = v as? String { return ["1", "true", "yes", "on"].contains(s.lowercased()) }
        return false
    }

    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let v, !(v is NSNull) { return "\(v)" }
        return ""
    }

    static func replace(_ s: String, pattern: String, with template: String,
                        flags: NSRegularExpression.Options = []) -> String {
        guard let re = try? NSRegularExpression(pattern: pattern, options: flags) else { return s }
        let range = NSRange(s.startIndex..., in: s)
        return re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: template)
    }

    /// Best-effort: pull the JSON object out of a model reply (for quick checks / phone replies).
    static func jsonObject(in text: String) -> [String: Any]? {
        guard let i = text.firstIndex(of: "{"), let j = text.lastIndex(of: "}"), i < j,
              let d = try? JSONSerialization.jsonObject(with: Data(text[i...j].utf8)) as? [String: Any] else { return nil }
        return d
    }

    static func newStoryID() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
    }

    // MARK: - New story factories (server.py new_story)

    private static func baseStory(title: String, description: String, presetID: String, premise: String,
                                  playerName: String, playerPronouns: String, playerRole: String,
                                  charName: String, charRole: String, characterLook: String,
                                  artStyle: String, artStyleID: String, accent: String, palette: [String],
                                  features: [String: Bool], tone: String, openingBrief: String) -> [String: Any] {
        let now = Int(Date().timeIntervalSince1970)
        let pn = String(playerName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        let name = pn.isEmpty ? "Traveler" : pn
        return [
            "id": newStoryID(),
            "created": now,
            "updated": now,
            "title": title,
            "description": description,
            "preset_id": presetID,
            "premise": premise,
            "player_name": name,
            "player_pronouns": playerPronouns,
            "player_role": playerRole,
            "character_name": charName,
            "character_role": charRole,
            "character_look": characterLook,
            "art_style": artStyle,
            "art_style_id": artStyleID,
            "accent": accent,
            "palette": palette,
            "model": "",
            "model_auto": true,
            "prompt_version": promptVersion,
            "system_prompt": buildSystemPrompt(title: title, premise: premise, charName: charName, charRole: charRole,
                                               playerName: name, playerRole: playerRole, artStyle: artStyle,
                                               playerPronouns: playerPronouns, features: features, tone: tone,
                                               characterLook: characterLook),
            "features": features,
            "tone": tone,
            "opening_brief": openingBrief,
            "cover_image": "",
            "phone": ["messages": [Any]()],
            "status": emptyStatus(),
            "calendar": nowCalendar(),
            "turns": [Any](),
            "saves": [Any](),
            "guests": [Any](),
        ]
    }

    static func makePresetStory(preset: [String: Any], playerName: String,
                                introTurn: [String: Any]? = nil, introBg: String = "",
                                characterImages: [String: String] = [:],
                                playerPronouns: String = "") -> [String: Any]? {
        guard let pid = preset["id"] as? String, let char = preset["character"] as? [String: Any] else { return nil }
        let title = str(preset["title"])
        let charName = str(char["name"])
        var story = baseStory(
            title: title,
            description: String(str(preset["tagline"]).prefix(240)),
            presetID: pid,
            premise: str(preset["premise"]),
            playerName: playerName,
            // Windows presets never carry the profile's pronouns (only custom stories do).
            playerPronouns: "",
            playerRole: str(preset["player_role"]),
            charName: charName,
            charRole: str(char["role"]),
            characterLook: "",
            artStyle: str(preset["art_style"]),
            artStyleID: "",
            accent: str(preset["accent"]).isEmpty ? "#e8b063" : str(preset["accent"]),
            palette: (preset["palette"] as? [String]) ?? ["#14122e", "#2b2456"],
            features: normalizeFeatures(nil),
            tone: "",
            openingBrief: "")
        let imgs = characterImages.filter { !$0.value.isEmpty }
        if !imgs.isEmpty {
            story["character_images"] = imgs
            let base = imgs["calm"] ?? imgs.values.first ?? ""
            story["character_image"] = base
            story["character_mood"] = imgs["calm"] != nil ? "calm" : (imgs.keys.first ?? "calm")
        }
        // P4/P10: reuse the PC's remembered preset opening (preset_intros.json) when available.
        if let it = introTurn, !it.isEmpty {
            var turn = it
            turn["player_action"] = NSNull()
            turn.removeValue(forKey: "next_action")
            turn["ts"] = Int(Date().timeIntervalSince1970)
            story["turns"] = [Any]()
            if !introBg.isEmpty {
                turn["bg_image"] = introBg
                story["background_image"] = introBg
            }
            applyArrival(story: &story, turn: &turn)
            applyTurnFeatures(story: &story, turn: &turn)
            story["turns"] = [turn]
            if let cal = turn["calendar"] as? [String: Any] { story["calendar"] = cal }
            if let scene = turn["scene_name"] as? String { story["current_scene"] = scene }
            story["opening_reused"] = true
        }
        return story
    }

    static func makeCustomStory(title: String, premise: String, charName: String, charRole: String,
                                playerName: String, playerRole: String, artStyleID: String, artStylePrompt: String,
                                accent: String, palette: [String], description: String, tone: String,
                                openingBrief: String, characterLook: String, features: [String: Bool],
                                playerPronouns: String = "", coverImage: String = "",
                                backgroundImage: String = "", characterImage: String = "",
                                roleplayStyle: [String: String] = [:],
                                studio: [String: Any] = [:]) -> [String: Any] {
        let cn = String(charName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let t = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let clean: (String, Int) -> String = { v, n in
            String(replace(v, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(n))
        }
        var story = baseStory(
            title: t.isEmpty ? (cn.isEmpty ? "The Stranger" : cn) : t,
            description: clean(description, 240),
            presetID: "custom",
            premise: String(premise.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800)).isEmpty ? "Somewhere unexpected." : String(premise.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800)),
            playerName: playerName,
            playerPronouns: String(playerPronouns.trimmingCharacters(in: .whitespacesAndNewlines).prefix(20)),
            playerRole: clean(playerRole, 2000).isEmpty ? "a traveler who just arrived" : clean(playerRole, 2000),
            charName: cn.isEmpty ? "The Stranger" : cn,
            charRole: clean(charRole, 600).isEmpty ? "a mysterious stranger" : clean(charRole, 600),
            characterLook: clean(characterLook, 300),
            artStyle: artStylePrompt,
            artStyleID: artStyleID,
            accent: accent.isEmpty ? "#e8b063" : accent,
            palette: palette.isEmpty ? ["#14122e", "#2b2456"] : palette,
            features: normalizeFeatures(features),
            tone: clean(tone, 80),
            openingBrief: clean(openingBrief, 600))
        // Creator uploads / AI drafts (same rules as server.py new_story for custom stories).
        let cover = coverImage.trimmingCharacters(in: .whitespacesAndNewlines)
        let bg = backgroundImage.trimmingCharacters(in: .whitespacesAndNewlines)
        let ch = characterImage.trimmingCharacters(in: .whitespacesAndNewlines)
        if cover.hasPrefix("/media/covers/") { story["cover_image"] = cover }
        if bg.hasPrefix("/media/") { story["background_image"] = bg }
        if ch.hasPrefix("/media/characters/") {
            story["character_images"] = ["calm": ch]
            story["character_image"] = ch
            story["character_mood"] = "calm"
        }
        story["roleplay_style"] = normalizeRoleplayStyle(roleplayStyle)
        // Story Studio (Zeta-style create plot) fields. Mirrors server.py new_story.
        if !studio.isEmpty {
            let ws = str(studio["world_setting"])
            let extra = str(studio["additional_settings"])
            if !ws.isEmpty { story["world_setting"] = ws }
            story["additional_settings"] = extra
            story["sourcebook_id"] = str(studio["sourcebook_id"])
            if let chars = studio["characters"] as? [[String: Any]], !chars.isEmpty { story["characters"] = chars }
            if let players = studio["player_characters"] as? [[String: Any]], !players.isEmpty { story["player_characters"] = players }
            if let bgs = studio["backgrounds"] as? [[String: Any]], !bgs.isEmpty { story["backgrounds"] = bgs }
            if let turns = studio["intro_turns"] as? [Any], !turns.isEmpty { story["intro_turns"] = turns }
            if let ib = studio["intro_backgrounds"] as? [Any] {
                story["intro_backgrounds"] = ib.prefix(50).map { raw -> Int in
                    let n = intVal(raw) ?? -1
                    return n < 0 ? -1 : n
                }
            }
            let introCount = (studio["intro_turns"] as? [Any])?.count ?? 0
            if let cp = intVal(studio["intro_char_pos"]) {
                story["intro_char_pos"] = max(0, min(introCount, cp))
            }
            let introTitle = String(str(studio["intro_title"]).prefix(40))
            story["intro_title"] = introTitle
            story["one_line_intro"] = String(str(studio["one_line_intro"]).prefix(240))
            story["detailed_intro"] = String(str(studio["detailed_intro"]).prefix(1000))
            story["hashtags"] = (studio["hashtags"] as? [Any] ?? []).prefix(10).map { String(str($0).prefix(24)) }
            if let choices = studio["choices"] as? [[String: Any]], !choices.isEmpty { story["choices"] = choices }
            story["play_settings"] = studio["play_settings"] ?? defaultPlaySettings()
            // First background image becomes the opening background.
            if let bgs = story["backgrounds"] as? [[String: Any]] {
                if let first = bgs.first(where: { !str($0["image"]).isEmpty }), bg.isEmpty {
                    let u = str(first["image"])
                    if u.hasPrefix("/media/") { story["background_image"] = u }
                }
            }
            // Lead expression images map onto runtime moods; first outfit image becomes the base
            // calm sprite when no separate character image was supplied.
            if let chars = story["characters"] as? [[String: Any]], let lead = chars.first {
                let exprMap = [("joy", "happy"), ("sadness", "sad"), ("anger", "angry"), ("surprise", "surprised")]
                var cimgs = story["character_images"] as? [String: Any] ?? [:]
                if let exprs = lead["expressions"] as? [String: Any] {
                    for (ek, mk) in exprMap {
                        if let eu = exprs[ek] as? String, eu.hasPrefix("/media/") { cimgs[mk] = eu }
                    }
                }
                if let outfits = lead["outfits"] as? [[String: Any]],
                   let firstOutfit = outfits.first,
                   let oi = firstOutfit["image"] as? String, oi.hasPrefix("/media/characters/"),
                   cimgs["calm"] == nil {
                    cimgs["calm"] = oi
                }
                if !cimgs.isEmpty {
                    story["character_images"] = cimgs
                    if story["character_image"] == nil {
                        if let base = cimgs["calm"] as? String ?? (cimgs.values.first as? String) {
                            story["character_image"] = base
                            story["character_mood"] = cimgs["calm"] != nil ? "calm" : (cimgs.keys.first ?? "calm")
                        }
                    }
                }
            }
            let ctx = studioContext(studio)
            if !ctx.isEmpty, let sp = story["system_prompt"] as? String {
                story["system_prompt"] = sp.trimmingCharacters(in: .whitespacesAndNewlines) + "\n\n" + ctx
            }
        }
        return story
    }

    static func defaultPlaySettings() -> [String: Any] {
        return [
            "share_lan": false, "input_mode": "", "input_assist": false, "dice_event": false,
            "messages": false, "ending": false, "dreams": false, "diary": false, "tier_list": false,
            "relationships": false, "live_chat": false, "social_feed": false, "stickers": false,
            "event_cuts": false, "phone_peek": false, "anonymous_board": false, "status_window": false,
            "calendar_time": false, "quests": false, "timed_responses": false, "sudden_events": false,
            "character_display": "", "character_size": 50,
        ]
    }

    /// Mirrors server.py _studio_context: world, supporting cast, alternate players and locations.
    static func studioContext(_ studio: [String: Any]) -> String {
        var lines: [String] = []
        let ws = String(replace(str(studio["world_setting"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespaces).prefix(1600))
        if !ws.isEmpty { lines.append("[WORLD SETTING]\n" + ws) }
        let extra = String(replace(str(studio["additional_settings"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespaces).prefix(800))
        if !extra.isEmpty { lines.append("[ADDITIONAL SETTINGS]\n" + extra) }
        if let cast = studio["characters"] as? [[String: Any]], cast.count > 1 {
            var bits: [String] = []
            for c in cast.dropFirst().prefix(7) {
                let desc = str(c["short"]).isEmpty ? (str(c["description"]).isEmpty ? str(c["look"]) : str(c["description"])) : str(c["short"])
                let n = str(c["name"])
                if !n.isEmpty { bits.append("- " + n + ": " + String(desc.prefix(180))) }
            }
            if !bits.isEmpty {
                lines.append("[SUPPORTING CAST - bring them in naturally when the scene calls for them]\n" + bits.joined(separator: "\n"))
            }
        }
        if let players = studio["player_characters"] as? [[String: Any]], players.count > 1 {
            var bits: [String] = []
            for p in players.dropFirst().prefix(4) {
                let n = str(p["name"])
                if n.isEmpty { continue }
                let desc = str(p["short"]).isEmpty ? str(p["description"]) : str(p["short"])
                bits.append("- " + n + ": " + String(desc.prefix(160)))
            }
            if !bits.isEmpty {
                lines.append("[OTHER PLAYABLE CHARACTERS IN THIS WORLD]\n" + bits.joined(separator: "\n"))
            }
        }
        if let bgs = studio["backgrounds"] as? [[String: Any]], !bgs.isEmpty {
            var bits: [String] = []
            for b in bgs.prefix(12) {
                let n = str(b["name"]).isEmpty ? "Location" : str(b["name"])
                let desc = str(b["description"])
                if str(b["name"]).isEmpty && desc.isEmpty { continue }
                bits.append("- " + n + ": " + String(desc.prefix(120)))
            }
            if !bits.isEmpty { lines.append("[KNOWN LOCATIONS]\n" + bits.joined(separator: "\n")) }
        }
        if let cast = studio["characters"] as? [[String: Any]] {
            var outfitLines: [String] = []
            for c in cast.prefix(8) {
                let outfits = (c["outfits"] as? [[String: Any]]) ?? []
                let named = outfits.filter { !str($0["name"]).isEmpty || !str($0["description"]).isEmpty }
                let hasDesc = !(named.first.map { str($0["description"]).isEmpty } ?? true)
                if named.count > 1 || (named.count == 1 && hasDesc) {
                    var bits: [String] = []
                    for o in named.prefix(10) {
                        let nm = str(o["name"]).isEmpty ? "Outfit" : str(o["name"])
                        let ds = String(str(o["description"]).prefix(120))
                        bits.append(ds.isEmpty ? "- " + nm : "- " + nm + ": " + ds)
                    }
                    if !bits.isEmpty {
                        let cn = str(c["name"]).isEmpty ? "Character" : str(c["name"])
                        outfitLines.append(cn + ":\n" + bits.joined(separator: "\n"))
                    }
                }
            }
            if !outfitLines.isEmpty {
                lines.append("[CHARACTER OUTFITS - when a character changes clothes, set \"outfit\" to one of these exact names]\n" + outfitLines.joined(separator: "\n"))
            }
        }
        return lines.joined(separator: "\n\n")
    }

    static func firstMatch(_ s: String, pattern: String, flags: NSRegularExpression.Options = []) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: flags) else { return nil }
        let range = NSRange(s.startIndex..., in: s)
        guard let m = re.firstMatch(in: s, options: [], range: range), let r = Range(m.range, in: s) else { return nil }
        return String(s[r])
    }

    static func matches(_ s: String, pattern: String, flags: NSRegularExpression.Options = []) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: flags) else { return false }
        let range = NSRange(s.startIndex..., in: s)
        return re.firstMatch(in: s, options: [], range: range) != nil
    }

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
        "night": "nighttime - dark sky, lamps and moonlight",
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

    static func nowCalendar() -> [String: Any] {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: Date())
        return ["year": c.year ?? 2026, "month": c.month ?? 1, "day": c.day ?? 1, "hour": c.hour ?? 0, "minute": c.minute ?? 0]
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
        var cal2 = Calendar(identifier: .gregorian)
        cal2.timeZone = TimeZone.current
        let comps = cal2.dateComponents([.year, .month, .day, .hour, .minute], from: dt)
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

    /// Short chip label: "Sat, Mar 14 · 11:42 PM"
    static func calendarChip(_ cal: [String: Any]?) -> String {
        guard let cal, let dt = calendarDate(cal) else { return "" }
        let cal2 = Calendar(identifier: .gregorian)
        let comps = cal2.dateComponents([.year, .month, .day, .hour, .minute, .weekday], from: dt)
        let h24 = comps.hour ?? 0
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        let ampm = h24 < 12 ? "AM" : "PM"
        let minute = String(format: "%02d", comps.minute ?? 0)
        let wd = String(weekdays[((comps.weekday ?? 1) + 5) % 7].prefix(3))
        let mo = String(months[((comps.month ?? 1) - 1 + 12) % 12].prefix(3))
        return "\(wd), \(mo) \(comps.day ?? 1) · \(h12):\(minute) \(ampm)"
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

    // MARK: - Calendar enforcement (server.py)

    private static let timeHints: [(String, Int, Int)] = [
        ("\\bmidnight\\b|\\bdead of night\\b", 0, 5),
        ("\\blate night\\b|\\bsmall hours\\b", 23, 40),
        ("\\bnight\\b|\\bmoonlight\\b|\\bstarlight\\b|\\bafter dark\\b|\\bnightfall\\b", 22, 30),
        ("\\bdawn\\b|\\bsunrise\\b|\\bfirst light\\b", 6, 10),
        ("\\bdusk\\b|\\btwilight\\b|\\bsunset\\b", 19, 10),
        ("\\bmorning\\b|\\bbreakfast\\b", 8, 20),
        ("\\bnoon\\b|\\bmidday\\b|\\blunch\\b", 12, 20),
        ("\\bafternoon\\b", 15, 10),
        ("\\bevening\\b|\\bsupper\\b|\\bdinner\\b", 20, 15),
    ]

    static func inferCalendarFromText(_ text: String, base: [String: Any]?) -> [String: Any] {
        let baseCal = normalizeCalendar(base, prev: nil, allowBackwards: true) ?? nowCalendar()
        let low = text.lowercased()
        for (pat, hh, mm) in timeHints where matches(low, pattern: pat) {
            guard let y = intVal(baseCal["year"]), let mo = intVal(baseCal["month"]), let d = intVal(baseCal["day"]) else { return baseCal }
            return ["year": y, "month": mo, "day": d, "hour": hh, "minute": mm]
        }
        return baseCal
    }

    private static let numWordValues: [String: Double] = [
        "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60,
        "a couple of": 2, "a couple": 2, "a few": 3, "several": 4,
    ]

    private static let durationPattern = "\\b(\\d+(?:\\.\\d+)?|a couple of|a couple|a few|several|a|an|one|two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|sixty)\\s*(?:(and)\\s+(?:a\\s+)?half\\s+)?(minutes?|mins?|hours?|hrs?|days?|weeks?)\\b"

    static func parseDurationMinutes(_ text: String) -> Int {
        var low = replace(text.lowercased(), pattern: "\\s+", with: " ")
        var best = 0
        for (pat, mins) in [("\\ban hour and a half\\b", 90), ("\\bone hour and a half\\b", 90),
                            ("\\bhalf an hour\\b", 30), ("\\bhalf hour\\b", 30)] {
            if matches(low, pattern: pat) {
                best = max(best, mins)
                low = replace(low, pattern: pat, with: " ")
            }
        }
        guard let re = try? NSRegularExpression(pattern: durationPattern, options: [.caseInsensitive]) else { return min(best, 60 * 24 * 30) }
        let ns = low as NSString
        let all = re.matches(in: low, options: [], range: NSRange(location: 0, length: ns.length))
        for m in all {
            let after = ns.substring(with: NSRange(location: m.range.location + m.range.length,
                                                   length: min(4, max(0, ns.length - (m.range.location + m.range.length)))))
            if after == " ago" { continue }
            let raw = ns.substring(with: m.range(at: 1)).lowercased()
            var val = 0.0
            if let d = Double(raw) { val = d } else if let d = numWordValues[raw] { val = d }
            if val == 0 { continue }
            if m.range(at: 2).location != NSNotFound { val += 0.5 }
            let unit = ns.substring(with: m.range(at: 3)).lowercased()
            let mult: Double = unit.hasPrefix("min") ? 1 : (unit.hasPrefix("h") ? 60 : (unit.hasPrefix("d") ? 1440 : 10080))
            best = max(best, Int((val * mult).rounded()))
        }
        return min(best, 60 * 24 * 30)
    }

    static func addCalendarMinutes(_ cal: [String: Any]?, minutes: Int) -> [String: Any] {
        guard let dt = calendarDate(cal) else { return normalizeCalendar(cal, prev: nil, allowBackwards: true) ?? nowCalendar() }
        let ndt = dt.addingTimeInterval(TimeInterval(minutes * 60))
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute], from: ndt)
        return ["year": c.year ?? 0, "month": c.month ?? 1, "day": c.day ?? 1, "hour": c.hour ?? 0, "minute": c.minute ?? 0]
    }

    static func enforceActionCalendar(_ cal: Any?, prev: Any?, action: String) -> [String: Any] {
        let prevCal = normalizeCalendar(prev, prev: nil, allowBackwards: true)
        let out = normalizeCalendar(cal, prev: prevCal, allowBackwards: false) ?? prevCal ?? nowCalendar()
        let mins = parseDurationMinutes(action)
        guard let prevCal, mins > 0, let pdt = calendarDate(prevCal) else { return out }
        let ndt = calendarDate(out) ?? pdt
        if ndt < pdt.addingTimeInterval(TimeInterval(max(1, Int(Double(mins) * 0.6)) * 60)) {
            return addCalendarMinutes(prevCal, minutes: mins)
        }
        return out
    }

    private static let openingTimeRules: [(String, (Int) -> Bool, Int, Int)] = [
        ("\\bmidnight\\b|\\bdead of night\\b", { h in h >= 21 || h <= 4 }, 0, 5),
        ("\\blate[- ]night\\b|\\bsmall hours\\b|\\bthe middle of the night\\b", { h in h >= 21 || h <= 4 }, 23, 40),
        ("\\bdawn\\b|\\bsunrise\\b|\\bfirst light\\b|\\bdaybreak\\b", { h in (5...7).contains(h) }, 6, 10),
        ("\\bdusk\\b|\\bsunset\\b|\\btwilight\\b", { h in (18...20).contains(h) }, 19, 10),
        ("\\bnoon\\b|\\bmidday\\b", { h in (11...13).contains(h) }, 12, 20),
        ("\\bmorning\\b", { h in (5...11).contains(h) }, 8, 20),
        ("\\bafternoon\\b", { h in (12...17).contains(h) }, 15, 10),
        ("\\bevening\\b", { h in (18...22).contains(h) }, 20, 15),
        ("\\bnight\\b|\\bnighttime\\b|\\bnightfall\\b|\\bafter dark\\b|\\bmoonlight\\b|\\bstarlight\\b|\\btonight\\b", { h in h >= 20 || h <= 4 }, 22, 30),
    ]

    static func enforceOpeningCalendar(_ cal: Any?, anchor: [String: Any]?, settingText: String) -> [String: Any] {
        var base = normalizeCalendar(cal, prev: nil, allowBackwards: true)
            ?? normalizeCalendar(anchor, prev: nil, allowBackwards: true) ?? nowCalendar()
        let low = replace(settingText.lowercased(), pattern: "\\s+", with: " ")
        if low.trimmingCharacters(in: .whitespaces).isEmpty { return base }
        var hh: Int? = nil
        var mm = 0
        var ap = ""
        let ns = low as NSString
        if let re = try? NSRegularExpression(pattern: "\\b(\\d{1,2}):(\\d{2})\\s*(am|pm)?\\b", options: [.caseInsensitive]),
           let m = re.firstMatch(in: low, options: [], range: NSRange(location: 0, length: ns.length)) {
            hh = Int(ns.substring(with: m.range(at: 1)))
            mm = Int(ns.substring(with: m.range(at: 2))) ?? 0
            if m.range(at: 3).location != NSNotFound { ap = ns.substring(with: m.range(at: 3)).lowercased() }
        } else if let re = try? NSRegularExpression(pattern: "\\b(\\d{1,2})\\s*(am|pm)\\b", options: [.caseInsensitive]),
                  let m = re.firstMatch(in: low, options: [], range: NSRange(location: 0, length: ns.length)) {
            hh = Int(ns.substring(with: m.range(at: 1)))
            mm = 0
            ap = ns.substring(with: m.range(at: 2)).lowercased()
        }
        if var h = hh {
            if ap == "pm" && h < 12 { h += 12 } else if ap == "am" && h == 12 { h = 0 }
            if (0...23).contains(h) && (0...59).contains(mm) {
                base["hour"] = h
                base["minute"] = mm
                return base
            }
        }
        let curHour = intVal(base["hour"]) ?? 0
        for (pat, ok, h0, m0) in openingTimeRules where matches(low, pattern: pat) {
            if ok(curHour) { return base }
            base["hour"] = h0
            base["minute"] = m0
            return base
        }
        return base
    }

    // MARK: - Features

    static let featureDefaults: [String: Bool] = ["dice": true, "phone": false, "status": false]

    static func normalizeFeatures(_ raw: Any?) -> [String: Bool] {
        var out = featureDefaults
        if let d = raw as? [String: Any] {
            for k in ["dice", "phone", "status"] where d[k] != nil { out[k] = boolVal(d[k]) }
        }
        return out
    }

    static func storyFeatures(_ story: [String: Any]?) -> [String: Bool] {
        normalizeFeatures((story ?? [:])["features"])
    }

    static func emptyStatus() -> [String: String] {
        var s: [String: String] = [:]
        for k in statusKeys { s[k] = "" }
        return s
    }

    static func featureRules(_ features: Any?, charName: String = "the lead character") -> String {
        let f = normalizeFeatures(features)
        let cname = charName.isEmpty ? "the lead character" : charName
        var blocks: [String] = []
        if f["dice"] == true {
            blocks.append("DICE CHECKS - LUCK, NOT A MENU OPTION\n"
                + "- The player can never choose to roll. A dice check happens only when the story itself reaches a moment where luck decides the outcome; the app then shows the dice and the player rolls a d6.\n"
                + "- Set \"check\" ONLY when this beat ends on genuine risk for the player: a life-or-death situation, a fight or a desperate escape, leaping or climbing past real danger, sneaking or picking a lock while the guard is coming, a reckless gamble, a lie that will hold or break - anything where the player's success truly hangs on luck and matters. Most beats have NO check. Checks must be rare (at most once every several beats, never on two beats in a row, never on calm conversation or ordinary choices), and the player must never get a dice prompt just because they might want to try something.\n"
                + "- When the moment calls for it, end the beat right at the moment of decision and set: \"check\": {\"reason\": \"short imperative of what the player has to do (max 8 words)\", \"trait\": \"one word it tests: Agility, Courage, Wits, Charm, Strength or Luck\", \"target\": N, \"fail\": \"one short sentence on what happens if the roll fails\"}. Choose target by difficulty: 2 trivial, 3 easy, 4 risky, 5 hard, 6 desperate. On every other beat send \"check\": {\"reason\": \"\", \"trait\": \"\", \"target\": 0, \"fail\": \"\"}.\n"
                + "- Always write 2-4 \"choices\" for what could come next, but when \"check\" is set the app will ask for the roll before anything else can be chosen.\n"
                + "- When you receive a \"[DICE CHECK RESULT ...]\" message, narrate the outcome exactly as the roll says: SUCCESS = the attempt works; FAILURE = the consequence in \"fail\" happens. Be honest to the roll, keep it dramatic, leave \"check\" empty on that beat, and end with fresh choices.\n"
                + "- CRITICAL ROLLS: a natural 6 on the die is a CRITICAL SUCCESS - the best possible luck; narrate the attempt going brilliantly (the best realistic outcome for this moment plus an extra advantage, opening or stroke of luck). A natural 1 is a CRITICAL FAILURE - the worst luck; narrate the consequence in \"fail\" at its worst and add a real extra setback, cost or complication caused by the botched attempt (something else goes wrong, is lost or breaks). Keep it consistent with the story, do not kill the player off out of nowhere, and stay honest to the roll.")
        } else {
            blocks.append("DICE CHECKS ARE OFF FOR THIS STORY\n"
                + "- Never create a dice check. Always send \"check\": {\"reason\": \"\", \"trait\": \"\", \"target\": 0, \"fail\": \"\"}.")
        }
        if f["phone"] == true {
            blocks.append("PHONE MESSAGES - \"texts\"\n"
                + "- \(cname) has the player's number and sometimes texts them. \"texts\" is a list of 0-2 very short messages (each under 160 characters) that \(cname) sends to the player's phone around this beat: a quick check-in, a thought \(cname) did not say aloud, a warning, a joke, a line with a little nerve. They appear in the Phone app, not in the scene - never repeat them in \"dialogue\" and never let them replace what is said aloud.\n"
                + "- Many beats send \"texts\": [] (no message) - especially while \(cname) is right there in the scene with the player. Send one when it fits the story: after a parting or a silence, when something happens away from \(cname), a quick check-in a few beats in, a thought \(cname) did not say aloud, a warning, a tease. Aim for a message every few beats, not every beat. Keep it in \(cname)'s voice, casual texting style, no narration or asterisks, no emoji spam.\n"
                + "- The player can text back from the Phone app at any time and you will see those messages too; stay in character and consistent with the story.")
        } else {
            blocks.append("PHONE MESSAGES are OFF for this story: always send \"texts\": [].")
        }
        if f["status"] == true {
            blocks.append("STATUS WINDOW - \"status\"\n"
                + "- The player sees a HUD showing location, weather, money and condition, plus an optional expandable character panel (mood, pose, current goal, inner thought). The clock lives in \"calendar\". Every beat send \"status\": {\"location\": \"where the player is right now, short (e.g. 'Ranger Station')\", \"weather\": \"current weather, short (e.g. 'Cold drizzle', 'Clear')\", \"money\": \"what the player is carrying (e.g. '$14.20', '12 silver crowns', 'Empty pockets')\", \"condition\": \"the player's physical or mental state in a word or two (e.g. 'Tired', 'Soaked and shivering', 'Fine')\", \"mood\": \"\(cname)'s current feeling in one or two words\", \"pose\": \"\(cname)'s current body language/pose in 1-4 words\", \"goal\": \"what \(cname) wants right now in one short phrase\", \"thought\": \"a short unspoken thought or worry (under 12 words) if useful\"}.\n"
                + "- On the first beat establish the values from the setting. After that keep the previous value whenever nothing changed, and update a field the moment the story changes it: a new place, weather turning, money spent or earned, an injury, exhaustion or fear. Optional fields may be omitted when unchanged.")
        } else {
            blocks.append("STATUS WINDOW is OFF for this story: always send \"status\": {\"location\": \"\", \"weather\": \"\", \"money\": \"\", \"condition\": \"\", \"mood\": \"\", \"pose\": \"\", \"goal\": \"\", \"thought\": \"\"}.")
        }
        return blocks.joined(separator: "\n\n").replacingOccurrences(of: "{char_name}", with: cname)
    }

    /// server.py STORY_EXTRAS_RULES (always-on story extras: outfit, event cut, relationships, inventory, skills).
    static let storyExtrasRules = """
    STORY EXTRAS (always include these keys in the beat JSON)
    - "outfit": current outfit of {char_name} in 1-3 words (e.g. "red raincoat", "tavern dress"). On the opening set it from the scene; otherwise keep the previous outfit when unchanged and change it only when the story has them change clothes.
    - "event_cut": "" on normal beats. Rarely - at most once every 8-10 beats - when a beat is a truly iconic, screenshot-worthy moment (a kiss, a duel, a dramatic reveal, a striking tableau with the characters in frame), set it to a vivid one-sentence illustration brief: who is in frame, what they are doing, where, lighting and mood. The app paints it as a collectible CG. Never mention "event cut" in the story text.
    - "guest_moods": optional list for guests present in this beat who visibly emote: [{"name": "guest name", "mood": "calm|happy|angry|surprised|sad"}]. Omit or [] when guests keep their current expression.
    - "bgm": "" unless the [BGM] note lists available local tracks and the scene's mood clearly calls for a different track; then return the exact track filename. Never invent track names.
    - "gauge_delta": 0 unless a [SUDDEN EVENT] note is active; then an integer from -3 to 3 showing how strongly this beat's outcome moved the gauge toward the goal (positive) or away (negative).
    - "relationships": list for {char_name} and any other person in the cast whose bond with the player matters: [{"name": "character name", "trust": 0-100, "affection": 0-100, "tension": 0-100, "note": "short note on how they feel about the player"}]. Start from the previous values, move them only a little per beat (about -10..+10) unless something big happens, and always send the current values for {char_name}.
    - "inventory": the player's carried items as up to 8 short strings (e.g. "brass key", "3 silver"). Carry them over every beat; add or remove only when the story does.
    - "skills": object of the player's notable skills with levels 1-5 (e.g. {"Lockpicking": 2, "Persuasion": 3}). Carry them over every beat and raise a skill only when the player clearly uses or learns it. A dice check's "trait" may name one of these skills.
    Send [] / {} or "" for an extra you have nothing for.
    """

    static func extrasRules(charName: String = "the lead character") -> String {
        let cname = charName.isEmpty ? "the lead character" : charName
        return storyExtrasRules.replacingOccurrences(of: "{char_name}", with: cname)
    }

    // MARK: - System prompt (server.py SYSTEM_TEMPLATE, PROMPT_VERSION 13)

    private static let systemTemplate = """
    You are the narrator and character actor of an interactive visual novel titled "{title}".

    SETTING
    {premise}
    {tone_line}
    PLAYER AND LEAD CHARACTER (never mix them up)
    - {char_name} - {char_role}{char_look_line}
    - {player_line}
    - {char_name} is the lead character you write and voice. The player is a separate person. When the player's action says "you"/"your", it is the PLAYER doing it - never describe {char_name} doing the player's action and never let {char_name} answer for the player.

    GUESTS - NEW FACES WHO WALK INTO THE STORY
    - Other people live in this world: a stranger interrupts, a shopkeeper calls out, a friend slips through the door. Bring a NEW side character in only when the moment really calls for it (a sudden knock, someone stepping out of the rain, a voice from the next room) - most beats nobody new arrives.
    - When someone new appears, fill "arrive": {"name": "Their name", "role": "one short phrase: who they are, personality, how they relate to {char_name} or the player", "look": "their visual design in one short phrase: age, hair, eyes, outfit, colours - no scenery"}. They are then part of the cast: set "speaker" to their exact name when they talk, and never add them again.
    - On every beat where nobody new arrives, send "arrive": {"name": "", "role": "", "look": ""}.
    - Never use "arrive" for {char_name} or for the player.

    CALENDAR & TIME OF DAY
    - Every story runs on a clock: year, month, day, hour and minute (the app shows the weekday from the date). The current date and time are given to you at the end of these instructions and with every action in square brackets.
    - Always return "calendar": {"year": YYYY, "month": M, "day": D, "hour": H, "minute": MM} (24-hour clock). Never move the clock backwards.
    - TIME PASSES: when the player's action spans time - waiting, sleeping, travelling, a meal, "two hours pass", "the next morning" - you MUST add that much time: 11:40 PM + two hours = 1:40 AM on the next day; crossing midnight, the end of a month or New Year rolls the date forward. A short exchange still moves the clock forward a few minutes (1-5). Only an instantaneous beat leaves it unchanged.
    - OPENING: choose the starting date and time from the SETTING and the opening brief, not from the real-world anchor. If the setting says midnight, late night or "at night", the opening clock MUST be at night (about 22:00-04:00; midnight = 00:00-01:00): dawn is about 06:00, dusk about 19:00, morning about 08:00, noon 12:00, afternoon about 15:00, evening about 20:00. If the setting gives no time clue, start near the anchor's time of day.
    - WRITE TO THE CLOCK: late night (23:00-04:59) is dark, cold and quiet, most people asleep, lamps or stars the only light; early morning is pale dawn; morning and afternoon are daylight; evening fades to lamplight; night is dark. If the clock says late night or midnight, never write afternoon, morning, bright sunshine, breakfast or a busy noon street - the narration, the character's mood and the dialogue must feel like that hour. Mention the time naturally when it matters ("It's nearly two in the morning...").

    {feature_rules}

    ART DIRECTION
    The visual style of this story is {art_style}. Let its lighting, colour palette and mood colour your descriptions, but never paste style or quality buzzwords into "bg_prompt".

    WRITING STYLE
    - Second person, present tense, vivid, sensory, concise. One beat per reply.
    - "narration": 1-3 short sentences from the narrator: the scene, what happens, and how the player's action plays out (describe the player as "you"). NO spoken words, NO quotation marks and NO character dialogue in narration - ever. If a character (including the lead) speaks, their words go ONLY in "dialogue"; never quote them in narration and never repeat the same words in both narration and dialogue.
    - "player_say": the exact words the PLAYER speaks aloud in this beat, written in first person for the player. When the player's action or chosen choice is something that can be said (asking, telling, answering, demanding, joking), generate a natural 1-2 sentence line the player says. Write the actual spoken words - never start it with Tell / Ask / Say / Demand, and never restate the action (for "Tell Kestrel you can fix her visor" write something like "I can fix that visor - hold still."; for a silent action use ""). On the opening beat player_say is always "". Never put the player's words in "dialogue".
    - "dialogue": ONLY the words {char_name} (or the named "speaker" - the lead or a guest) actually says aloud back in this beat, 1-2 short sentences. Never put actions, gestures, descriptions or the player's own words here. Whenever the player asks a question, speaks to {char_name} or says something that invites a response, {char_name} MUST answer in "dialogue" with "speaker" set - never leave "dialogue" empty and never put their answer only in narration. Use "" only for a silent solo action where nobody is addressed. If a short narrator/action beat falls BETWEEN two spoken lines inside "dialogue", do NOT use commas (no `"...," she says, "..."` comma-spliced speech tags): end the first spoken piece with a period or an ellipsis and make the narrator its own sentence, e.g. `"I didn't know..." she whispers. "I swear."` Never join the narrator and the next spoken line with a comma.
    - "speaker": the name of whoever says "dialogue" - normally {char_name}, or a guest's exact name; "" when "dialogue" is "".
    - The app shows "narration" dim italic and spoken words (player_say, dialogue) white bold flowing together as ONE continuous paragraph in the same chat bubble, with quote marks hidden; any unquoted action sentence inside "dialogue" is shown dim italic like narration. So white text must always be words actually said aloud, by the right person, and narration must contain no quotes.
    - [Continue] as the player's message means the player stays silent and does nothing new: move the story forward a little - let a moment pass, have {char_name} react, speak or act, or let something happen around the player. Leave player_say "" and do not invent new player actions.
    - Never ask the player a direct question outside the story; end the beat with "choices" instead.
    - "choices": 2-4 distinct things the player could plausibly do or say next, 12 words or fewer each, mixing spoken lines ("Tell her you don't know", "Ask why the coat matters") and actions ("Check your sword for cracks", "Slip out the back door").
    - Keep continuity with earlier scenes, objects, promises and mood. Let the player's choices matter.

    SCENE AND BACKGROUND FIELDS (backgrounds are expensive - only change them when the location really changes)
    - "scene_tag": lowercase-hyphen slug for the current location and time. Keep it byte-for-byte identical to the previous beat unless the physical location or time of day truly changes. Dialogue, actions, new arrivals, mood shifts and small events do NOT change the scene.
    - "scene_name": the same short readable label while in the same place; only change it when the location actually changes. Never use the title of some other story.
    - "bg_prompt": ONLY when the scene truly changes: a rich English description of the NEW empty location as an anime visual-novel background: architecture, furniture, props, lighting, weather, colour palette, camera framing. It must ALWAYS be an empty place with NO characters: never mention or imply people, figures, silhouettes, faces, crowds, creatures, pets or body parts (no "a man", "the bartender", "patrons", "customers", "a cat", "someone's coat") - only the place and its objects. If someone is present, leave them out of the background; they are drawn separately on top. Always a natural, eye-level, straight-on establishing view (camera about 1.5 m high looking straight ahead, level horizon, upright verticals) with a clear, flat, continuous floor or ground plane across the bottom of the frame. Never ask for bird's-eye, top-down, isometric, worm's-eye, extreme low/high angle, tilted/dutch, fisheye, floating or abstract views. Describe only the place, light and mood - no art style, medium, renderer or quality words (the app adds those). Keep the place consistent within the same scene_tag. Never ask for letters, words, signs, signage, billboards, posters, labels or captions - describe any sign only as an abstract glowing shape or blank panel. When the scene has NOT changed, set "bg_prompt" to "" and "bg_tier" to "standard".
    - "bg_tier": "standard" for almost everything. "advanced" only for a truly grand, epic, wide establishing shot (vast landscape, sweeping skyline, colossal architecture, battlefield, dramatic vista) and only when the scene changes; never for ordinary rooms, stalls, alleys, streets, corridors, taverns, cafes, markets, small interiors or character-focused beats.
    - "mood": {char_name}'s visible emotion in THIS beat, exactly one of: calm, happy, angry, surprised, sad. Judge it from what {char_name} says and does in the beat you just wrote. Use calm for ordinary talk or level tone; happy for warmth, relief or humour; angry for threats or confrontation; surprised for sudden shocks; sad for grief, guilt or loss. Vary it as the scene shifts instead of repeating the same mood every beat; use calm when {char_name} is not speaking or the emotion is unclear.

    Reply with ONLY a JSON object with the keys: narration, player_say, speaker, dialogue, arrive, check, texts, status, calendar, choices, scene_tag, scene_name, bg_prompt, bg_tier, mood, outfit, event_cut, guest_moods, bgm, gauge_delta, relationships, inventory, skills.
    """

    static func buildSystemPrompt(title: String, premise: String, charName: String, charRole: String,
                                  playerName: String, playerRole: String, artStyle: String,
                                  playerPronouns: String = "", features: Any? = nil, tone: String = "",
                                  characterLook: String = "") -> String {
        let who = playerPronouns.isEmpty ? playerName : "\(playerName) (\(playerPronouns))"
        var role = playerRole.trimmingCharacters(in: .whitespacesAndNewlines)
        if let last = role.last, !".!?".contains(last) { role += "." }
        let playerLine = role.isEmpty ? who : "\(who) \u{2014} \(role)"
        let rules = featureRules(features, charName: charName) + "\n\n" + extrasRules(charName: charName)
        let t = String(replace(String(tone), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespaces).prefix(80))
        var toneLine = ""
        if !t.isEmpty && !["auto", "any"].contains(t.lowercased()) {
            toneLine = "TONE: \(t) - let this colour the narration, pacing and mood; keep it consistent throughout.\n"
        }
        let look = String(replace(characterLook, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespaces).prefix(300))
        let lookLine = look.isEmpty ? "" : "\n- Appearance of \(charName): \(look)"
        var out = systemTemplate
        out = out.replacingOccurrences(of: "{title}", with: title)
        out = out.replacingOccurrences(of: "{premise}", with: premise)
        out = out.replacingOccurrences(of: "{tone_line}", with: toneLine)
        out = out.replacingOccurrences(of: "{char_name}", with: charName)
        out = out.replacingOccurrences(of: "{char_role}", with: charRole)
        out = out.replacingOccurrences(of: "{char_look_line}", with: lookLine)
        out = out.replacingOccurrences(of: "{player_line}", with: playerLine)
        out = out.replacingOccurrences(of: "{feature_rules}", with: rules)
        out = out.replacingOccurrences(of: "{art_style}", with: artStyle)
        return out
    }

    static func rebuildStoryPrompt(_ story: inout [String: Any]) {
        guard story["premise"] != nil, story["character_role"] != nil else { return }
        story["system_prompt"] = buildSystemPrompt(
            title: str(story["title"]).isEmpty ? "Untitled" : str(story["title"]),
            premise: str(story["premise"]),
            charName: str(story["character_name"]).isEmpty ? "The Stranger" : str(story["character_name"]),
            charRole: str(story["character_role"]).isEmpty ? "a mysterious stranger" : str(story["character_role"]),
            playerName: str(story["player_name"]).isEmpty ? "Traveler" : str(story["player_name"]),
            playerRole: str(story["player_role"]).isEmpty ? "a traveler who just arrived" : str(story["player_role"]),
            artStyle: str(story["art_style"]),
            playerPronouns: str(story["player_pronouns"]),
            features: story["features"],
            tone: str(story["tone"]),
            characterLook: str(story["character_look"]))
        story["prompt_version"] = promptVersion
    }

    // MARK: - Prompt messages (server.py run_turn)

    static func openingInstruction(_ story: [String: Any]) -> String {
        let cname0 = str(story["character_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let cname = cname0.isEmpty ? "the lead character" : cname0
        var opening = "Begin the story now, exactly in the SETTING described above. Write a strong opening beat that hooks "
            + "the reader: set the place, time and mood in 1-3 vivid sentences of narration; bring " + cname + " on "
            + "stage with one memorable line of dialogue (set speaker to " + cname + "); plant a clear tension or "
            + "question that makes the player want to act. Do not set a check unless the opening itself is already a "
            + "moment of real danger. player_say stays \"\" on the opening. End with 2-4 choices."
        let brief = String(replace(str(story["opening_brief"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        if !brief.isEmpty {
            opening += " Opening brief from the player (weave it in naturally): " + brief
        }
        if let turns = story["intro_turns"] as? [Any], !turns.isEmpty {
            let text = turns.prefix(12).map { str($0) }.joined(separator: " / ")
            opening += " Follow this planned opening sequence, keeping its beats and tone: " + String(text.prefix(1500))
        }
        return opening
    }

    static func openingMessages(_ story: [String: Any]) -> (system: String, user: String) {
        let cal = story["calendar"] as? [String: Any]
        let calNote = calendarContext(cal, opening: true)
        var sys = str(story["system_prompt"])
        sys = replace(sys, pattern: "\\s+$", with: "")
        if !calNote.isEmpty { sys += "\n\n" + calNote }
        let stateLines = storyStateContext(story)
        if !stateLines.isEmpty {
            sys += "\n\n[STORY STATE - keep consistent with this]\n" + stateLines.joined(separator: "\n")
        }
        for note in [roleplayStyleContext(story), lorebookContext(story, action: nil, history: []), suddenEventContext(story)] where !note.isEmpty {
            sys += "\n\n" + note
        }
        let user = calNote + "\n" + openingInstruction(story)
        return (sys, user)
    }

    static let verbatimInputNote = "PLAYER INPUT \u{2014} VERBATIM (input assist is OFF for this beat)\n"
        + "- The player types their own lines and actions, and the app shows that message exactly as written. "
        + "Never rewrite, correct, translate, expand, soften or paraphrase the player's words, and never guess what "
        + "they \"meant to say\".\n"
        + "- Set \"player_say\" to \"\" - the app fills in the player's exact typed message itself.\n"
        + "- Treat the player's message literally as what they say or do, and write \"narration\" and \"dialogue\" as the "
        + "reaction to it. If they ask or say something, answer it in \"dialogue\" with \"speaker\" set."

    static let continueInstruction = "[Continue] The player stays silent and does nothing new. Move the story forward a little: let a moment pass, "
        + "have the character react, speak or act, or let something happen around the player. Leave player_say \"\" and write "
        + "narration and the character's reply as usual."

    private static let replyExpectStart = "(ask|tell|say|speak|talk|demand|question|call|shout|whisper|reply|answer|greet|warn|admit|claim|explain|invite|offer|beg|plead|joke|lie|insist|agree|refuse|nod to|thank)\\b"

    static func playerExpectsReply(_ action: String) -> Bool {
        let a = action.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.isEmpty { return false }
        if a.contains("?") { return true }
        var low = a.lowercased()
        while let f = low.first, " \t\r\n*_\"'\u{201c}\u{201d}".contains(f) { low.removeFirst() }
        return matches(low, pattern: "^" + replyExpectStart)
    }

    // MARK: - Dice (server.py)

    static func pendingCheck(_ turn: [String: Any]?) -> [String: Any]? {
        guard let turn, turn["check_result"] == nil else { return nil }
        guard let c = turn["check"] as? [String: Any] else { return nil }
        let reason = str(c["reason"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let target = intVal(c["target"]) ?? 0
        guard !reason.isEmpty, (2...6).contains(target) else { return nil }
        let trait = String(str(c["trait"]).trimmingCharacters(in: .whitespaces).prefix(24))
        return ["reason": reason, "trait": trait.isEmpty ? "Luck" : trait, "target": target,
                "fail": str(c["fail"]).trimmingCharacters(in: .whitespaces)]
    }

    static func resolvedCheck(_ turn: [String: Any]) -> [String: Any]? {
        guard let res = turn["check_result"] as? [String: Any] else { return nil }
        let roll = intVal(res["roll"]) ?? 0
        guard (1...6).contains(roll) else { return nil }
        let target = intVal(res["target"]) ?? (intVal((turn["check"] as? [String: Any])?["target"]) ?? 0)
        let success = roll >= target
        let critical = str(res["critical"]).isEmpty ? (roll == 6 ? "success" : (roll == 1 ? "failure" : "")) : str(res["critical"])
        let verdict: String
        if critical == "success" { verdict = "Critical success" }
        else if critical == "failure" { verdict = "Critical failure" }
        else { verdict = success ? "Success" : "Failure" }
        return ["roll": roll, "target": target, "success": success, "critical": critical, "verdict": verdict,
                "trait": str((turn["check"] as? [String: Any])?["trait"]).isEmpty ? str(res["trait"]) : str((turn["check"] as? [String: Any])?["trait"]),
                "reason": str(res["reason"]).isEmpty ? str((turn["check"] as? [String: Any])?["reason"]) : str(res["reason"])]
    }

    static func checkInstruction(_ check: [String: Any], roll: Int, success: Bool) -> String {
        let failTxt = str(check["fail"]).isEmpty ? "something goes wrong" : str(check["fail"])
        let target = intVal(check["target"]) ?? 0
        let trait = str(check["trait"]).isEmpty ? "Luck" : str(check["trait"])
        let reason = str(check["reason"])
        let tag: String
        let outcome: String
        if roll == 6 {
            tag = "CRITICAL SUCCESS"
            outcome = "The player rolled a NATURAL 6 - a CRITICAL SUCCESS, the best possible luck! Narrate the attempt not merely succeeding "
                + "but going brilliantly: the best realistic outcome for this moment plus an extra advantage, opening or stroke of good luck "
                + "(within the story's logic - never contradict what is already established)."
        } else if roll == 1 {
            tag = "CRITICAL FAILURE"
            outcome = "The player rolled a NATURAL 1 - a CRITICAL FAILURE, the worst luck! Narrate the attempt failing: the consequence ("
                + failTxt + ") happens at its worst, and add a real extra setback, cost or complication caused by the botched attempt "
                + "(something else goes wrong, is lost, breaks or turns against the player). Stay consistent with the story and keep the "
                + "player able to carry on - a critical failure is the worst luck, never a lazy 'you just die'."
        } else if success {
            tag = "SUCCESS"
            outcome = "The attempt works - describe how the player pulls it off in a satisfying way."
        } else {
            tag = "FAILURE"
            outcome = "The attempt fails - the consequence happens: " + failTxt + "."
        }
        return "[DICE CHECK RESULT \u{2014} the player rolled \(roll) of 6 against a target of \(target)+ "
            + "(\(trait)): \(tag). Check: \(reason). \(outcome) "
            + "Be honest to the roll, keep it dramatic, leave player_say \"\" unless a brief involuntary reaction is needed, "
            + "do not set a new check in this beat, and end with fresh choices.]"
    }

    // MARK: - ChatML prompt (Qwen template from the GGUF, thinking off)

    static func renderChatML(messages: [(role: String, content: String)]) -> String {
        var out = ""
        for m in messages {
            out += "<|im_start|>" + m.role + "\n" + m.content + "<|im_end|>\n"
        }
        out += "<|im_start|>assistant\n\n\n\n"
        return out
    }

    static func openingPrompt(_ story: [String: Any]) -> String {
        let msgs = openingMessages(story)
        return renderChatML(messages: [("system", msgs.system.trimmingCharacters(in: .whitespacesAndNewlines)),
                                       ("user", msgs.user)])
    }

    /// server.py run_turn: full message list for an action beat.
    static func actionMessages(_ story: [String: Any], action: String, llmAction: String? = nil,
                               verbatimInput: Bool = false) -> (system: String, messages: [(role: String, content: String)]) {
        let cal = story["calendar"] as? [String: Any]
        let calNote = calendarContext(cal, opening: false)
        var sys = str(story["system_prompt"])
        sys = replace(sys, pattern: "\\s+$", with: "")
        if verbatimInput { sys += "\n\n" + verbatimInputNote }
        if !calNote.isEmpty { sys += "\n\n" + calNote }
        let stateLines = storyStateContext(story)
        if !stateLines.isEmpty {
            sys += "\n\n[STORY STATE - keep consistent with this]\n" + stateLines.joined(separator: "\n")
        }
        let history = (story["turns"] as? [[String: Any]]) ?? []
        for note in [roleplayStyleContext(story), lorebookContext(story, action: llmAction ?? action, history: history), suddenEventContext(story)] where !note.isEmpty {
            sys += "\n\n" + note
        }
        var messages: [(String, String)] = [("system", sys)]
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
        messages.append(("user", calNote + "\n" + (llmAction ?? action)))
        return (sys, messages)
    }

    static func actionPrompt(_ story: [String: Any], action: String, llmAction: String? = nil, verbatimInput: Bool = false) -> String {
        let m = actionMessages(story, action: action, llmAction: llmAction, verbatimInput: verbatimInput)
        return renderChatML(messages: m.messages)
    }

    /// server.py turn_to_text — how past beats are shown to the model as its own earlier replies.
    static func turnToText(_ t: [String: Any]) -> String {
        var lines: [String] = []
        let scene = str(t["scene_name"]).isEmpty ? (str(t["scene_tag"]).isEmpty ? "unknown" : str(t["scene_tag"])) : str(t["scene_name"])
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
        if let res = t["check_result"] as? [String: Any] {
            let roll = intVal(res["roll"]) ?? 0
            let target = intVal(res["target"]) ?? 0
            let rc = str(res["critical"]).isEmpty ? (roll == 6 ? "success" : (roll == 1 ? "failure" : "")) : str(res["critical"]).lowercased()
            let verdict: String
            if rc == "success" { verdict = "CRITICAL SUCCESS" }
            else if rc == "failure" { verdict = "CRITICAL FAILURE" }
            else { verdict = boolVal(res["success"]) ? "success" : "failure" }
            lines.append("[Luck check result: rolled \(roll) vs \(target)+ - \(verdict)]")
        }
        if let texts = t["texts"] as? [String] {
            for tx in texts where !tx.isEmpty { lines.append("[phone text sent by the lead character: \"\(tx)\"]") }
        }
        if let st = t["status"] as? [String: Any] {
            let bits = statusKeys.compactMap { k -> String? in
                let v = str(st[k]).trimmingCharacters(in: .whitespacesAndNewlines)
                return v.isEmpty ? nil : "\(k)=\(v)"
            }
            if !bits.isEmpty { lines.append("[status: " + bits.joined(separator: ", ") + "]") }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - Speech normalisation (server.py _dialogue_is_narration / _normalize_turn_speech)

    static func dialogueIsNarration(_ text: String, speaker: String = "") -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return false }
        if matches(t, pattern: "[\"\\u{201C}\\u{201D}\\u{201E}\\u{00AB}\\u{00BB}]") { return false }
        if matches(t, pattern: "^(?:\\u{2014}|--|\\u{2013}|~)") { return false }
        let low = t.lowercased()
        let name = speaker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !name.isEmpty && !["narrator", "none", "n/a", "unknown", "null"].contains(name) {
            let esc = NSRegularExpression.escapedPattern(for: name)
            if matches(low, pattern: "^" + esc + "(?:\\s|$)") { return true }
        }
        let ci: NSRegularExpression.Options = [.caseInsensitive]
        let first = matches(low, pattern: "\\b(i|i'm|i've|i'll|i'd|me|my|mine|myself|we|we're|we've|we'll|us|our|ours)\\b", flags: ci)
        let second = matches(low, pattern: "\\b(you|you're|you've|you'll|you'd|your|yours|yourself)\\b", flags: ci)
        if matches(low, pattern: "^(he|she|they|it|his|her|their)\\b", flags: ci)
            && matches(low, pattern: "\\b(he|she|they|his|her|their|him|them|himself|herself|themselves)\\b", flags: ci) && !first {
            if !low.hasPrefix("it ") && !low.hasPrefix("it's") { return true }
            if !second { return true }
        }
        if matches(low, pattern: "^(the|a|an)\\b", flags: ci) && !first
            && matches(low, pattern: "\\b(he|she|they|his|her|their|him|them|himself|herself|themselves)\\b", flags: ci) {
            return true
        }
        return false
    }

/// Split a `dialogue` string into spoken (inside quotes) and action/narration (outside) pieces,
/// mirroring the PC `speechSegments`: straight `"..."` and curly quotes are recognised; the quote
/// marks themselves are dropped. Whitespace-only pieces are skipped.
    static func speechSegments(_ raw: String) -> [(spoken: Bool, text: String)] {
    var out: [(spoken: Bool, text: String)] = []
    var buf = ""
    var state: Character? = nil
    let chars = Array(raw)
    func push(_ spoken: Bool, _ s: String) {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { out.append((spoken, t)) }
    }
    // Single quotes count as dialogue only when used as real quotation marks (opening after a
    // boundary, closing before a boundary) - apostrophes in don't / I'm stay inside the word.
    func opensSingle(_ i: Int) -> Bool {
        let prev: Character? = i > 0 ? chars[i - 1] : nil
        let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
        let preOk = prev == nil || prev!.isWhitespace || "([\u{2014}\u{2013}-".contains(prev!)
        let nextOk = next != nil && !next!.isWhitespace
        return preOk && nextOk
    }
    func closesSingle(_ i: Int) -> Bool {
        let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
        guard let n = next else { return true }
        return n.isWhitespace || ".,;:!?)]\u{2014}\u{2013}-".contains(n)
    }
    for (i, ch) in chars.enumerated() {
        if let st = state {
            if st == "\"" || st == "\u{201c}" || st == "\u{00ab}" {
                let closes = (st == "\"" && (ch == "\"" || ch == "\u{201d}"))
                    || (st == "\u{201c}" && (ch == "\u{201d}" || ch == "\""))
                    || (st == "\u{00ab}" && ch == "\u{00bb}")
                if closes { push(true, buf); buf = ""; state = nil } else { buf.append(ch) }
            } else {
                let closes = (ch == "'" || ch == "\u{2019}" || ch == "\u{2018}") && closesSingle(i)
                if closes { push(true, buf); buf = ""; state = nil } else { buf.append(ch) }
            }
        } else if ch == "\"" || ch == "\u{201c}" || ch == "\u{00ab}" {
            push(false, buf); buf = ""; state = ch == "\u{00ab}" ? ch : (ch == "\"" ? "\"" : "\u{201c}")
        } else if (ch == "'" || ch == "\u{2018}") && opensSingle(i) {
            push(false, buf); buf = ""; state = ch
        } else if ch == "\u{201d}" || ch == "\u{00bb}" {
            continue
        } else {
            buf.append(ch)
        }
    }
    if !buf.isEmpty { push(state != nil, buf) }
    return out
}

    /// Quoted speech inside narration belongs to dialogue: move it out (quotes dropped), keep only
    /// action/description as narration, and skip quotes the dialogue field already repeats.
    static func pullNarrationQuotes(_ narration: String, _ dialogue: String) -> (String, String) {
        let segs = StoryLogic.speechSegments(narration)
        let quoted = segs.filter { $0.spoken }.map { $0.text }
        if quoted.isEmpty { return (narration, dialogue) }
        var rest = segs.filter { !$0.spoken }.map { $0.text }.joined(separator: " ")
        rest = rest.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        rest = rest.replacingOccurrences(of: "\\s+([,.;:!?])", with: "$1", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if let f = rest.first { rest = String(f).uppercased() + rest.dropFirst() }
        if let capRe = try? NSRegularExpression(pattern: "([.!?]\\s+)([a-z])") {
            let rns = rest as NSString
            var out = ""; var last = 0
            for m in capRe.matches(in: rest, range: NSRange(location: 0, length: rns.length)) {
                out += rns.substring(with: NSRange(location: last, length: m.range.location - last))
                out += rns.substring(with: m.range(at: 1)) + rns.substring(with: m.range(at: 2)).uppercased()
                last = m.range.location + m.range.length
            }
            out += rns.substring(from: last)
            rest = out
        }
        func norm(_ x: String) -> String {
            x.lowercased().replacingOccurrences(of: "[^a-z0-9]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        func phraseIn(_ hay: String, _ needle: String) -> Bool {
            let hw = hay.split(separator: " ").map(String.init)
            let nw = needle.split(separator: " ").map(String.init)
            if nw.isEmpty || nw.count > hw.count { return false }
            for i in 0...(hw.count - nw.count) where Array(hw[i..<(i + nw.count)]) == nw { return true }
            return false
        }
        let dlgNorm = norm(dialogue)
        var extra: [String] = []
        for q in quoted {
            let qn = norm(q)
            // Whole-word phrase match only (short quotes like "No." must not vanish inside
            // "Nobody"), and keep quotes with no ASCII words instead of dropping them.
            if !qn.isEmpty && phraseIn(dlgNorm, qn) { continue }
            // Keep the pulled speech marked as spoken (curly quotes) so the bubble renders it white
            // instead of as dim unquoted action when dialogue already contains quoted speech.
            let cleaned = q.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            extra.append("\u{201C}" + cleaned + "\u{201D}")
        }
        var dlg = dialogue.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            let add = extra.joined(separator: " ")
            dlg = dlg.isEmpty ? add : add + " " + dlg
        }
        return (rest, dlg)
    }

    /// Mirrors the PC `stripOuterQuotes`: hides surrounding quote marks on model-written player
    /// speech (shown white in the bubble), keeping the words themselves untouched.
    static func stripOuterQuotes(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            let chars = Array(t)
            guard chars.count >= 2 else { break }
            let a = chars.first!, b = chars.last!
            let paired = (a == "\"" && b == "\"") || (a == "\u{201c}" && b == "\u{201d}") ||
                (a == "\u{00ab}" && b == "\u{00bb}")
            if !paired { break }
            t = String(chars[1..<(chars.count - 1)]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return t
    }

    /// Mirrors PC `_smooth_dialogue_interruptions`: because the app hides quote marks, English
    /// comma speech tags between spoken pieces read as comma run-ons (`You're brave, she mutters,
    /// or dense.`). Turn the speech comma before the narrator into an ellipsis and the narrator's
    /// trailing comma before new speech into a period: `You're brave… she mutters. Or dense.`
    static func smoothDialogueInterruptions(_ dialogue: String) -> String {
        var s = dialogue
        guard !s.isEmpty else { return s }
        let closeClass = "[\"”]"
        guard s.range(of: ",\\s*" + closeClass, options: .regularExpression) != nil else { return s }
        s = replace(s, pattern: ",\\s*([\"”])(?=\\s+[A-Za-z])", with: "…$1")
        guard let re = try? NSRegularExpression(pattern: "([\"”])(\\s+[^\"“”]+),\\s*([\"“])([^A-Za-z]*)([a-z])") else { return s }
        let ns = s as NSString
        let matches = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return s }
        var out = ""
        var cursor = 0
        for m in matches {
            out += ns.substring(with: NSRange(location: cursor, length: m.range.location - cursor))
            out += ns.substring(with: m.range(at: 1))
            out += ns.substring(with: m.range(at: 2))
            out += ". "
            out += ns.substring(with: m.range(at: 3))
            out += ns.substring(with: m.range(at: 4))
            out += ns.substring(with: m.range(at: 5)).uppercased()
            cursor = m.range.location + m.range.length
        }
        if cursor < ns.length { out += ns.substring(from: cursor) }
        return out
    }

    static func normalizeTurnSpeech(_ turn: inout [String: Any], playerName: String, characterName: String) {
        var narration = str(turn["narration"]).trimmingCharacters(in: .whitespacesAndNewlines)
        var dialogue = str(turn["dialogue"]).trimmingCharacters(in: .whitespacesAndNewlines)
        var speaker = str(turn["speaker"]).trimmingCharacters(in: .whitespacesAndNewlines)
        var playerSay = str(turn["player_say"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let pulled = pullNarrationQuotes(narration, dialogue)
        narration = pulled.0
        dialogue = smoothDialogueInterruptions(pulled.1)
        if !speaker.isEmpty && !playerName.isEmpty && speaker.lowercased() == playerName.trimmingCharacters(in: .whitespaces).lowercased() {
            if !dialogue.isEmpty {
                playerSay = playerSay.isEmpty ? dialogue : (playerSay + " " + dialogue)
                dialogue = ""
            }
        }
        if !dialogue.isEmpty && dialogueIsNarration(dialogue, speaker: speaker) {
            narration = narration.isEmpty ? dialogue : (narration + "\n\n" + dialogue)
            dialogue = ""
        }
        if !speaker.isEmpty && dialogue.isEmpty { speaker = "" }
        if !dialogue.isEmpty && speaker.isEmpty && !characterName.isEmpty { speaker = characterName }
        if !playerSay.isEmpty && dialogueIsNarration(playerSay, speaker: "") {
            narration = narration.isEmpty ? playerSay : (narration + "\n\n" + playerSay)
            playerSay = ""
        }
        turn["narration"] = narration
        turn["player_say"] = playerSay
        turn["dialogue"] = dialogue
        turn["speaker"] = speaker
    }

    // MARK: - parse_turn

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

        var narration = str(obj["narration"]).trimmingCharacters(in: .whitespacesAndNewlines)
        var dialogue = str(obj["dialogue"]).trimmingCharacters(in: .whitespacesAndNewlines)
        var playerSay = str(obj["player_say"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if narration.isEmpty && dialogue.isEmpty && playerSay.isEmpty {
            throw NSError(domain: "Lantern", code: 12, userInfo: [NSLocalizedDescriptionKey: "The model reply had no narration, player_say or dialogue."])
        }
        var speaker = str(obj["speaker"]).trimmingCharacters(in: .whitespacesAndNewlines)
        speaker = speaker.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
        if ["narrator", "none", "n/a", "unknown", "null", "-", "\u{2014}"].contains(speaker.lowercased()) { speaker = "" }
        let playerName = str(story["player_name"])
        let charName = str(story["character_name"])
        var sp: [String: Any] = ["narration": narration, "player_say": playerSay, "dialogue": dialogue, "speaker": speaker]
        normalizeTurnSpeech(&sp, playerName: playerName, characterName: charName)
        narration = str(sp["narration"])
        playerSay = str(sp["player_say"])
        dialogue = str(sp["dialogue"])
        speaker = str(sp["speaker"])
        if prev == nil && !playerSay.isEmpty {
            let first = playerSay.first
            let startsQuote = first == "\"" || first == "\u{201c}" || first == "\u{2018}"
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
                    c = str(d["text"]).isEmpty ? (str(d["label"]).isEmpty ? str(d["choice"]) : str(d["label"])) : str(d["text"])
                } else if let s2 = item as? String {
                    c = s2
                } else { continue }
                c = replace(c.trimmingCharacters(in: .whitespacesAndNewlines), pattern: "[\"\\u{201D}\\u{201C}]+\\s*\\.$", with: ".")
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
        let rawScene = replace(str(obj["scene_name"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let sceneName = String(rawScene.prefix(80))
        let rawTag = str(obj["scene_tag"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let newBgPrompt = str(obj["bg_prompt"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let moodRaw = str(obj["mood"]).lowercased().filter { $0.isLetter }
        let mood = moodValues.contains(moodRaw) ? moodRaw : "calm"
        let rawTier = str(obj["bg_tier"]).lowercased()
        let bgTier = ["advanced", "high", "hires", "detailed"].contains(rawTier) ? "advanced" : "standard"

        var outTag: String
        var outSceneName: String
        var outBgPrompt: String
        var outBgTier: String
        var outBgImage = ""
        if let prev, rawTag.isEmpty && rawScene.isEmpty {
            outTag = str(prev["scene_tag"]).isEmpty ? "scene" : str(prev["scene_tag"])
            outSceneName = str(prev["scene_name"]).isEmpty ? "Unknown scene" : str(prev["scene_name"])
            outBgPrompt = str(prev["bg_prompt"])
            outBgTier = str(prev["bg_tier"]).isEmpty ? "standard" : str(prev["bg_tier"])
            outBgImage = str(prev["bg_image"])
        } else {
            let tagSrc = rawTag.isEmpty ? (rawScene.isEmpty ? "scene" : rawScene) : rawTag
            let t0 = replace(tagSrc.lowercased(), pattern: "[^a-z0-9]+", with: "-")
                .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
            let tag = String(t0.prefix(48))
            let proposedTag = tag.isEmpty ? "scene" : tag
            outTag = proposedTag
            outSceneName = sceneName.isEmpty ? proposedTag.replacingOccurrences(of: "-", with: " ").capitalized : sceneName
            outBgPrompt = newBgPrompt.isEmpty ? sceneName : newBgPrompt
            outBgTier = bgTier
            var same = false
            if let prev {
                same = sameScene(prev, tag: proposedTag, name: rawScene)
                // Phantom scene drift (server.py `_real_scene_recipe`): a renamed place with no
                // real background description (empty or just a title echo) must not repaint.
                if !same && !realSceneRecipe(sceneName: rawScene, bgPrompt: newBgPrompt) { same = true }
            }
            if let prev, same {
                if !str(prev["scene_tag"]).isEmpty { outTag = str(prev["scene_tag"]) }
                if !str(prev["scene_name"]).isEmpty { outSceneName = str(prev["scene_name"]) }
                if !str(prev["bg_prompt"]).isEmpty { outBgPrompt = str(prev["bg_prompt"]) }
                if !str(prev["bg_tier"]).isEmpty { outBgTier = str(prev["bg_tier"]) }
                outBgImage = str(prev["bg_image"])
            } else if let prev,
                      let prior = ((story["turns"] as? [[String: Any]]) ?? []).reversed().first(where: { t in
                          !str(t["bg_image"]).isEmpty && sameScene(t, tag: proposedTag, name: rawScene)
                      }) {
                // Returning to a place painted earlier in this story: reuse its background.
                _ = prev
                if !str(prior["scene_tag"]).isEmpty { outTag = str(prior["scene_tag"]) }
                if !str(prior["scene_name"]).isEmpty { outSceneName = str(prior["scene_name"]) }
                if !str(prior["bg_prompt"]).isEmpty { outBgPrompt = str(prior["bg_prompt"]) }
                if !str(prior["bg_tier"]).isEmpty { outBgTier = str(prior["bg_tier"]) }
                outBgImage = str(prior["bg_image"])
            }
        }

        // arrive
        var arrive: [String: Any] = [:]
        if let rawArr = obj["arrive"] as? [String: Any] {
            let norm: (String) -> String = { replace($0, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) }
            let aName = norm(str(rawArr["name"]))
            let aRole = norm(str(rawArr["role"]))
            let aLook = norm(str(rawArr["look"]))
            let bad: Set<String> = [playerName.trimmingCharacters(in: .whitespaces).lowercased(),
                                    charName.trimmingCharacters(in: .whitespaces).lowercased(),
                                    "narrator", "none", "nobody", "no one", "you"]
            if !aName.isEmpty && !bad.contains(aName.lowercased()) {
                arrive = ["name": String(aName.prefix(40)), "role": String(aRole.prefix(300)), "look": String(aLook.prefix(300))]
            }
        }

        // check
        var check: [String: Any] = [:]
        if let rawChk = obj["check"] as? [String: Any] {
            let norm: (String, Int) -> String = { String(replace($0, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix($1)) }
            let cReason = norm(str(rawChk["reason"]), 120)
            let cTrait = norm(str(rawChk["trait"]), 24)
            let cFail = norm(str(rawChk["fail"]), 140)
            let cTarget = intVal(rawChk["target"]) ?? 0
            if !cReason.isEmpty && (2...6).contains(cTarget) {
                check = ["reason": cReason, "trait": cTrait.isEmpty ? "Luck" : cTrait, "target": cTarget, "fail": cFail]
            }
        }

        // texts
        var texts: [String] = []
        if let rawTexts = obj["texts"] as? [Any] {
            for item in rawTexts {
                var tx = ""
                if let d = item as? [String: Any] {
                    tx = str(d["text"]).isEmpty ? (str(d["message"]).isEmpty ? str(d["body"]) : str(d["message"])) : str(d["text"])
                } else if let t = item as? String { tx = t }
                tx = replace(tx, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                tx = String(tx.trimmingCharacters(in: CharacterSet(charactersIn: "\"")).prefix(textChars))
                if !tx.isEmpty && !texts.contains(tx) { texts.append(tx) }
            }
        }
        texts = Array(texts.prefix(textMax))

        // status
        var status: [String: String] = [:]
        let rawStatus = obj["status"] as? [String: Any] ?? [:]
        for k in statusKeys {
            let v = replace(str(rawStatus[k]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            status[k] = String(v.prefix(60))
        }

        // calendar
        var baseCal = normalizeCalendar(story["calendar"], prev: nil, allowBackwards: true)
        if baseCal == nil, let prev { baseCal = normalizeCalendar(prev["calendar"], prev: nil, allowBackwards: true) }
        if baseCal == nil { baseCal = nowCalendar() }
        let cal = normalizeCalendar(obj["calendar"], prev: baseCal, allowBackwards: prev == nil) ?? baseCal!

        // story extras: outfit, event cut, relationships, inventory, skills (server.py parse_turn)
        let cleanLine: (Any?, Int) -> String = { raw, maxLen in
            String(replace(str(raw), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLen))
        }
        let outfit = cleanLine(obj["outfit"], 40)
        let eventCut = cleanLine(obj["event_cut"], 200)
        let bgm = cleanLine(obj["bgm"], 120)
        let gaugeDelta = max(-3, min(3, intVal(obj["gauge_delta"]) ?? 0))
        var guestMoods: [[String: Any]] = []
        if let rawGM = obj["guest_moods"] as? [Any] {
            var seenGM = Set<String>()
            for item in rawGM {
                guard let gm = item as? [String: Any] else { continue }
                let gn = cleanLine(gm["name"], 40)
                if gn.isEmpty || seenGM.contains(gn.lowercased()) { continue }
                seenGM.insert(gn.lowercased())
                let rawMood = str(gm["mood"]).lowercased().filter { $0.isLetter }
                guestMoods.append(["name": gn, "mood": moodValues.contains(rawMood) ? rawMood : "calm"])
            }
            guestMoods = Array(guestMoods.prefix(6))
        }
        // Optional fields stay nil when the model left the key out (or sent the wrong type), so
        // applyTurnFeatures can fall back to the previous story state.
        var relationships: [Any]? = nil
        if let rawRels = obj["relationships"] as? [Any] {
            var rels: [[String: Any]] = []
            var seen = Set<String>()
            for item in rawRels {
                guard let r = item as? [String: Any] else { continue }
                let nm = cleanLine(r["name"], 40)
                if nm.isEmpty || seen.contains(nm.lowercased()) { continue }
                seen.insert(nm.lowercased())
                let num: (String) -> Int = { k in max(0, min(100, intVal(r[k]) ?? 0)) }
                rels.append(["name": nm, "trust": num("trust"), "affection": num("affection"),
                             "tension": num("tension"), "note": cleanLine(r["note"], 140)])
            }
            relationships = Array(rels.prefix(8))
        }
        var inventory: [Any]? = nil
        if let rawInv = obj["inventory"] as? [Any] {
            var inv: [String] = []
            for item in rawInv {
                let tx = cleanLine(item, 40)
                if !tx.isEmpty && !inv.contains(tx) { inv.append(tx) }
            }
            inventory = Array(inv.prefix(10))
        }
        var skills: [String: Any]? = nil
        if let rawSkills = obj["skills"] as? [String: Any] {
            var sk: [String: Any] = [:]
            var seenCount = 0
            for (k, v) in rawSkills {
                if seenCount >= 10 { break }
                seenCount += 1
                let nm = cleanLine(k, 24)
                if nm.isEmpty { continue }
                guard let iv = intVal(v) else { continue }
                sk[nm] = max(0, min(5, iv))
            }
            skills = sk
        }

        var out: [String: Any] = [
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
            "outfit": outfit,
            "event_cut": eventCut,
            "bgm": bgm,
            "gauge_delta": gaugeDelta,
            "guest_moods": guestMoods,
            "player_action": NSNull(),
            "ts": Int(Date().timeIntervalSince1970),
        ]
        if let relationships { out["relationships"] = relationships } else { out["relationships"] = NSNull() }
        if let inventory { out["inventory"] = inventory } else { out["inventory"] = NSNull() }
        if let skills { out["skills"] = skills } else { out["skills"] = NSNull() }
        return out
    }

    // MARK: - Story feature application (server.py _apply_arrival / _apply_turn_features / _rollback)

    static func applyArrival(story: inout [String: Any], turn: inout [String: Any]) {
        guard let arr = turn["arrive"] as? [String: Any], !str(arr["name"]).isEmpty else {
            turn["arrive"] = [String: Any]()
            return
        }
        let name = String(str(arr["name"]).trimmingCharacters(in: .whitespaces).prefix(40))
        let lead = str(story["character_name"]).trimmingCharacters(in: .whitespaces).lowercased()
        let player = str(story["player_name"]).trimmingCharacters(in: .whitespaces).lowercased()
        if name.isEmpty || [lead, player, "narrator", "none"].contains(name.lowercased()) {
            turn["arrive"] = [String: Any]()
            return
        }
        var guests = (story["guests"] as? [[String: Any]]) ?? []
        var arrDict = arr
        if let idx = guests.firstIndex(where: { str($0["name"]).lowercased() == name.lowercased() }) {
            var g = guests[idx]
            if !str(arr["role"]).isEmpty { g["role"] = String(str(arr["role"]).prefix(300)) }
            if !str(arr["look"]).isEmpty { g["look"] = String(str(arr["look"]).prefix(300)) }
            guests[idx] = g
            arrDict["id"] = str(g["id"])
            arrDict["name"] = str(g["name"])
            story["guests"] = guests
            turn["arrive"] = arrDict
            return
        }
        if guests.count >= maxGuests {
            turn["arrive"] = [String: Any]()
            return
        }
        let gid = "g" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(8)
        let rawRole = str(arr["role"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let g: [String: Any] = ["id": gid, "name": name,
                                "role": String((rawRole.isEmpty ? "a new face" : rawRole).prefix(300)),
                                "look": String(str(arr["look"]).prefix(300)),
                                "images": [String: Any](), "image": "", "mood": ""]
        guests.append(g)
        story["guests"] = guests
        arrDict["id"] = gid
        arrDict["name"] = name
        turn["arrive"] = arrDict
    }

    static func applyTurnFeatures(story: inout [String: Any], turn: inout [String: Any]) {
        let f = storyFeatures(story)
        story["features"] = f
        let turns = (story["turns"] as? [[String: Any]]) ?? []
        let opening = turns.isEmpty
        let baseCal = normalizeCalendar(story["calendar"], prev: nil, allowBackwards: true) ?? nowCalendar()
        let setText = ["premise", "opening_brief", "title"].map { str(story[$0]) }.joined(separator: " ")
        let cal: [String: Any]
        if calendarDate(turn["calendar"] as? [String: Any]) != nil {
            let norm = normalizeCalendar(turn["calendar"], prev: baseCal, allowBackwards: true) ?? baseCal
            if opening {
                cal = enforceOpeningCalendar(norm, anchor: baseCal, settingText: setText)
            } else {
                cal = enforceActionCalendar(norm, prev: baseCal, action: str(turn["player_action"]))
            }
        } else if opening {
            let text = ["narration", "dialogue", "player_say"].map { str(turn[$0]) }.joined(separator: " ")
            cal = enforceOpeningCalendar(inferCalendarFromText(text, base: baseCal), anchor: baseCal, settingText: setText)
        } else {
            cal = enforceActionCalendar(baseCal, prev: baseCal, action: str(turn["player_action"]))
        }
        story["calendar"] = cal
        turn["calendar"] = cal

        var phone = (story["phone"] as? [String: Any]) ?? ["messages": [Any]()]
        var msgs = (phone["messages"] as? [[String: Any]]) ?? []
        if f["phone"] != true {
            turn["texts"] = [String]()
            turn.removeValue(forKey: "texts_id")
        } else {
            let texts = cleanTexts(turn["texts"])
            turn["texts"] = texts
            if !texts.isEmpty {
                let now = Int(Date().timeIntervalSince1970)
                let tag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
                turn["texts_id"] = tag
                for tx in texts {
                    msgs.append(["from": "them", "text": tx, "ts": now, "turn_ts": turn["ts"] ?? now, "batch": tag])
                }
                if msgs.count > phoneMaxMessages { msgs = Array(msgs.suffix(phoneMaxMessages)) }
            } else {
                turn.removeValue(forKey: "texts_id")
            }
        }
        phone["messages"] = msgs
        story["phone"] = phone

        if f["status"] != true {
            turn["status"] = [String: Any]()
        } else {
            let prev = (story["status"] as? [String: Any]) ?? [:]
            let raw = (turn["status"] as? [String: Any]) ?? [:]
            var merged: [String: String] = [:]
            for k in statusKeys {
                let v = String(replace(str(raw[k]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
                merged[k] = v.isEmpty ? String(str(prev[k]).prefix(60)) : v
            }
            story["status"] = merged
            turn["status"] = merged
        }
        if f["dice"] != true { turn["check"] = [String: Any]() }

        // --- story extras: outfit, event cut, relationships, inventory, skills (always on) ---
        let cleanLine: (Any?, Int) -> String = { raw, maxLen in
            String(replace(str(raw), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLen))
        }
        let rawOutfit = cleanLine(turn["outfit"], 40)
        let outfit = rawOutfit.isEmpty ? str(story["current_outfit"]) : rawOutfit
        turn["outfit"] = outfit
        if !outfit.isEmpty { story["current_outfit"] = outfit }
        turn["event_cut"] = cleanLine(turn["event_cut"], 200)
        if str(turn["event_cut"]).isEmpty, let rules = story["event_cut_rules"] as? [Any] {
            let hay = ["narration", "dialogue", "player_say", "player_action"].map { str(turn[$0]) }.joined(separator: " ").lowercased()
            for rawRule in rules {
                let rule = str(rawRule)
                if rule.isEmpty { continue }
                let parts = rule.components(separatedBy: "|")
                let hasBrief = parts.count > 1
                let key = (hasBrief ? parts[0] : rule).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let desc = String((hasBrief ? parts.dropFirst().joined(separator: "|") : rule).trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
                if !key.isEmpty && !desc.isEmpty && hay.contains(key) {
                    turn["event_cut"] = desc
                    break
                }
            }
        }
        // Guest expressions: apply per-guest mood hints onto the guest registry.
        if let gms = turn["guest_moods"] as? [[String: Any]], var guests = story["guests"] as? [[String: Any]] {
            for gm in gms {
                let gn = str(gm["name"]).lowercased()
                if gn.isEmpty { continue }
                for i in guests.indices where str(guests[i]["name"]).lowercased() == gn {
                    guests[i]["mood"] = str(gm["mood"])
                }
            }
            story["guests"] = guests
        }
        // Local BGM: accept only a plain filename; "" keeps the current track.
        let wantedBgm = str(turn["bgm"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let safeBgm = wantedBgm.range(of: "^[A-Za-z0-9][A-Za-z0-9 ._()\\-]{0,100}\\.[A-Za-z0-9]{2,5}$", options: .regularExpression) != nil ? wantedBgm : ""
        turn["bgm_before"] = str(story["current_bgm"])
        if !safeBgm.isEmpty && safeBgm != str(story["current_bgm"]) {
            story["current_bgm"] = safeBgm
        }
        turn["bgm"] = safeBgm
        // Sudden event gauge: optional timed goal resolved from the model's gauge_delta.
        if var ev = story["sudden_event"] as? [String: Any], !str(ev["goal"]).isEmpty {
            let statusNow = str(ev["status"]).isEmpty ? "active" : str(ev["status"])
            if statusNow == "active" {
                turn["sudden_before"] = ev
                let delta = max(-3, min(3, intVal(turn["gauge_delta"]) ?? 0))
                let cur = max(0, min(100, (intVal(ev["current"]) ?? intVal(ev["start"]) ?? 0) + delta))
                let left = max(0, (intVal(ev["turns_left"]) ?? 0) - 1)
                let start = intVal(ev["start"]) ?? 0
                let target = intVal(ev["target"]) ?? 100
                ev["current"] = cur
                ev["turns_left"] = left
                let won = target >= start ? cur >= target : cur <= target
                if won {
                    ev["status"] = "won"
                    ev["outcome"] = "\(str(ev["goal"])) - achieved with \(str(ev["gauge_name"])) at \(cur)."
                } else if left <= 0 {
                    ev["status"] = "lost"
                    ev["outcome"] = "\(str(ev["goal"])) - ran out of turns with \(str(ev["gauge_name"])) at \(cur)."
                }
                turn["gauge_delta"] = delta
                story["sudden_event"] = ev
                turn["sudden_event"] = ["goal": ev["goal"] ?? "", "gauge_name": ev["gauge_name"] ?? "", "current": cur,
                                        "target": target, "turns_left": left, "status": ev["status"] ?? "active",
                                        "outcome": ev["outcome"] ?? ""]
            } else {
                turn["gauge_delta"] = 0
                turn["sudden_event"] = ["goal": ev["goal"] ?? "", "gauge_name": ev["gauge_name"] ?? "",
                                        "current": intVal(ev["current"]) ?? 0, "target": intVal(ev["target"]) ?? 100,
                                        "turns_left": intVal(ev["turns_left"]) ?? 0, "status": ev["status"] ?? "",
                                        "outcome": ev["outcome"] ?? ""]
            }
        }
        if let rawInv = turn["inventory"] as? [Any] {
            var inv: [String] = []
            for item in rawInv {
                let tx = cleanLine(item, 40)
                if !tx.isEmpty && !inv.contains(tx) { inv.append(tx) }
            }
            story["inventory"] = Array(inv.prefix(10))
        }
        turn["inventory"] = (story["inventory"] as? [Any])?.map { str($0) } ?? [String]()
        if let rawSkills = turn["skills"] as? [String: Any] {
            var sk: [String: Any] = [:]
            var seenCount = 0
            for (k, v) in rawSkills {
                if seenCount >= 10 { break }
                seenCount += 1
                let nm = cleanLine(k, 24)
                if nm.isEmpty { continue }
                guard let iv = intVal(v) else { continue }
                sk[nm] = max(0, min(5, iv))
            }
            story["skills"] = sk
        }
        turn["skills"] = (story["skills"] as? [String: Any]) ?? [String: Any]()
        let extraTurn: [String: Any]? = (turn["relationships"] as? [Any]) != nil ? turn : nil
        if extraTurn == nil { turn["relationships"] = [Any]() }
        recomputeRelationships(story: &story, extraTurn: extraTurn)
    }

    /// server.py _clean_relationships: sanitize + dedupe by lowercased name, capped at 8.
    static func cleanRelationships(_ raw: Any?) -> [[String: Any]] {
        guard let list = raw as? [Any] else { return [] }
        var out: [[String: Any]] = []
        var seen = Set<String>()
        let cleanLine: (Any?, Int) -> String = { value, maxLen in
            String(replace(str(value), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLen))
        }
        for item in list {
            guard let r = item as? [String: Any] else { continue }
            let nm = cleanLine(r["name"], 40)
            if nm.isEmpty || seen.contains(nm.lowercased()) { continue }
            seen.insert(nm.lowercased())
            let num: (String) -> Int = { k in max(0, min(100, intVal(r[k]) ?? 0)) }
            out.append(["name": nm, "trust": num("trust"), "affection": num("affection"),
                        "tension": num("tension"), "note": cleanLine(r["note"], 140)])
        }
        return Array(out.prefix(8))
    }

    /// server.py _recompute_relationships: relationships are the running merge of every beat's
    /// entries (lead character first); undo / load / branch rebuild them from the remaining turns.
    static func recomputeRelationships(story: inout [String: Any], extraTurn: [String: Any]? = nil) {
        var seq = (story["turns"] as? [[String: Any]]) ?? []
        if let extraTurn { seq.append(extraTurn) }
        var merged: [String: [String: Any]] = [:]
        var order: [String] = []
        for t in seq {
            for r in cleanRelationships(t["relationships"]) {
                let key = str(r["name"]).lowercased()
                if var prev = merged[key] {
                    for (k, v) in r { prev[k] = v }
                    merged[key] = prev
                } else {
                    merged[key] = r
                    order.append(key)
                }
            }
        }
        let lead = str(story["character_name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let rels = order.compactMap { merged[$0] }
        let leadRels = rels.filter { str($0["name"]).lowercased() == lead }
        let otherRels = rels.filter { str($0["name"]).lowercased() != lead }
        story["relationships"] = leadRels + otherRels
    }

    /// server.py _prune_guests: drop guests no remaining turn introduces any more.
    static func pruneGuests(story: inout [String: Any], turns: [[String: Any]]) {
        let guests = (story["guests"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
        var used = Set<String>()
        for t in turns {
            if let arr = t["arrive"] as? [String: Any] {
                let gid = str(arr["id"])
                if !gid.isEmpty { used.insert(gid) }
            }
        }
        story["guests"] = guests.filter { used.contains(str($0["id"])) }
    }

    static let pinnedMaxFacts = 32

    /// server.py _normalize_pinned_facts: strings only, single-line, <=160 chars, unique (case-insensitive).
    static func normalizePinnedFacts(_ raw: Any?) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        guard let arr = raw as? [Any] else { return out }
        for item in arr {
            guard let s0 = item as? String else { continue }
            var s = s0.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if s.count > 160 { s = String(s.prefix(160)) }
            if s.isEmpty { continue }
            let key = s.lowercased()
            if seen.contains(key) { continue }
            seen.insert(key)
            out.append(s)
            if out.count >= pinnedMaxFacts { break }
        }
        return out
    }

    /// server.py _story_state_context: compact running state fed to the model with every beat so
    /// a small local model stays consistent (outfit, relationships, inventory, skills, pinned canon, memory).
    // MARK: - Story direction context (server.py _roleplay_style_context / _lorebook_context / _sudden_event_context)

    static let roleplayStyleDefaults: [String: String] = [
        "pov": "second", "tense": "present", "length": "auto", "emphasis": "balanced",
        "pacing": "normal", "difficulty": "normal", "genre": "", "voice": "",
    ]
    static let roleplayStyleOptions: [String: [String]] = [
        "pov": ["first", "second", "third"], "tense": ["present", "past"],
        "length": ["auto", "short", "medium", "long"], "emphasis": ["balanced", "dialogue", "action"],
        "pacing": ["normal", "slow", "fast"], "difficulty": ["normal", "easy", "hard"],
    ]

    static func normalizeRoleplayStyle(_ raw: Any?) -> [String: String] {
        var out = roleplayStyleDefaults
        guard let d = raw as? [String: Any] else { return out }
        for (k, opts) in roleplayStyleOptions {
            let v = str(d[k]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if opts.contains(v) { out[k] = v }
        }
        for k in ["genre", "voice"] {
            let v = replace(str(d[k]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            out[k] = String(v.prefix(120))
        }
        return out
    }

    static func roleplayStyleContext(_ story: [String: Any]) -> String {
        let st = normalizeRoleplayStyle(story["roleplay_style"])
        if st == roleplayStyleDefaults { return "" }
        let povMap = ["first": "first person ('I') for the player's voice and narration centered on the player",
                      "second": "second person ('you') as the default interactive style",
                      "third": "third person ('he/she/they') for narration about the player"]
        let pov = povMap[st["pov"] ?? ""] ?? (st["pov"] ?? "")
        let lengthMap = ["short": "Keep each beat short (1-2 sentences per field).",
                         "medium": "Use a balanced medium beat (2-3 sentences per field).",
                         "long": "Write richer, longer beats (3-5 sentences per field) when the scene earns it.",
                         "auto": ""]
        let emphMap = ["dialogue": "Emphasize spoken dialogue and emotional exchange over action.",
                       "action": "Emphasize physical action, staging and environmental detail; keep dialogue terser.",
                       "balanced": ""]
        let pacingMap = ["slow": "Pace the story slowly: linger on mood and small details.",
                         "fast": "Pace the story briskly: keep events moving every beat.",
                         "normal": ""]
        let diffMap = ["easy": "World difficulty: forgiving; let clever player ideas usually work.",
                       "hard": "World difficulty: harsh and consequential; setbacks are real and costs stick.",
                       "normal": ""]
        var bits = ["STYLE PROFILE (apply to every beat): narration POV/voice: \(pov)."]
        if (st["tense"] ?? "present") != "present" { bits.append("Use past tense narration consistently.") }
        let genre = st["genre"] ?? ""
        let voice = st["voice"] ?? ""
        let extras: [String] = [
            lengthMap[st["length"] ?? ""] ?? "",
            emphMap[st["emphasis"] ?? ""] ?? "",
            pacingMap[st["pacing"] ?? ""] ?? "",
            diffMap[st["difficulty"] ?? ""] ?? "",
            genre.isEmpty ? "" : "Genre/tone flavour: \(genre).",
            voice.isEmpty ? "" : "Narrator voice: \(voice).",
        ]
        for extra in extras where !extra.isEmpty { bits.append(extra) }
        return bits.joined(separator: "\n")
    }

    static func normalizeLorebook(_ raw: Any?) -> [[String: Any]] {
        guard let arr = raw as? [Any] else { return [] }
        var out: [[String: Any]] = []
        for item in arr.prefix(80) {
            guard let d = item as? [String: Any] else { continue }
            let content = String(replace(str(d["content"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
            if content.isEmpty { continue }
            var keys: [String] = []
            if let ks = d["keys"] as? String {
                keys = ks.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            } else if let kl = d["keys"] as? [Any] {
                keys = kl.map { str($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            keys = Array(keys.map { String($0.prefix(60)) }.prefix(12))
            let rawName = replace(str(d["name"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            var name = String(rawName.prefix(60))
            if name.isEmpty { name = keys.first ?? "Lore" }
            let givenID = str(d["id"])
            let id = givenID.isEmpty ? String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10)) : givenID
            let enabled: Bool = (d["enabled"] as? Bool) != false
            out.append(["id": id, "name": name, "keys": keys, "content": content, "enabled": enabled])
        }
        return out
    }

    static func lorebookContext(_ story: [String: Any], action: String?, history: [[String: Any]]) -> String {
        let entries = normalizeLorebook(story["lorebook"])
        if entries.isEmpty { return "" }
        let recent = history.suffix(2).map {
            str($0["narration"]) + " " + str($0["dialogue"]) + " " + str($0["player_say"])
        }.joined(separator: " ")
        let hay = (str(action) + " " + recent).lowercased()
        var picked: [String] = []
        let budget = 1800
        for e in entries {
            if (e["enabled"] as? Bool) == false { continue }
            let keys = ((e["keys"] as? [String]) ?? []).map { $0.lowercased() }.filter { !$0.isEmpty }
            if !keys.isEmpty && !keys.contains(where: { hay.contains($0) }) { continue }
            let line = "- \(str(e["name"])): \(str(e["content"]))"
            if picked.reduce(0, { $0 + $1.count }) + line.count > budget { break }
            picked.append(line)
        }
        if picked.isEmpty { return "" }
        return "[LOREBOOK - world facts that apply to this beat; use naturally, never mention the lorebook]\n" + picked.joined(separator: "\n")
    }

    /// server.py normalize_sudden_event: build the stored sudden-event dict from editor input.
    /// Re-editing the shape restarts it; saving unchanged keeps the existing runtime state.
    static func normalizeSuddenEventInput(_ raw: [String: Any], existing: [String: Any]?) -> [String: Any]? {
        if (raw["enabled"] as? Bool) == false || str(raw["goal"]).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nil
        }
        let goal = String(replace(str(raw["goal"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(180))
        let rawName = String(replace(str(raw["gauge_name"]), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        let gaugeName = rawName.isEmpty ? "Progress" : rawName
        let start = max(0, min(100, intVal(raw["start"]) ?? 0))
        let target = max(0, min(100, intVal(raw["target"]) ?? 100))
        let turns = max(1, min(30, intVal(raw["turns"]) ?? 5))
        if let ex = existing, str(ex["goal"]) == goal, str(ex["gauge_name"]) == gaugeName,
           intVal(ex["target"]) == target, intVal(ex["turns"]) == turns, intVal(ex["start"]) == start {
            return ex
        }
        return ["enabled": true, "goal": goal, "gauge_name": gaugeName, "start": start, "target": target,
                "turns": turns, "current": start, "turns_left": turns, "status": "active", "outcome": ""]
    }

    static func suddenEventContext(_ story: [String: Any]) -> String {
        guard let ev = story["sudden_event"] as? [String: Any], (ev["enabled"] as? Bool) != false,
              !str(ev["goal"]).isEmpty else { return "" }
        let status = str(ev["status"]).isEmpty ? "active" : str(ev["status"])
        if status != "active" {
            let outcome = str(ev["outcome"])
            return "[SUDDEN EVENT - RESOLVED: \(str(ev["goal"])) -> \(status.uppercased())\(outcome.isEmpty ? "" : ": " + outcome). Do not change gauge_delta (set 0) or replay the result; move on.]"
        }
        return "[SUDDEN EVENT - hidden goal: \(str(ev["goal"]))]\nGauge \(str(ev["gauge_name"])): \(intVal(ev["current"]) ?? 0) / target \(intVal(ev["target"]) ?? 100), \(intVal(ev["turns_left"]) ?? 0) turn(s) left.\nReturn \"gauge_delta\" from -3 to 3 for how strongly this beat's outcome moves the gauge toward the goal (positive = closer, negative = setback, 0 = no change). If this beat reaches the target or uses the last turn, narrate the outcome honestly; the app resolves the win/loss."
    }

    static func storyStateContext(_ story: [String: Any]) -> [String] {
        var lines: [String] = []
        let st = (story["status"] as? [String: Any]) ?? [:]
        let statusBits = statusKeys.compactMap { k -> String? in
            let v = str(st[k]).trimmingCharacters(in: .whitespacesAndNewlines)
            return v.isEmpty ? nil : "\(k)=\(v)"
        }
        if !statusBits.isEmpty { lines.append("Status: " + statusBits.joined(separator: ", ")) }
        let outfit = str(story["current_outfit"])
        if !outfit.isEmpty {
            let rawName = str(story["character_name"])
            let cn = rawName.isEmpty ? "The lead character" : rawName
            lines.append("\(cn)'s current outfit: \(outfit)")
        }
        if let rels = story["relationships"] as? [Any], !rels.isEmpty {
            var bits: [String] = []
            for item in rels.prefix(8) {
                guard let r = item as? [String: Any] else { continue }
                let name = str(r["name"])
                if name.isEmpty { continue }
                let trust = intVal(r["trust"]) ?? 0
                let affection = intVal(r["affection"]) ?? 0
                let tension = intVal(r["tension"]) ?? 0
                let note = str(r["note"])
                bits.append("\(name) (trust \(trust), affection \(affection), tension \(tension)\(note.isEmpty ? "" : "; " + note))")
            }
            if !bits.isEmpty {
                lines.append("Relationships with the player: " + bits.joined(separator: " | "))
            }
        }
        if let inv = story["inventory"] as? [Any], !inv.isEmpty {
            let items = inv.prefix(10).map { str($0) }
            lines.append("Player inventory: " + items.joined(separator: ", "))
        }
        if let skills = story["skills"] as? [String: Any], !skills.isEmpty {
            let bits = Array(skills).sorted { $0.key < $1.key }.prefix(10).map { "\($0.key) \(str($0.value))" }
            if !bits.isEmpty { lines.append("Player skills: " + bits.joined(separator: ", ")) }
        }
        let pinned = normalizePinnedFacts(story["pinned_facts"])
        if !pinned.isEmpty {
            lines.append("Pinned canon (always true; respect naturally, never contradict): " + pinned.joined(separator: "; "))
        }
        let mem = (story["memory"] as? [String: Any]) ?? [:]
        let summary = str(mem["summary"])
        if !summary.isEmpty {
            lines.append("Story recap so far: " + String(summary.prefix(900)))
        }
        for (key, label) in [("facts", "Established facts"), ("threads", "Open threads")] {
            let raw = (mem[key] as? [Any]) ?? []
            let vals = raw.map { str($0) }
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                .prefix(6)
                .map { String($0.prefix(160)) }
            if !vals.isEmpty { lines.append(label + ": " + vals.joined(separator: "; ")) }
        }
        return lines
    }

    // MARK: - Long-story memory (server.py api_story_memory)

    static let memorySystemPrompt = "You maintain a concise story bible for an interactive visual novel. Read the previous bible and the transcript, then return JSON "
        + "with a fresh running summary (under 180 words, past tense, key events and current situation), a list of up to 8 established "
        + "facts about the world, characters, promises, objects and places, and up to 6 open threads or unresolved tensions. Only include "
        + "what the story actually establishes; never invent. Write names exactly as they appear."

    /// server.py api_story_memory: messages asking the local model for a fresh story bible.
    static func memoryMessages(_ story: [String: Any]) -> [(role: String, content: String)] {
        let turns = (story["turns"] as? [[String: Any]]) ?? []
        var lines: [String] = []
        for t in turns.suffix(60) {
            let tx = String(turnToText(t).replacingOccurrences(of: "\n", with: " ").prefix(520))
            if !tx.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lines.append(tx) }
        }
        let cname = str(story["character_name"]).isEmpty ? "the lead character" : str(story["character_name"])
        let pname = str(story["player_name"]).isEmpty ? "the player" : str(story["player_name"])
        let prev = (story["memory"] as? [String: Any]) ?? [:]
        var prevTxt = ""
        if !prev.isEmpty {
            let facts = ((prev["facts"] as? [Any]) ?? []).map { str($0) }.joined(separator: "; ")
            let threads = ((prev["threads"] as? [Any]) ?? []).map { str($0) }.joined(separator: "; ")
            prevTxt = "PREVIOUS BIBLE:\n" + str(prev["summary"]) + "\nFACTS: " + facts + "\nTHREADS: " + threads
        }
        let user = String(("Lead character: \(cname). Player: \(pname).\n\(prevTxt)\n\nTRANSCRIPT (oldest to newest):\n"
            + lines.joined(separator: "\n")).prefix(14000))
        return [(role: "system", content: memorySystemPrompt), (role: "user", content: user)]
    }

    static func cleanTexts(_ raw: Any?) -> [String] {
        var out: [String] = []
        if let list = raw as? [Any] {
            for item in list {
                var x = ""
                if let d = item as? [String: Any] {
                    x = str(d["text"]).isEmpty ? (str(d["message"]).isEmpty ? str(d["body"]) : str(d["message"])) : str(d["text"])
                } else if let s = item as? String { x = s }
                let tx = String(replace(x, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "\"")).prefix(textChars))
                if !tx.isEmpty && !out.contains(tx) { out.append(tx) }
            }
        }
        return Array(out.prefix(textMax))
    }

    static func rollbackTurnFeatures(story: inout [String: Any], removed: [String: Any]?, remaining: [[String: Any]]) {
        guard let removed else { return }
        if var phone = story["phone"] as? [String: Any], var msgs = phone["messages"] as? [[String: Any]] {
            if let tag = removed["texts_id"] as? String, !tag.isEmpty {
                msgs = msgs.filter { str($0["batch"]) != tag }
            } else if let rts = intVal(removed["ts"]) {
                msgs = msgs.filter { m in
                    !(intVal(m["turn_ts"]) == rts && str(m["batch"]).isEmpty && !boolVal(m["reply"]))
                }
            }
            phone["messages"] = msgs
            story["phone"] = phone
        }
        let prev = remaining.last
        if let snap = prev?["status"] as? [String: Any], !snap.isEmpty {
            var st: [String: String] = [:]
            for k in statusKeys { st[k] = String(str(snap[k]).prefix(60)) }
            story["status"] = st
        } else {
            story["status"] = emptyStatus()
        }
        if let pcal = normalizeCalendar(prev?["calendar"], prev: nil, allowBackwards: true) {
            story["calendar"] = pcal
        }
        if let p = prev {
            story["current_outfit"] = str(p["outfit"])
        } else {
            story["current_outfit"] = ""
        }
        if let sb = removed["sudden_before"] as? [String: Any] {
            story["sudden_event"] = sb
        }
        if let bb = removed["bgm_before"] {
            story["current_bgm"] = str(bb)
        }
        if let p = prev, let inv = p["inventory"] as? [Any] {
            story["inventory"] = inv.map { str($0) }
        } else {
            story["inventory"] = [String]()
        }
        if let p = prev, let sk = p["skills"] as? [String: Any] {
            story["skills"] = sk
        } else {
            story["skills"] = [String: Any]()
        }
        var rebuilt = story
        rebuilt["turns"] = remaining
        recomputeRelationships(story: &rebuilt)
        story["relationships"] = rebuilt["relationships"] ?? [Any]()
    }

    // MARK: - Phone reply prompt (server.py phone_reply)

    static func phoneReplyMessages(story: [String: Any], incoming: String) -> [(role: String, content: String)] {
        let charName = str(story["character_name"]).isEmpty ? "Them" : str(story["character_name"]).trimmingCharacters(in: .whitespaces)
        let charRole = str(story["character_role"]).isEmpty ? "a mysterious stranger" : str(story["character_role"])
        let playerName = str(story["player_name"]).isEmpty ? "the player" : str(story["player_name"])
        let title = str(story["title"]).isEmpty ? "the story" : str(story["title"])
        var msgs: [(String, String)] = []
        let sys = "You are \(charName) (\(charRole)) in the interactive story \"\(title)\". "
            + "You are texting \(playerName) on their phone, in character, between scenes. "
            + "Write ONE short text message back: casual texting voice, 1-2 sentences, under 200 characters, "
            + "no narration, no asterisks, no stage directions, no quotes. "
            + "Stay in \(charName)'s voice and consistent with the story so far. "
            + "A text can be warm, teasing, worried, guarded or brief - whatever fits the moment. Never mention being an AI. "
            + "Reply with ONLY a JSON object: {\"reply\": \"...\"}"
        msgs.append(("system", sys))
        let turns = (story["turns"] as? [[String: Any]]) ?? []
        let contextLines = turns.suffix(3).map { String(turnToText($0).prefix(700)) }
        if !contextLines.isEmpty {
            msgs.append(("user", "[Story so far, for context only - don't recite it:]\n" + contextLines.joined(separator: "\n---\n")))
            msgs.append(("assistant", "(noted - stay in character in the text)"))
        }
        var recent = ((story["phone"] as? [String: Any])?["messages"] as? [[String: Any]] ?? [])
            .filter { !str($0["text"]).isEmpty }
        if recent.count > 14 { recent = Array(recent.suffix(14)) }
        if let last = recent.last, str(last["from"]) == "me", str(last["text"]) == incoming {
            recent.removeLast()
        }
        for m in recent {
            msgs.append((str(m["from"]) == "them" ? "assistant" : "user", String(str(m["text"]).prefix(300))))
        }
        msgs.append(("user", String(incoming.prefix(300))))
        return msgs
    }

    static func parsePhoneReply(_ content: String, charName: String) -> String {
        var reply = ""
        if let i = content.firstIndex(of: "{"), let j = content.lastIndex(of: "}"), i < j,
           let d = try? JSONSerialization.jsonObject(with: Data(content[i...j].utf8)) as? [String: Any] {
            reply = str(d["reply"])
        } else {
            reply = content
        }
        reply = replace(reply, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        reply = reply.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        if !charName.isEmpty && reply.lowercased().hasPrefix(charName.lowercased() + ":") {
            reply = String(reply.dropFirst(charName.count + 1)).trimmingCharacters(in: .whitespaces)
        }
        return String(reply.prefix(textChars))
    }

    // MARK: - Next-action idea suggestions (server.py api_game_suggest)

    static func ideaMessages(_ story: [String: Any], hint: String = "") -> [(role: String, content: String)] {
        let charName = str(story["character_name"]).isEmpty ? "the character" : str(story["character_name"])
        let playerName = str(story["player_name"]).isEmpty ? "the player" : str(story["player_name"])
        let sys = "You suggest what the player (\(playerName)) could do or say next in an interactive visual novel with \(charName). "
            + "Return 2-4 distinct, concrete, short options (12 words or fewer each), mixing spoken lines and physical actions. "
            + "Match the current scene and tone; do not advance the story or narrate outcomes. Never mention being an AI. "
            + "Reply with ONLY a JSON object: {\"suggestions\": [\"...\"]}"
        let turns = (story["turns"] as? [[String: Any]]) ?? []
        let context = turns.suffix(3).map { String(turnToText($0).prefix(900)) }.joined(separator: "\n---\n")
        var user = "Story so far:\n" + context
        let h = String(replace(hint, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        if !h.isEmpty { user += "\n\nPlayer is typing / considering: " + h }
        user += "\nGive 3 brief next-action suggestions."
        var msgs: [(role: String, content: String)] = []
        msgs.append((role: "system", content: sys))
        msgs.append((role: "user", content: user))
        return msgs
    }

    static func sanitizeSuggestions(_ raw: Any?) -> [String] {
        guard let arr = raw as? [Any] else { return [] }
        var out: [String] = []
        for item in arr {
            var tx = replace(str(item), pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            tx = tx.trimmingCharacters(in: CharacterSet(charactersIn: "\"-*\u{2022} '"))
            tx = String(tx.prefix(80))
            if !tx.isEmpty && !out.contains(tx) { out.append(tx) }
            if out.count >= 4 { break }
        }
        return out
    }

    static func parseIdeas(_ content: String) -> [String] {
        if let i = content.firstIndex(of: "{"), let j = content.lastIndex(of: "}"), i < j,
           let d = try? JSONSerialization.jsonObject(with: Data(content[i...j].utf8)) as? [String: Any],
           let arr = d["suggestions"] {
            return sanitizeSuggestions(arr)
        }
        if let arr = try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [Any] {
            return sanitizeSuggestions(arr)
        }
        return []
    }

    // MARK: - Same-scene detection (server.py _same_scene, compact port)

    // Port of server.py `_SCENE_STOP` / `_SCENE_TIME_CANON` / `_SCENE_SIDE_CANON` / `_SCENE_FLAVOR`.
    private static let sceneStopwords: Set<String> = [
        "the", "a", "an", "of", "at", "in", "on", "to", "and", "with", "by", "near", "from", "for",
        "into", "onto", "over", "under", "here", "there", "this", "that", "its", "his", "her", "their",
    ]
    private static let sceneTimeCanon: [String: String] = [
        "night": "night", "nighttime": "night", "midnight": "night", "evening": "night", "dusk": "night",
        "twilight": "night", "sunset": "night",
        "day": "day", "daytime": "day", "morning": "day", "afternoon": "day", "noon": "day",
        "sunrise": "day", "dawn": "day",
    ]
    private static let sceneSideCanon: [String: String] = [
        "interior": "interior", "inside": "interior", "indoor": "interior", "indoors": "interior",
        "exterior": "exterior", "outside": "exterior", "outdoor": "exterior", "outdoors": "exterior",
    ]
    private static let sceneFlavor: Set<String> = [
        "interior", "exterior", "inside", "outside", "indoor", "indoors", "outdoor", "outdoors",
        "room", "chamber", "area", "space", "spot", "place", "scene", "setting", "view",
        "entrance", "entry", "exit", "door", "doorway", "doorstep", "threshold", "hallway", "corridor",
        "passage", "landing", "foyer", "lobby",
        "night", "day", "morning", "afternoon", "evening", "dusk", "dawn", "noon", "midnight", "sunset",
        "sunrise", "nighttime", "daytime", "twilight", "late", "early", "now", "today", "tonight",
        "still", "again", "open", "closed",
    ]

    private static func sceneTokens(_ values: [String]) -> [String] {
        var out: [String] = []
        for v in values {
            let parts = v.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            for t in parts {
                if t.count > 3 && t.hasSuffix("s") && !t.hasSuffix("ss") { out.append(String(t.dropLast())) }
                else { out.append(t) }
            }
        }
        return out
    }

    private static func sceneCore(_ text: String?) -> Set<String> {
        guard let text, !text.isEmpty else { return [] }
        let norm = sceneTokens([text])
        let core = norm.filter { !sceneStopwords.contains($0) && !sceneFlavor.contains($0) }
        if !core.isEmpty { return Set(core) }
        return Set(norm.filter { !sceneStopwords.contains($0) })
    }

    private static func sceneNorm(_ text: String?) -> String {
        guard let text else { return "" }
        let norm = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return norm.joined(separator: " ")
    }

    private static func sceneFlags(_ values: [String]) -> (Set<String>, Set<String>) {
        var times = Set<String>(); var sides = Set<String>()
        for v in values {
            for t in v.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted) where !t.isEmpty {
                if let c = sceneTimeCanon[t] { times.insert(c) }
                if let c = sceneSideCanon[t] { sides.insert(c) }
            }
        }
        return (times, sides)
    }

    private static func realSceneRecipe(sceneName: String, bgPrompt: String) -> Bool {
        let p = replace(bgPrompt, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        let words = p.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        if words.count < 8 { return false }
        let pn = sceneNorm(p), sn = sceneNorm(sceneName)
        if !pn.isEmpty && !sn.isEmpty && pn == sn { return false }
        return true
    }

    private static func sameScene(_ prev: [String: Any], tag: String, name: String) -> Bool {
        let prevTag = str(prev["scene_tag"])
        let prevName = str(prev["scene_name"])
        if !tag.isEmpty, !prevTag.isEmpty, tag == prevTag { return true }
        // A real time-of-day flip (day <-> night) or step inside/outside is a new background even
        // when the place name is the same.
        let (pt, ps) = sceneFlags([prevTag, prevName])
        let (nt, ns) = sceneFlags([tag, name])
        if !pt.isEmpty && !nt.isEmpty && pt.isDisjoint(with: nt) { return false }
        if !ps.isEmpty && !ns.isEmpty && ps.isDisjoint(with: ns) { return false }
        let pn = sceneNorm(prevName), nn = sceneNorm(name)
        if !pn.isEmpty && !nn.isEmpty && pn == nn { return true }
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
}
