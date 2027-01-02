import Foundation

/// Codable models mirroring the PC's Story Studio draft (server.py / static/studio.js).
/// Stored as JSON in UserDefaults under `lantern.draft.studio`; every key uses snake_case on the wire.

struct StudioOutfit: Codable, Identifiable, Equatable {
    var id: String = StudioID.make()
    var name: String = ""
    var description: String = ""
    var image: String = ""

    init(id: String = StudioID.make(), name: String = "", description: String = "", image: String = "") {
        self.id = id; self.name = name; self.description = description; self.image = image
    }

    private enum CodingKeys: String, CodingKey { case id, name, description, image }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? StudioID.make()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
    }
}

struct StudioCharacter: Codable, Identifiable, Equatable {
    var id: String = StudioID.make()
    var name: String = ""
    var short: String = ""
    var description: String = ""
    var look: String = ""
    var pronouns: String = ""
    var image: String = ""
    var outfits: [StudioOutfit] = [StudioOutfit(name: "Default outfit")]
    var expressions: [String: String] = [:]

    init(id: String = StudioID.make(), name: String = "", short: String = "", description: String = "",
         look: String = "", pronouns: String = "", image: String = "",
         outfits: [StudioOutfit] = [StudioOutfit(name: "Default outfit")], expressions: [String: String] = [:]) {
        self.id = id; self.name = name; self.short = short; self.description = description
        self.look = look; self.pronouns = pronouns; self.image = image
        self.outfits = outfits; self.expressions = expressions
    }

    static func blank(isPlayer: Bool = false, pronoun: String = "") -> StudioCharacter {
        var c = StudioCharacter()
        c.pronouns = isPlayer ? pronoun : ""
        return c
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, short, description, look, pronouns, image, outfits, expressions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? StudioID.make()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        short = try c.decodeIfPresent(String.self, forKey: .short) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        look = try c.decodeIfPresent(String.self, forKey: .look) ?? ""
        pronouns = try c.decodeIfPresent(String.self, forKey: .pronouns) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
        let os = try c.decodeIfPresent([StudioOutfit].self, forKey: .outfits) ?? []
        outfits = os.isEmpty ? [StudioOutfit(name: "Default outfit")] : os
        expressions = try c.decodeIfPresent([String: String].self, forKey: .expressions) ?? [:]
    }

    var primaryImage: String {
        if !image.isEmpty { return image }
        return outfits.first?.image ?? ""
    }
}

struct StudioBackground: Codable, Identifiable, Equatable {
    var id: String = StudioID.make()
    var name: String = ""
    var description: String = ""
    var image: String = ""

    init(id: String = StudioID.make(), name: String = "", description: String = "", image: String = "") {
        self.id = id; self.name = name; self.description = description; self.image = image
    }

    private enum CodingKeys: String, CodingKey { case id, name, description, image }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? StudioID.make()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        image = try c.decodeIfPresent(String.self, forKey: .image) ?? ""
    }
}

struct StudioChoice: Codable, Equatable {
    var text: String = ""
    var useDice: Bool = false

    init(text: String = "", useDice: Bool = false) {
        self.text = text; self.useDice = useDice
    }

    private enum CodingKeys: String, CodingKey { case text, useDice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        useDice = try c.decodeIfPresent(Bool.self, forKey: .useDice) ?? false
    }
}

struct StudioPlaySettings: Codable, Equatable {
    var shareLan: Bool = false
    var inputMode: String = ""
    var inputAssist: Bool = false
    var diceEvent: Bool = false
    var messages: Bool = false
    var ending: Bool = false
    var dreams: Bool = false
    var diary: Bool = false
    var tierList: Bool = false
    var relationships: Bool = false
    var liveChat: Bool = false
    var socialFeed: Bool = false
    var stickers: Bool = false
    var eventCuts: Bool = false
    var phonePeek: Bool = false
    var anonymousBoard: Bool = false
    var statusWindow: Bool = false
    var calendarTime: Bool = false
    var quests: Bool = false
    var timedResponses: Bool = false
    var suddenEvents: Bool = false
    var characterDisplay: String = ""
    var characterSize: Int = 50

    init() {}

    private enum CodingKeys: String, CodingKey {
        case shareLan, inputMode, inputAssist, diceEvent, messages, ending, dreams, diary, tierList,
             relationships, liveChat, socialFeed, stickers, eventCuts, phonePeek, anonymousBoard,
             statusWindow, calendarTime, quests, timedResponses, suddenEvents, characterDisplay, characterSize
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        shareLan = try c.decodeIfPresent(Bool.self, forKey: .shareLan) ?? false
        inputMode = try c.decodeIfPresent(String.self, forKey: .inputMode) ?? ""
        inputAssist = try c.decodeIfPresent(Bool.self, forKey: .inputAssist) ?? false
        diceEvent = try c.decodeIfPresent(Bool.self, forKey: .diceEvent) ?? false
        messages = try c.decodeIfPresent(Bool.self, forKey: .messages) ?? false
        ending = try c.decodeIfPresent(Bool.self, forKey: .ending) ?? false
        dreams = try c.decodeIfPresent(Bool.self, forKey: .dreams) ?? false
        diary = try c.decodeIfPresent(Bool.self, forKey: .diary) ?? false
        tierList = try c.decodeIfPresent(Bool.self, forKey: .tierList) ?? false
        relationships = try c.decodeIfPresent(Bool.self, forKey: .relationships) ?? false
        liveChat = try c.decodeIfPresent(Bool.self, forKey: .liveChat) ?? false
        socialFeed = try c.decodeIfPresent(Bool.self, forKey: .socialFeed) ?? false
        stickers = try c.decodeIfPresent(Bool.self, forKey: .stickers) ?? false
        eventCuts = try c.decodeIfPresent(Bool.self, forKey: .eventCuts) ?? false
        phonePeek = try c.decodeIfPresent(Bool.self, forKey: .phonePeek) ?? false
        anonymousBoard = try c.decodeIfPresent(Bool.self, forKey: .anonymousBoard) ?? false
        statusWindow = try c.decodeIfPresent(Bool.self, forKey: .statusWindow) ?? false
        calendarTime = try c.decodeIfPresent(Bool.self, forKey: .calendarTime) ?? false
        quests = try c.decodeIfPresent(Bool.self, forKey: .quests) ?? false
        timedResponses = try c.decodeIfPresent(Bool.self, forKey: .timedResponses) ?? false
        suddenEvents = try c.decodeIfPresent(Bool.self, forKey: .suddenEvents) ?? false
        characterDisplay = try c.decodeIfPresent(String.self, forKey: .characterDisplay) ?? ""
        characterSize = try c.decodeIfPresent(Int.self, forKey: .characterSize) ?? 50
    }
}

struct StudioRoleplayStyle: Codable, Equatable {
    var pov: String = "second"
    var tense: String = "present"
    var length: String = "auto"
    var emphasis: String = "balanced"
    var pacing: String = "normal"
    var difficulty: String = "normal"
    var genre: String = ""
    var voice: String = ""

    init(pov: String = "second", tense: String = "present", length: String = "auto", emphasis: String = "balanced",
         pacing: String = "normal", difficulty: String = "normal", genre: String = "", voice: String = "") {
        self.pov = pov; self.tense = tense; self.length = length; self.emphasis = emphasis
        self.pacing = pacing; self.difficulty = difficulty; self.genre = genre; self.voice = voice
    }

    private enum CodingKeys: String, CodingKey { case pov, tense, length, emphasis, pacing, difficulty, genre, voice }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pov = try c.decodeIfPresent(String.self, forKey: .pov) ?? "second"
        tense = try c.decodeIfPresent(String.self, forKey: .tense) ?? "present"
        length = try c.decodeIfPresent(String.self, forKey: .length) ?? "auto"
        emphasis = try c.decodeIfPresent(String.self, forKey: .emphasis) ?? "balanced"
        pacing = try c.decodeIfPresent(String.self, forKey: .pacing) ?? "normal"
        difficulty = try c.decodeIfPresent(String.self, forKey: .difficulty) ?? "normal"
        genre = try c.decodeIfPresent(String.self, forKey: .genre) ?? ""
        voice = try c.decodeIfPresent(String.self, forKey: .voice) ?? ""
    }
}

struct StudioDraft: Codable, Equatable {
    var version: Int = 2
    var writingMethod: String = "new"
    var worldSetting: String = ""
    var additionalSettings: String = ""
    var sourcebookId: String = ""
    var sourcebookTitle: String = ""
    var sourcebookPremise: String = ""
    var characters: [StudioCharacter] = []
    var playerCharacters: [StudioCharacter] = []
    var backgrounds: [StudioBackground] = []
    var introTurns: [String] = []
    var introBackgrounds: [Int] = []
    var introCharPos: Int = 1
    var choices: [StudioChoice] = []
    var introTitle: String = ""
    var title: String = ""
    var oneLineIntro: String = ""
    var detailedIntro: String = ""
    var description: String = ""
    var hashtags: [String] = []
    var opening: String = ""
    var coverImage: String = ""
    var style: String = ""
    var tone: String = ""
    var model: String = ""
    var playSettings: StudioPlaySettings = StudioPlaySettings()
    var roleplayStyle: StudioRoleplayStyle = StudioRoleplayStyle()
    var seededProfile: Bool = false

    init() {}

    private enum CodingKeys: String, CodingKey {
        case version, writingMethod, worldSetting, additionalSettings, sourcebookId, sourcebookTitle, sourcebookPremise
        case characters, playerCharacters, backgrounds, introTurns, introBackgrounds, introCharPos, choices, introTitle, title
        case oneLineIntro, detailedIntro, description, hashtags, opening, coverImage, style, tone, model
        case playSettings, roleplayStyle, seededProfile
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 2
        writingMethod = try c.decodeIfPresent(String.self, forKey: .writingMethod) ?? "new"
        worldSetting = try c.decodeIfPresent(String.self, forKey: .worldSetting) ?? ""
        additionalSettings = try c.decodeIfPresent(String.self, forKey: .additionalSettings) ?? ""
        sourcebookId = try c.decodeIfPresent(String.self, forKey: .sourcebookId) ?? ""
        sourcebookTitle = try c.decodeIfPresent(String.self, forKey: .sourcebookTitle) ?? ""
        sourcebookPremise = try c.decodeIfPresent(String.self, forKey: .sourcebookPremise) ?? ""
        characters = try c.decodeIfPresent([StudioCharacter].self, forKey: .characters) ?? []
        playerCharacters = try c.decodeIfPresent([StudioCharacter].self, forKey: .playerCharacters) ?? []
        backgrounds = try c.decodeIfPresent([StudioBackground].self, forKey: .backgrounds) ?? []
        introTurns = try c.decodeIfPresent([String].self, forKey: .introTurns) ?? []
        introBackgrounds = (try c.decodeIfPresent([Int].self, forKey: .introBackgrounds) ?? []).prefix(50).map { $0 < 0 ? -1 : $0 }
        introCharPos = max(0, (try c.decodeIfPresent(Int.self, forKey: .introCharPos)) ?? 1)
        choices = try c.decodeIfPresent([StudioChoice].self, forKey: .choices) ?? []
        introTitle = try c.decodeIfPresent(String.self, forKey: .introTitle) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        oneLineIntro = try c.decodeIfPresent(String.self, forKey: .oneLineIntro) ?? ""
        detailedIntro = try c.decodeIfPresent(String.self, forKey: .detailedIntro) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        hashtags = try c.decodeIfPresent([String].self, forKey: .hashtags) ?? []
        opening = try c.decodeIfPresent(String.self, forKey: .opening) ?? ""
        coverImage = try c.decodeIfPresent(String.self, forKey: .coverImage) ?? ""
        style = try c.decodeIfPresent(String.self, forKey: .style) ?? ""
        tone = try c.decodeIfPresent(String.self, forKey: .tone) ?? ""
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? ""
        playSettings = try c.decodeIfPresent(StudioPlaySettings.self, forKey: .playSettings) ?? StudioPlaySettings()
        roleplayStyle = try c.decodeIfPresent(StudioRoleplayStyle.self, forKey: .roleplayStyle) ?? StudioRoleplayStyle()
        seededProfile = try c.decodeIfPresent(Bool.self, forKey: .seededProfile) ?? false
    }

    var lead: StudioCharacter? { characters.first }
    var player: StudioCharacter? { playerCharacters.first }

    var effectiveWorld: String {
        if writingMethod == "sourcebook" {
            return [sourcebookPremise, additionalSettings]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .joined(separator: "\n\n")
        }
        return worldSetting.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasContent: Bool {
        if writingMethod != "new" { return true }
        let text = [title, oneLineIntro, detailedIntro, description, opening, coverImage,
                    worldSetting, additionalSettings, sourcebookId, sourcebookTitle, sourcebookPremise, tone, model]
        if text.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return true }
        if !characters.isEmpty || !playerCharacters.isEmpty || !backgrounds.isEmpty || !introTurns.isEmpty
            || !introBackgrounds.isEmpty || !choices.isEmpty || !hashtags.isEmpty { return true }
        if playSettings != StudioPlaySettings() { return true }
        if roleplayStyle != StudioRoleplayStyle() { return true }
        return false
    }

    func checklist() -> [String: Bool] {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        let worldOk = effectiveWorld.count >= 8
        let charsOk = characters.contains { !clean($0.name).isEmpty }
        let playersOk = playerCharacters.contains { !clean($0.name).isEmpty }
        let bgOk = backgrounds.contains { !(clean($0.name).isEmpty && clean($0.description).isEmpty && $0.image.isEmpty) }
        let introOk = introTurns.contains { !clean($0).isEmpty }
        let choicesOk = choices.filter { !clean($0.text).isEmpty }.count >= 2
        let aboutOk = !clean(title).isEmpty && !clean(oneLineIntro).isEmpty && !clean(detailedIntro).isEmpty
        let coverOk = !clean(title).isEmpty && !coverImage.isEmpty
        let settingsOk = !playSettings.inputMode.isEmpty && !playSettings.characterDisplay.isEmpty
        return [
            "world": worldOk, "characters": charsOk, "players": playersOk, "bg": bgOk,
            "intro": introOk, "choices": choicesOk, "about": aboutOk, "cover": coverOk, "settings": settingsOk,
        ]
    }

    var coreValid: Bool {
        let c = checklist()
        return (c["world"] ?? false) && (c["characters"] ?? false) && (c["players"] ?? false)
            && (c["bg"] ?? false) && (c["intro"] ?? false) && (c["choices"] ?? false) && (c["settings"] ?? false)
    }

    var introCharCount: Int { introTurns.reduce(0) { $0 + $1.count } }

    /// Dictionary for StoryLogic.makeCustomStory(studio:) / PC payloads.
    func wireDictionary() -> [String: Any] {
        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        guard let data = try? enc.encode(self),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var out = obj
        // Server/PC custom-story shape expects world_setting + additional_settings; sourcebook text
        // lives in sourcebookPremise, so expose it as world_setting when that mode is selected.
        if writingMethod == "sourcebook" {
            out["world_setting"] = sourcebookPremise
            out["additional_settings"] = additionalSettings
        }
        if let chars = out["characters"] as? [[String: Any]] {
            out["characters"] = chars.map { c in
                var m = c
                if m["outfits"] == nil { m["outfits"] = [[String: Any]]() }
                return m
            }
        }
        return out
    }
}

extension StudioDraft {
    /// Build a Story Studio draft from an existing custom story (PC story dict or iOS story file).
    static func fromStory(_ story: [String: Any]) -> StudioDraft {
        func clip(_ v: Any?, _ n: Int) -> String {
            String(StoryLogic.str(v).trimmingCharacters(in: .whitespacesAndNewlines).prefix(n))
        }
        var d = StudioDraft()
        d.writingMethod = "new"
        d.worldSetting = clip(story["world_setting"], 8000)
        if d.worldSetting.isEmpty { d.worldSetting = clip(story["premise"], 8000) }
        d.additionalSettings = clip(story["additional_settings"], 8000)
        d.sourcebookId = clip(story["sourcebook_id"], 64)

        func mapChar(_ raw: [String: Any]) -> StudioCharacter? {
            let name = clip(raw["name"], 40)
            if name.isEmpty { return nil }
            var c = StudioCharacter()
            let rawID = clip(raw["id"], 24)
            if !rawID.isEmpty { c.id = rawID }
            c.name = name
            c.short = clip(raw["short"], 80)
            c.description = clip(raw["description"], 1000)
            c.look = clip(raw["look"], 300)
            c.pronouns = clip(raw["pronouns"], 20)
            c.image = clip(raw["image"], 500)
            var outfits: [StudioOutfit] = []
            if let rawOutfits = raw["outfits"] as? [[String: Any]] {
                for o in rawOutfits.prefix(10) {
                    var oid = clip(o["id"], 24)
                    if oid.isEmpty { oid = StudioID.make() }
                    outfits.append(StudioOutfit(id: oid, name: clip(o["name"], 20),
                                                description: clip(o["description"], 60), image: clip(o["image"], 500)))
                }
            }
            if outfits.isEmpty { outfits = [StudioOutfit(name: "Default outfit")] }
            if !c.image.isEmpty && outfits[0].image.isEmpty { outfits[0].image = c.image }
            if c.image.isEmpty && !outfits[0].image.isEmpty { c.image = outfits[0].image }
            c.outfits = outfits
            if let exprs = raw["expressions"] as? [String: Any] {
                var out: [String: String] = [:]
                for item in StudioExpression.all {
                    let ref = clip(exprs[item.key], 500)
                    if !ref.isEmpty { out[item.key] = ref }
                }
                c.expressions = out
            }
            return c
        }

        var chars: [StudioCharacter] = []
        if let rawChars = story["characters"] as? [[String: Any]] {
            chars = rawChars.compactMap { mapChar($0) }
        }
        if chars.isEmpty && (!clip(story["character_name"], 60).isEmpty || !clip(story["character_role"], 600).isEmpty) {
            let name = clip(story["character_name"], 40)
            let lead: [String: Any] = [
                "name": name.isEmpty ? "The Stranger" : name,
                "short": clip(story["character_role"], 80),
                "description": clip(story["character_role"], 1000),
                "look": clip(story["character_look"], 300),
                "image": clip(story["character_image"], 500),
            ]
            if let c = mapChar(lead) { chars = [c] }
        }
        d.characters = Array(chars.prefix(10))

        var players: [StudioCharacter] = []
        if let rawPlayers = story["player_characters"] as? [[String: Any]] {
            players = rawPlayers.compactMap { mapChar($0) }
        }
        if players.isEmpty && (!clip(story["player_name"], 24).isEmpty || !clip(story["player_role"], 2000).isEmpty) {
            let name = clip(story["player_name"], 40)
            let p: [String: Any] = [
                "name": name.isEmpty ? "Traveler" : name,
                "description": clip(story["player_role"], 1000),
                "pronouns": clip(story["player_pronouns"], 20),
            ]
            if let c = mapChar(p) { players = [c] }
        }
        d.playerCharacters = Array(players.prefix(10))

        var bgs: [StudioBackground] = []
        if let rawBgs = story["backgrounds"] as? [[String: Any]] {
            for b in rawBgs.prefix(50) {
                let name = clip(b["name"], 40)
                let desc = clip(b["description"], 300)
                let img = clip(b["image"], 500)
                if name.isEmpty && desc.isEmpty && img.isEmpty { continue }
                var bg = StudioBackground(name: name, description: desc, image: img)
                let bid = clip(b["id"], 24)
                if !bid.isEmpty { bg.id = bid }
                bgs.append(bg)
            }
        }
        if bgs.isEmpty && !clip(story["background_image"], 500).isEmpty {
            bgs = [StudioBackground(name: "Opening scene", description: clip(story["premise"], 300),
                                    image: clip(story["background_image"], 500))]
        }
        d.backgrounds = bgs

        var turns: [String] = []
        if let rawTurns = story["intro_turns"] as? [Any] {
            for t in rawTurns.prefix(50) {
                let text: String
                if let s = t as? String { text = s }
                else if let obj = t as? [String: Any] { text = StoryLogic.str(obj["text"]) }
                else { text = "" }
                let cleaned = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
                if !cleaned.isEmpty { turns.append(cleaned) }
            }
        }
        if turns.isEmpty, let first = (story["turns"] as? [[String: Any]])?.first {
            let nar = clip(first["narration"], 600)
            let dial = clip(first["dialogue"], 600)
            if !nar.isEmpty { turns.append(nar) }
            if !dial.isEmpty { turns.append(dial) }
        }
        d.introTurns = turns
        if let rawIB = story["intro_backgrounds"] as? [Any] {
            d.introBackgrounds = rawIB.prefix(50).map { raw in
                let n = StoryLogic.intVal(raw) ?? -1
                return n < 0 ? -1 : n
            }
        }
        d.introCharPos = max(0, min(turns.count, StoryLogic.intVal(story["intro_char_pos"]) ?? 1))

        var choices: [StudioChoice] = []
        if let rawChoices = story["choices"] as? [[String: Any]] {
            for c in rawChoices.prefix(4) {
                let t = clip(c["text"], 200)
                if !t.isEmpty { choices.append(StudioChoice(text: t, useDice: StoryLogic.boolVal(c["use_dice"]))) }
            }
        }
        if choices.isEmpty, let first = (story["turns"] as? [[String: Any]])?.first,
           let raw = first["choices"] as? [Any] {
            for c in raw.prefix(4) {
                let t = clip(c, 200)
                if !t.isEmpty { choices.append(StudioChoice(text: t, useDice: false)) }
            }
        }
        d.choices = choices
        d.introTitle = clip(story["intro_title"], 40)
        d.title = clip(story["title"], 40)
        let one = clip(story["one_line_intro"], 80)
        d.oneLineIntro = one.isEmpty ? clip(story["description"], 80) : one
        d.description = clip(story["description"], 240)
        if d.description.isEmpty { d.description = d.oneLineIntro }
        d.detailedIntro = clip(story["detailed_intro"], 1000)
        d.hashtags = ((story["hashtags"] as? [Any]) ?? []).prefix(10).map { clip($0, 24) }.filter { !$0.isEmpty }
        d.opening = clip(story["opening_brief"], 600)
        d.coverImage = clip(story["cover_image"], 500)
        d.style = clip(story["art_style_id"], 80)
        d.tone = clip(story["tone"], 80)
        d.model = StoryLogic.boolVal(story["model_auto"]) ? "" : clip(story["model"], 120)
        if let rawPS = story["play_settings"] as? [String: Any],
           let data = try? JSONSerialization.data(withJSONObject: rawPS) {
            let dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
            if let ps = try? dec.decode(StudioPlaySettings.self, from: data) {
                d.playSettings = ps
            }
        } else if let features = story["features"] as? [String: Any] {
            d.playSettings.diceEvent = StoryLogic.boolVal(features["dice"])
            d.playSettings.messages = StoryLogic.boolVal(features["phone"])
            d.playSettings.statusWindow = StoryLogic.boolVal(features["status"])
        }
        if let rawRP = (story["roleplay_style"] as? [String: Any]) ?? (story["roleplayStyle"] as? [String: Any]),
           let data = try? JSONSerialization.data(withJSONObject: rawRP) {
            let dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
            if let rp = try? dec.decode(StudioRoleplayStyle.self, from: data) {
                d.roleplayStyle = rp
            }
        }
        d.seededProfile = false
        return d
    }
}

enum StudioID {
    static func make() -> String {
        String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(12))
    }
}

enum StudioTone {
    static let options: [(v: String, label: String)] = [
        ("", "Auto \u{2014} fit the setting"),
        ("Whimsical and warm", "Whimsical & warm"),
        ("Dark, tense and dangerous", "Dark & tense"),
        ("Romantic and yearning", "Romantic & yearning"),
        ("Mysterious and uncanny", "Mysterious & uncanny"),
        ("Action-packed and fast", "Action-packed"),
        ("Cozy and comforting", "Cozy & comforting"),
        ("Melancholy and bittersweet", "Melancholy & bittersweet"),
    ]
}

enum StudioExpression {
    static let all: [(key: String, label: String, phrase: String)] = [
        ("joy", "Joy", "joyful"),
        ("sadness", "Sadness", "sad"),
        ("anger", "Anger", "angry"),
        ("concern", "Concern", "worried and concerned"),
        ("surprise", "Surprise", "surprised"),
        ("questioning", "Questioning", "curious and questioning"),
    ]
}

struct StudioSourcebook: Identifiable, Equatable {
    let id: String
    let title: String
    let premise: String
    let characterName: String
    let characterRole: String
    let characterLook: String
}

enum StudioSourcebooks {
    static let builtIn: [StudioSourcebook] = [
        StudioSourcebook(id: "lantern-emberfall", title: "Emberfall Kingdom",
            premise: "A once-proud mountain kingdom where lantern-lit towns cling to cliffs above a sea of mist. Magic is drawn from emberstones that warm homes, power wards and remember old oaths. The royal court is fragile, old roads are dangerous, and every traveler carries a story worth trading.",
            characterName: "Mira Vell", characterRole: "a sharp-eyed ember warden who guards the cliffside gate and hides a forbidden map",
            characterLook: "braided auburn hair, soot-dark coat, warm amber lantern"),
        StudioSourcebook(id: "lantern-novaharbor", title: "Nova Harbor Station",
            premise: "A floating harbor city tethered to the last quiet stretch of ocean on a changing planet. Hex-domed markets, tram lines and repair docks hum under aurora skies. Water is rationed, knowledge is currency, and the station council is about to vote on opening the sealed lower decks.",
            characterName: "Juno Kade", characterRole: "a resourceful salvage pilot with a faulty navigation core and a talent for finding trouble",
            characterLook: "short silver hair, patched flight jacket, copper goggles"),
        StudioSourcebook(id: "lantern-lanternbay", title: "Lantern Bay",
            premise: "A coastal town of narrow streets, glass workshops and a lighthouse that still burns whale oil. Every autumn the fog rolls in for three weeks and the town keeps its secrets close. Bookshops, tea rooms and old dockside warehouses make ideal places for a mystery to begin.",
            characterName: "Elias Quill", characterRole: "a quiet bookbinder who notices every detail and keeps a locked drawer of unsent letters",
            characterLook: "tousled dark hair, ink-stained waistcoat, round spectacles"),
        StudioSourcebook(id: "lantern-wildcourt", title: "The Wild Court",
            premise: "A hidden court of forest spirits, wandering knights and moon-marked royalty holds its midsummer revel beneath ancient trees. Bargains have weight here and every guest wears a mask. The border between the human world and the court is thinning, and old promises are coming due.",
            characterName: "Rowan Thorne", characterRole: "an exiled court knight who owes a dangerous favor and cannot lie outright",
            characterLook: "long dark hair, ivy-woven cloak, silver antler pin"),
    ]

    static func all(presets: [[String: Any]]) -> [StudioSourcebook] {
        var out = builtIn
        var seen = Set(out.map { $0.id })
        for p in presets {
            let pid = StoryLogic.str(p["id"])
            if pid.isEmpty || seen.contains(pid) { continue }
            seen.insert(pid)
            let ch = p["character"] as? [String: Any] ?? [:]
            out.append(StudioSourcebook(
                id: pid, title: StoryLogic.str(p["title"]),
                premise: StoryLogic.str(p["premise"]),
                characterName: StoryLogic.str(ch["name"]),
                characterRole: StoryLogic.str(ch["role"]),
                characterLook: StoryLogic.str(ch["look"])))
        }
        return out
    }
}

enum StudioStore {
    static let key = "lantern.draft.studio"

    static func load() -> StudioDraft {
        let d = UserDefaults.standard
        if let raw = d.string(forKey: key), let data = raw.data(using: .utf8) {
            let dec = JSONDecoder()
            dec.keyDecodingStrategy = .convertFromSnakeCase
            if let draft = try? dec.decode(StudioDraft.self, from: data) { return draft }
        }
        return migrateLegacy()
    }

    static func save(_ draft: StudioDraft) {
        let enc = JSONEncoder()
        enc.keyEncodingStrategy = .convertToSnakeCase
        if let data = try? enc.encode(draft), let raw = String(data: data, encoding: .utf8) {
            let d = UserDefaults.standard
            d.set(raw, forKey: key)
            // The new draft is stored under `key`; drop any leftover legacy per-field draft keys
            // so they cannot keep the Create page showing a draft after the user clears it.
            for oldKey in d.dictionaryRepresentation().keys where oldKey.hasPrefix("lantern.draft.") && oldKey != key {
                d.removeObject(forKey: oldKey)
            }
            StudioDraftSync.noteLocalChange()
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
        StudioDraftSync.noteLocalDelete()
    }

    /// One-time migration of the old single-card Lantern draft (AppStorage keys).
    private static func migrateLegacy() -> StudioDraft {
        let d = UserDefaults.standard
        func s(_ k: String) -> String { d.string(forKey: "lantern.draft." + k) ?? "" }
        var draft = StudioDraft()
        let title = s("title"), desc = s("desc"), setting = s("setting"), opening = s("opening")
        let charName = s("charName"), charRole = s("charRole"), charLook = s("charLook")
        let playerName = s("playerName"), playerRole = s("playerRole")
        if title.isEmpty && desc.isEmpty && setting.isEmpty && charName.isEmpty && playerName.isEmpty {
            return draft
        }
        draft.title = String(title.prefix(40))
        draft.description = String(desc.prefix(240))
        draft.oneLineIntro = String(desc.prefix(80))
        draft.detailedIntro = String(desc.prefix(1000))
        draft.worldSetting = setting
        draft.opening = opening
        draft.style = s("style")
        draft.tone = s("tone")
        if !charName.isEmpty {
            var c = StudioCharacter.blank()
            c.name = String(charName.prefix(40)); c.short = String(charRole.prefix(80))
            c.description = String(charRole.prefix(1000)); c.look = String(charLook.prefix(300))
            c.image = s("char"); c.outfits[0].image = c.image
            draft.characters = [c]
        }
        if !playerName.isEmpty {
            var p = StudioCharacter.blank(isPlayer: true, pronoun: s("playerPronouns"))
            p.name = String(playerName.prefix(40)); p.description = String(playerRole.prefix(1000))
            draft.playerCharacters = [p]
        }
        let bg = s("bg")
        if !bg.isEmpty {
            draft.backgrounds = [StudioBackground(name: "Opening scene", description: String(setting.prefix(300)), image: bg)]
        }
        draft.coverImage = s("cover")
        draft.playSettings.diceEvent = d.bool(forKey: "lantern.draft.dice")
        draft.playSettings.messages = d.bool(forKey: "lantern.draft.phone")
        draft.playSettings.statusWindow = d.bool(forKey: "lantern.draft.status")
        draft.roleplayStyle = StudioRoleplayStyle(
            pov: s("rpPov").isEmpty ? "second" : s("rpPov"),
            tense: s("rpTense").isEmpty ? "present" : s("rpTense"),
            length: s("rpLength").isEmpty ? "auto" : s("rpLength"),
            emphasis: s("rpEmphasis").isEmpty ? "balanced" : s("rpEmphasis"),
            pacing: s("rpPacing").isEmpty ? "normal" : s("rpPacing"),
            difficulty: s("rpDifficulty").isEmpty ? "normal" : s("rpDifficulty"),
            genre: s("rpGenre"), voice: s("rpVoice"))
        draft.seededProfile = true
        return draft
    }
}

extension Notification.Name {
    static let lanternDraftSynced = Notification.Name("lanternDraftSynced")
}

/// Sync bookkeeping for the Story Studio draft shared with the PC (last-write-wins by ms timestamp).
/// Keys use a separate `lantern.studiosync.*` prefix so legacy `lantern.draft.*` cleanup never wipes them.
enum StudioDraftSync {
    static let updatedKey = "lantern.studiosync.updated"
    static let syncedKey = "lantern.studiosync.synced"
    static let deletedKey = "lantern.studiosync.deleted"

    static func nowMs() -> Double { Date().timeIntervalSince1970 * 1000.0 }

    /// A local edit: stamp it so it wins over an older copy on the PC / Windows.
    static func noteLocalChange() {
        let d = UserDefaults.standard
        let prev = d.double(forKey: updatedKey)
        d.set(max(nowMs(), prev + 1), forKey: updatedKey)
        d.set(false, forKey: deletedKey)
    }

    /// Local clear/reset: record a tombstone so the other device clears its copy too.
    static func noteLocalDelete() {
        let d = UserDefaults.standard
        let prev = d.double(forKey: updatedKey)
        d.set(max(nowMs(), prev + 1), forKey: updatedKey)
        d.set(true, forKey: deletedKey)
    }

    static func rawDraftJSON() -> String? { UserDefaults.standard.string(forKey: StudioStore.key) }

    static func localHasContent() -> Bool {
        guard let raw = rawDraftJSON(), let data = raw.data(using: .utf8) else { return false }
        let dec = JSONDecoder()
        dec.keyDecodingStrategy = .convertFromSnakeCase
        if let draft = try? dec.decode(StudioDraft.self, from: data) { return draft.hasContent }
        return false
    }
}
