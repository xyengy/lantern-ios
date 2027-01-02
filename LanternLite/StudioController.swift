import SwiftUI
import PhotosUI
import UIKit

enum StudioTab: String, CaseIterable, Identifiable {
    case content = "Content"
    case intro = "Intro"
    case about = "About"
    case settings = "Play settings"
    var id: String { rawValue }
}

enum StudioCharKind: String {
    case characters
    case playerCharacters = "player_characters"
}

struct StudioCharEditor: Identifiable {
    let id = UUID()
    var kind: StudioCharKind
    var index: Int
    var data: StudioCharacter
    var outfitIdx: Int = 0
    var exprUploadKey: String? = nil
    var baseline: StudioCharacter = StudioCharacter()
}

struct StudioBgEditor: Identifiable {
    let id = UUID()
    var index: Int
    var data: StudioBackground
    var baseline: StudioBackground = StudioBackground()
}

struct StudioIntroEditor: Identifiable {
    let id = UUID()
    var turns: [String]
    var kinds: [String]
    var speakers: [String]
    var exprs: [String]
    var bgs: [Int]
    var charPos: Int
    var previewIdx: Int
}

enum StudioPhotoTarget: Equatable {
    case cover
    case background
    case character
    case expression(String)
}

enum StudioError: LocalizedError {
    case message(String)
    var errorDescription: String? {
        switch self { case .message(let m): return m }
    }
}

@MainActor
final class StudioController: ObservableObject {
    @Published var draft: StudioDraft {
        didSet {
            guard !suppressSave, editingStoryID == nil else { return }
            StudioStore.save(draft)
            library.scheduleDraftPush()
            savedPulse += 1
        }
    }
    @Published var tab: StudioTab = .content
    @Published var draggingSlider = false
    @Published var busy: Set<String> = []
    @Published var busyNote: String = ""
    @Published var flash: String?
    @Published var charEditor: StudioCharEditor?
    @Published var bgEditor: StudioBgEditor?
    @Published var introEditor: StudioIntroEditor?
    @Published var introBgCard: Int?
    @Published var showPickNPC = false
    @Published var photoTarget: StudioPhotoTarget?
    @Published var savedPulse = 0

    let library: LibraryStore
    let runner: LlamaRunner
    let editingStoryID: String?
    private let editingBase: [String: Any]?
    var isEditing: Bool { editingStoryID != nil }
    private var suppressSave = false
    private var pendingSyncReload = false

    init(library: LibraryStore, runner: LlamaRunner, editingStory: [String: Any]? = nil) {
        self.library = library
        self.runner = runner
        if let story = editingStory, !StoryLogic.str(story["id"]).isEmpty,
           StoryLogic.str(story["preset_id"]) == "custom" {
            self.editingStoryID = StoryLogic.str(story["id"])
            self.editingBase = story
            self.draft = StudioDraft.fromStory(story)
        } else {
            self.editingStoryID = nil
            self.editingBase = nil
            self.draft = StudioStore.load()
        }
    }

    // MARK: - Small helpers

    func checklist() -> [String: Bool] { draft.checklist() }
    var coreValid: Bool { draft.coreValid }
    func isBusy(_ key: String) -> Bool { busy.contains(key) }
    func setBusy(_ key: String, _ on: Bool) {
        if on { busy.insert(key) } else { busy.remove(key) }
        if busy.isEmpty && pendingSyncReload { reloadDraftFromSync() }
    }
    func show(_ msg: String) {
        flash = msg
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            if self?.flash == msg { self?.flash = nil }
        }
    }

    func go(_ next: StudioTab) {
        withAnimation(.easeInOut(duration: 0.18)) { tab = next }
    }

    func saveNow() {
        guard editingStoryID == nil else { return }
        StudioStore.save(draft)
        library.scheduleDraftPush(delayMs: 0)
    }

    func resetEditingDraft() {
        guard let base = editingBase else { return }
        draft = StudioDraft.fromStory(base)
    }

    func clearAfterCreate() {
        guard editingStoryID == nil else { return }
        suppressSave = true
        StudioStore.clear()
        clearNewStoryDraft()
        draft = StudioDraft()
        suppressSave = false
        library.scheduleDraftPush(delayMs: 0)
    }

    /// A newer draft arrived from the PC / another device: refresh the editor without marking it dirty.
    func reloadDraftFromSync() {
        guard editingStoryID == nil else { return }
        guard busy.isEmpty else { pendingSyncReload = true; return }
        pendingSyncReload = false
        let ud = UserDefaults.standard
        // Never discard edits made here while the remote copy was arriving.
        guard ud.double(forKey: StudioDraftSync.updatedKey) <= ud.double(forKey: StudioDraftSync.syncedKey) else { return }
        suppressSave = true
        draft = StudioStore.load()
        suppressSave = false
    }

    // MARK: - Story block / sourcebook

    func sourcebooks() -> [StudioSourcebook] { StudioSourcebooks.all(presets: library.presets) }

    func loadSourcebook(_ sb: StudioSourcebook?) {
        guard let sb else {
            draft.sourcebookId = ""; draft.sourcebookTitle = ""; draft.sourcebookPremise = ""
            return
        }
        draft.sourcebookId = sb.id
        draft.sourcebookTitle = sb.title
        draft.sourcebookPremise = sb.premise
        if !sb.characterName.isEmpty,
           !draft.characters.contains(where: { $0.name.lowercased() == sb.characterName.lowercased() }),
           draft.characters.count < 10 {
            var c = StudioCharacter.blank()
            c.name = String(sb.characterName.prefix(40))
            c.short = String(sb.characterRole.prefix(80))
            c.description = String(sb.characterRole.prefix(1000))
            c.look = String(sb.characterLook.prefix(300))
            draft.characters.append(c)
        }
        if draft.title.isEmpty { draft.title = String(sb.title.prefix(40)) }
    }

    func styleID() -> String {
        let styles = library.artStyles
        if let hit = styles.first(where: { StoryLogic.str($0["id"]) == draft.style }) { return StoryLogic.str(hit["id"]) }
        return StoryLogic.str(styles.first?["id"])
    }

    func currentStyle() -> [String: Any] {
        if let hit = library.artStyles.first(where: { StoryLogic.str($0["id"]) == draft.style }) { return hit }
        return library.artStyles.first ?? [:]
    }

    // MARK: - Characters

    func openCharEditor(kind: StudioCharKind, index: Int) {
        let list = kind == .characters ? draft.characters : draft.playerCharacters
        let existing = index >= 0 && index < list.count ? list[index] : nil
        var data = existing ?? StudioCharacter.blank(isPlayer: kind == .playerCharacters, pronoun: draft.playerCharacters.isEmpty ? (UserDefaults.standard.string(forKey: "lantern.pronouns") ?? "") : "")
        if data.outfits.isEmpty { data.outfits = [StudioOutfit(name: "Default outfit")] }
        charEditor = StudioCharEditor(kind: kind, index: existing == nil ? -1 : index, data: data, outfitIdx: 0, baseline: data)
    }

    func confirmCharEditor() {
        guard var e = charEditor else { return }
        // Confirm acts as Close when nothing changed: no blank card is created and no save fires.
        guard e.data != e.baseline else { charEditor = nil; return }
        let name = e.data.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { show("Give this character a name first."); return }
        e.data.name = String(name.prefix(40))
        e.data.image = e.data.outfits.first?.image ?? ""
        if e.data.outfits.count > 1 {
            let names = e.data.outfits.map { $0.name.trimmingCharacters(in: .whitespaces).lowercased() }
            if names.contains(where: { $0.isEmpty }) { show("Name each outfit so the AI can tell them apart."); return }
            if Set(names).count != names.count { show("Outfit names must be different."); return }
        }
        let max = e.kind == .characters ? 10 : 10
        if e.kind == .characters {
            if e.index >= 0 && e.index < draft.characters.count { draft.characters[e.index] = e.data }
            else if draft.characters.count < max { draft.characters.append(e.data) }
            else { show("That character list is full."); return }
        } else {
            if e.index >= 0 && e.index < draft.playerCharacters.count { draft.playerCharacters[e.index] = e.data }
            else if draft.playerCharacters.count < max { draft.playerCharacters.append(e.data) }
            else { show("That character list is full."); return }
        }
        charEditor = nil
    }

    func deleteCharacter(kind: StudioCharKind, index: Int) {
        if kind == .characters {
            guard index >= 0 && index < draft.characters.count else { return }
            draft.characters.remove(at: index)
        } else {
            guard index >= 0 && index < draft.playerCharacters.count else { return }
            draft.playerCharacters.remove(at: index)
        }
    }

    var currentOutfit: StudioOutfit? {
        guard let e = charEditor, !e.data.outfits.isEmpty else { return nil }
        let i = max(0, min(e.outfitIdx, e.data.outfits.count - 1))
        return e.data.outfits[i]
    }

    func addOutfit() {
        guard var e = charEditor, e.data.outfits.count < 10 else { return }
        e.data.outfits.append(StudioOutfit())
        e.outfitIdx = e.data.outfits.count - 1
        charEditor = e
    }

    func removeOutfit() {
        guard var e = charEditor, e.data.outfits.count > 1 else { return }
        e.data.outfits.remove(at: min(e.outfitIdx, e.data.outfits.count - 1))
        e.outfitIdx = max(0, e.outfitIdx - 1)
        charEditor = e
    }

    func updateCharInfo(name: String? = nil, short: String? = nil, description: String? = nil, look: String? = nil, pronouns: String? = nil) {
        guard var e = charEditor else { return }
        if let v = name { e.data.name = String(v.prefix(40)) }
        if let v = short { e.data.short = String(v.prefix(80)) }
        if let v = description { e.data.description = String(v.prefix(1000)) }
        if let v = look { e.data.look = String(v.prefix(300)) }
        if let v = pronouns { e.data.pronouns = String(v.prefix(20)) }
        charEditor = e
    }

    func updateOutfit(name: String? = nil, description: String? = nil, image: String? = nil) {
        guard var e = charEditor, !e.data.outfits.isEmpty else { return }
        let i = max(0, min(e.outfitIdx, e.data.outfits.count - 1))
        if let v = name { e.data.outfits[i].name = String(v.prefix(20)) }
        if let v = description { e.data.outfits[i].description = String(v.prefix(60)) }
        if let v = image { e.data.outfits[i].image = v }
        if e.outfitIdx == 0 { e.data.image = e.data.outfits[0].image }
        charEditor = e
    }

    func setExpressionRef(key: String, ref: String) {
        guard var e = charEditor else { return }
        e.data.expressions[key] = ref
        charEditor = e
    }

    func setBackgroundEditorImage(_ ref: String) {
        guard var e = bgEditor else { return }
        e.data.image = ref
        bgEditor = e
    }

    func copyNPCToPlayer(index: Int) {
        guard index >= 0 && index < draft.characters.count, draft.playerCharacters.count < 10 else { return }
        let c = draft.characters[index]
        guard !draft.playerCharacters.contains(where: { $0.name.lowercased() == c.name.lowercased() }) else {
            show("Already a playable character."); return
        }
        var copy = c
        copy.id = StudioID.make()
        draft.playerCharacters.append(copy)
    }

    // MARK: - Backgrounds

    func openBgEditor(index: Int, introCard: Int? = nil) {
        let existing = index >= 0 && index < draft.backgrounds.count ? draft.backgrounds[index] : nil
        let data = existing ?? StudioBackground()
        introBgCard = introCard
        bgEditor = StudioBgEditor(index: existing == nil ? -1 : index, data: data, baseline: data)
    }

    func confirmBgEditor() {
        guard var e = bgEditor else { return }
        // Confirm acts as Close when nothing changed: no blank background is created.
        guard e.data != e.baseline else { introBgCard = nil; bgEditor = nil; return }
        e.data.name = String(e.data.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        e.data.description = String(e.data.description.prefix(300))
        if e.data.name.isEmpty && e.data.description.isEmpty && e.data.image.isEmpty {
            show("Describe or paint this background first."); return
        }
        if e.data.name.trimmingCharacters(in: .whitespaces).isEmpty { e.data.name = "Untitled place" }
        var newIndex: Int? = nil
        if e.index >= 0 && e.index < draft.backgrounds.count { draft.backgrounds[e.index] = e.data }
        else if draft.backgrounds.count < 50 {
            draft.backgrounds.append(e.data)
            newIndex = draft.backgrounds.count - 1
        }
        else { show("Background list is full."); return }
        if let ci = introBgCard, let ni = newIndex, var ie = introEditor, ci >= 0 && ci < ie.bgs.count {
            ie.bgs[ci] = ni
            introEditor = ie
        }
        introBgCard = nil
        bgEditor = nil
    }

    func deleteBackground(index: Int) {
        guard index >= 0 && index < draft.backgrounds.count else { return }
        draft.backgrounds.remove(at: index)
    }

    func updateBg(name: String? = nil, description: String? = nil, image: String? = nil) {
        guard var e = bgEditor else { return }
        if let v = name { e.data.name = String(v.prefix(40)) }
        if let v = description { e.data.description = String(v.prefix(300)) }
        if let v = image { e.data.image = v }
        bgEditor = e
    }

    // MARK: - Intro / choices

    func openIntroEditor() {
        let turns = draft.introTurns
        let bgCount = draft.backgrounds.count
        let saved = draft.introBackgrounds
        let bgs: [Int] = turns.enumerated().map { idx, _ in
            guard bgCount > 0, idx < saved.count else { return -1 }
            let n = saved[idx]
            return (n >= 0 && n < bgCount) ? n : -1
        }
        let c = max(0, min(turns.count, draft.introCharPos))
        introEditor = StudioIntroEditor(
            turns: turns,
            kinds: turns.map { _ in "dialogue" },
            speakers: turns.map { _ in "narrator" },
            exprs: turns.map { _ in "default" },
            bgs: bgs,
            charPos: c,
            previewIdx: 0)
    }

    func confirmIntroEditor() {
        guard let e = introEditor else { return }
        var out: [String] = []
        var keptBgs: [Int] = []
        var total = 0
        let oldCharPos = max(0, min(e.turns.count, e.charPos))
        var keptCharPos = 0
        for i in 0..<e.turns.count {
            let t = String(e.turns[i].trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
            if t.isEmpty { continue }
            if out.count >= 50 { break }
            let room = 3000 - total
            if room <= 0 { break }
            let cut = String(t.prefix(room))
            out.append(cut); total += cut.count
            keptBgs.append(i < e.bgs.count ? e.bgs[i] : -1)
            if i < oldCharPos { keptCharPos += 1 }
        }
        draft.introTurns = out
        draft.introBackgrounds = keptBgs
        draft.introCharPos = keptCharPos
        introEditor = nil
    }

    private func editIntro(_ body: (inout StudioIntroEditor) -> Void) {
        guard var e = introEditor else { return }
        body(&e)
        introEditor = e
    }

    func updateIntroTurn(index: Int, text: String) {
        editIntro { e in
            guard index >= 0 && index < e.turns.count else { return }
            e.turns[index] = String(text.prefix(600))
        }
    }

    func setIntroPreview(index: Int) {
        editIntro { e in
            guard index >= 0 && index < e.turns.count else { return }
            e.previewIdx = index
        }
    }

    func setIntroKind(index: Int, kind: String) {
        editIntro { e in
            guard index >= 0 && index < e.kinds.count else { return }
            e.kinds[index] = kind == "cutscene" ? "cutscene" : "dialogue"
        }
    }

    func setIntroSpeaker(index: Int, value: String) {
        editIntro { e in
            guard index >= 0 && index < e.speakers.count else { return }
            if value == "playable" && index < e.charPos { e.speakers[index] = "narrator"; return }
            e.speakers[index] = value
        }
    }

    func setIntroExpr(index: Int, key: String) {
        editIntro { e in
            guard index >= 0 && index < e.exprs.count else { return }
            e.exprs[index] = key.isEmpty ? "default" : key
        }
    }

    func setIntroBg(index: Int, bgIndex: Int) {
        editIntro { e in
            guard index >= 0 && index < e.bgs.count else { return }
            let valid = bgIndex >= 0 && bgIndex < draft.backgrounds.count
            e.bgs[index] = valid ? bgIndex : -1
        }
    }

    func addIntroTurn(insertAt: Int? = nil, beforeChar: Bool = false) {
        guard var e = introEditor, e.turns.count < 50 else { return }
        let total = e.turns.reduce(0) { $0 + $1.count }
        guard total < 3000 else { return }
        let n = e.turns.count
        let prevChar = max(0, min(n, e.charPos))
        let pos = max(0, min(n, insertAt ?? n))
        var nextChar = prevChar
        if beforeChar && pos <= prevChar { nextChar = prevChar + 1 }
        else if n == 0 && prevChar == 0 { nextChar = 1 }
        e.turns.insert("", at: pos)
        e.kinds.insert("dialogue", at: pos)
        e.speakers.insert("narrator", at: pos)
        e.exprs.insert("default", at: pos)
        e.bgs.insert(-1, at: pos)
        e.charPos = max(0, min(e.turns.count, nextChar))
        e.previewIdx = pos
        introEditor = e
    }

    func removeIntroTurn(index: Int) {
        guard var e = introEditor, index >= 0 && index < e.turns.count else { return }
        let c = max(0, min(e.turns.count, e.charPos))
        if index < c { e.charPos = c - 1 }
        e.turns.remove(at: index)
        if index < e.kinds.count { e.kinds.remove(at: index) }
        if index < e.speakers.count { e.speakers.remove(at: index) }
        if index < e.exprs.count { e.exprs.remove(at: index) }
        if index < e.bgs.count { e.bgs.remove(at: index) }
        e.charPos = max(0, min(e.turns.count, e.charPos))
        e.previewIdx = max(0, min(e.previewIdx, max(0, e.turns.count - 1)))
        introEditor = e
    }

    func introCardSeq() -> [String] {
        guard let e = introEditor else { return [] }
        let n = e.turns.count
        let c = max(0, min(n, e.charPos))
        var seq: [String] = []
        for i in 0..<n {
            if i == c { seq.append("char") }
            seq.append("beat:\(i)")
        }
        if c >= n { seq.append("char") }
        return seq
    }

    func reorderIntroCards(drag: String, target: String, after: Bool) {
        guard var e = introEditor else { return }
        var seq = introCardSeq()
        guard let dragIdx = seq.firstIndex(of: drag), let targetIdx = seq.firstIndex(of: target), drag != target else { return }
        let oldPreview = max(0, min(e.previewIdx, max(0, e.turns.count - 1)))
        let oldPreviewToken = e.turns.isEmpty ? nil : "beat:\(oldPreview)"
        let token = seq.remove(at: dragIdx)
        var ins = targetIdx + (after ? 1 : 0)
        if dragIdx < ins { ins -= 1 }
        ins = max(0, min(seq.count, ins))
        seq.insert(token, at: ins)
        let charAt = seq.firstIndex(of: "char") ?? 0
        let order: [Int] = seq.compactMap { tok in
            guard tok.hasPrefix("beat:") else { return nil }
            return Int(tok.dropFirst(5))
        }
        func permute<T>(_ arr: [T]) -> [T] {
            order.compactMap { $0 >= 0 && $0 < arr.count ? arr[$0] : nil }
        }
        e.turns = permute(e.turns)
        e.kinds = permute(e.kinds)
        e.speakers = permute(e.speakers)
        e.exprs = permute(e.exprs)
        e.bgs = permute(e.bgs)
        e.charPos = max(0, min(e.turns.count, charAt))
        let followToken = drag.hasPrefix("beat:") ? drag : oldPreviewToken
        if let ft = followToken, let oldIdx = Int(ft.dropFirst(5)), let ni = order.firstIndex(of: oldIdx) {
            e.previewIdx = ni
        } else {
            e.previewIdx = max(0, min(oldPreview, max(0, e.turns.count - 1)))
        }
        introEditor = e
    }

    /// Apply a complete previewed card order at drag end (keeps selected beat/token data intact).
    func applyIntroCardOrder(_ seq: [String], follow draggedToken: String? = nil) {
        guard var e = introEditor else { return }
        let oldPreview = max(0, min(e.previewIdx, max(0, e.turns.count - 1)))
        let oldPreviewToken = e.turns.isEmpty ? nil : "beat:\(oldPreview)"
        let charAt = seq.firstIndex(of: "char") ?? 0
        let order: [Int] = seq.compactMap { tok in
            guard tok.hasPrefix("beat:") else { return nil }
            return Int(tok.dropFirst(5))
        }
        guard order.count == e.turns.count else { return }
        func permute<T>(_ arr: [T]) -> [T] {
            order.compactMap { $0 >= 0 && $0 < arr.count ? arr[$0] : nil }
        }
        e.turns = permute(e.turns)
        e.kinds = permute(e.kinds)
        e.speakers = permute(e.speakers)
        e.exprs = permute(e.exprs)
        e.bgs = permute(e.bgs)
        e.charPos = max(0, min(e.turns.count, charAt))
        let followToken = (draggedToken?.hasPrefix("beat:") == true) ? draggedToken : oldPreviewToken
        if let ft = followToken, let oldIdx = Int(ft.dropFirst(5)), let ni = order.firstIndex(of: oldIdx) {
            e.previewIdx = ni
        } else {
            e.previewIdx = max(0, min(oldPreview, max(0, e.turns.count - 1)))
        }
        introEditor = e
    }

    func addChoice() {
        guard draft.choices.count < 4 else { return }
        draft.choices.append(StudioChoice(text: "", useDice: false))
    }

    func moveChoice(from: Int, to: Int) {
        guard from >= 0, from < draft.choices.count, to >= 0, to < draft.choices.count, from != to else { return }
        let item = draft.choices.remove(at: from)
        draft.choices.insert(item, at: to)
    }

    func deleteChoice(index: Int) {
        guard index >= 0 && index < draft.choices.count else { return }
        draft.choices.remove(at: index)
    }

    func moveChoice(index: Int, up: Bool) {
        let j = up ? index - 1 : index + 1
        guard index >= 0 && index < draft.choices.count && j >= 0 && j < draft.choices.count else { return }
        draft.choices.swapAt(index, j)
    }

    func updateChoice(index: Int, text: String? = nil, useDice: Bool? = nil) {
        guard index >= 0 && index < draft.choices.count else { return }
        if let t = text { draft.choices[index].text = String(t.prefix(200)) }
        if let d = useDice { draft.choices[index].useDice = d }
    }

    // MARK: - Hashtags / cover

    func addHashtag(_ raw: String) {
        let parts = raw.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" })
        for part in parts {
            guard draft.hashtags.count < 10 else { break }
            let cleaned = part.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_")).inverted).joined()
            let tag = String(cleaned.prefix(24))
            guard !tag.isEmpty else { continue }
            if !draft.hashtags.contains(where: { $0.lowercased() == tag.lowercased() }) { draft.hashtags.append(tag) }
        }
    }

    func removeHashtag(index: Int) {
        guard index >= 0 && index < draft.hashtags.count else { return }
        draft.hashtags.remove(at: index)
    }

    // MARK: - Play settings

    func setInputMode(_ v: String) { draft.playSettings.inputMode = v }
    func setCharacterDisplay(_ v: String) { draft.playSettings.characterDisplay = v }

    // MARK: - AI generation

    func requireIntroPrereq() -> Bool {
        !draft.effectiveWorld.isEmpty && !draft.characters.isEmpty && !draft.playerCharacters.isEmpty && !draft.backgrounds.isEmpty
    }
    var introPrereqOk: Bool { requireIntroPrereq() }
    var choicesPrereqOk: Bool { requireIntroPrereq() && draft.introTurns.contains { !$0.trimmingCharacters(in: .whitespaces).isEmpty } }

    func generateWorld(additional: Bool) async {
        let key = additional ? "additional" : "world"
        guard !isBusy(key) else { return }
        setBusy(key, true)
        defer { setBusy(key, false) }
        var extra: [String: Any] = [:]
        if additional {
            extra["prompt"] = "Write additional settings that build on the selected sourcebook. Focus on new locations, factions, tensions or hooks not already covered."
            if let sb = sourcebooks().first(where: { $0.id == draft.sourcebookId }) {
                extra["sourcebook"] = ["title": sb.title, "premise": sb.premise]
            }
        } else {
            extra["prompt"] = ""
        }
        do {
            let res = try await StudioAI.generate(kind: "world", extra: extra, draft: draft, styleID: styleID(), runner: runner)
            let text = StoryLogic.str(res["text"]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { throw StudioError.message("The model returned an empty setting.") }
            if additional {
                let cur = draft.additionalSettings.trimmingCharacters(in: .whitespacesAndNewlines)
                draft.additionalSettings = (cur.isEmpty ? "" : cur + "\n\n") + text
            } else {
                draft.worldSetting = text
            }
            show(additional ? "Additional settings generated." : "World setting generated.")
        } catch { show(error.localizedDescription) }
    }

    func generateCharacterInfo() async {
        guard var e = charEditor, !isBusy("charInfo") else { return }
        setBusy("charInfo", true)
        defer { setBusy("charInfo", false) }
        let extra: [String: Any] = [
            "name": e.data.name,
            "role": e.data.short.isEmpty ? (e.data.description.isEmpty ? e.data.look : e.data.description) : e.data.short,
            "is_player": e.kind == .playerCharacters,
        ]
        do {
            let res = try await StudioAI.generate(kind: "character", extra: extra, draft: draft, styleID: styleID(), runner: runner)
            let c = res["character"] as? [String: Any] ?? [:]
            if e.data.name.trimmingCharacters(in: .whitespaces).isEmpty, !StoryLogic.str(c["name"]).isEmpty { e.data.name = String(StoryLogic.str(c["name"]).prefix(40)) }
            if !StoryLogic.str(c["short"]).isEmpty { e.data.short = String(StoryLogic.str(c["short"]).prefix(80)) }
            if !StoryLogic.str(c["description"]).isEmpty { e.data.description = String(StoryLogic.str(c["description"]).prefix(1000)) }
            if !StoryLogic.str(c["look"]).isEmpty { e.data.look = String(StoryLogic.str(c["look"]).prefix(300)) }
            if !e.data.outfits.isEmpty {
                let on = StoryLogic.str(c["outfit_name"])
                if !on.isEmpty && (e.data.outfits[0].name.isEmpty || e.data.outfits[0].name == "Default outfit") { e.data.outfits[0].name = String(on.prefix(20)) }
                let od = StoryLogic.str(c["outfit_description"])
                if !od.isEmpty { e.data.outfits[0].description = String(od.prefix(60)) }
            }
            if !e.data.name.trimmingCharacters(in: .whitespaces).isEmpty {
                // Only refresh the editor if it is still open (user may have backed out while waiting).
                if charEditor != nil { charEditor = e }
            } else if charEditor != nil {
                charEditor = e
            }
            show("Character info generated.")
        } catch { show(error.localizedDescription) }
    }

    func generateIntro() async {
        guard introPrereqOk else { show("Fill in world, cast, player character and a background first."); return }
        guard !isBusy("intro") else { return }
        setBusy("intro", true)
        defer { setBusy("intro", false) }
        do {
            let res = try await StudioAI.generate(kind: "intro", extra: ["prompt": draft.opening], draft: draft, styleID: styleID(), runner: runner)
            let turns = (res["turns"] as? [Any] ?? []).map { String(StoryLogic.str($0).prefix(600)) }.filter { !$0.isEmpty }
            guard !turns.isEmpty else { throw StudioError.message("The model returned an empty intro.") }
            if var e = introEditor {
                let curChar = max(0, min(e.turns.count, e.charPos))
                e.turns = turns
                e.kinds = turns.map { _ in "dialogue" }
                e.speakers = turns.map { _ in "narrator" }
                e.exprs = turns.map { _ in "default" }
                e.bgs = turns.map { _ in -1 }
                e.charPos = max(0, min(turns.count, curChar))
                e.previewIdx = 0
                introEditor = e
            } else {
                draft.introTurns = turns
                draft.introBackgrounds = turns.map { _ in -1 }
                draft.introCharPos = max(0, min(turns.count, draft.introCharPos))
            }
            let choices = StoryLogic.parseStudioChoices(res["choices"])
            if !choices.isEmpty { draft.choices = Array(choices.prefix(4)) }
            show("Intro drafted.")
        } catch { show(error.localizedDescription) }
    }

    func generateChoices() async {
        guard choicesPrereqOk else { show("Fill in world, cast, player, background and intro first."); return }
        guard !isBusy("choices") else { return }
        setBusy("choices", true)
        defer { setBusy("choices", false) }
        do {
            let res = try await StudioAI.generate(kind: "choices", extra: ["intro": draft.introTurns.joined(separator: " / ")], draft: draft, styleID: styleID(), runner: runner)
            let choices = StoryLogic.parseStudioChoices(res["choices"])
            guard !choices.isEmpty else { throw StudioError.message("The model returned no choices.") }
            draft.choices = Array(choices.prefix(4))
            show("Choices drafted.")
        } catch { show(error.localizedDescription) }
    }

    func generateAbout() async {
        guard !isBusy("about") else { return }
        if draft.effectiveWorld.isEmpty && draft.introTurns.isEmpty { show("Write a world setting or intro first."); return }
        setBusy("about", true)
        defer { setBusy("about", false) }
        do {
            let res = try await StudioAI.generate(kind: "about", extra: ["intro": draft.introTurns.joined(separator: " / ")], draft: draft, styleID: styleID(), runner: runner)
            if !StoryLogic.str(res["title"]).isEmpty { draft.title = String(StoryLogic.str(res["title"]).prefix(40)) }
            let one = StoryLogic.str(res["one_line"]).isEmpty ? StoryLogic.str(res["oneLine"]) : StoryLogic.str(res["one_line"])
            if !one.isEmpty { draft.oneLineIntro = String(one.prefix(80)) }
            if !StoryLogic.str(res["detailed"]).isEmpty { draft.detailedIntro = String(StoryLogic.str(res["detailed"]).prefix(1000)) }
            if let tags = res["hashtags"] as? [Any], !tags.isEmpty {
                draft.hashtags = tags.prefix(10).map { String(StoryLogic.str($0).replacingOccurrences(of: "#", with: "").prefix(24)) }.filter { !$0.isEmpty }
            }
            show("About text generated.")
        } catch { show(error.localizedDescription) }
    }

    func suggestBackground() async {
        guard var e = bgEditor, !isBusy("bgSuggest") else { return }
        setBusy("bgSuggest", true)
        defer { setBusy("bgSuggest", false) }
        let seed = [e.data.name, e.data.description].filter { !$0.isEmpty }.joined(separator: " ")
        do {
            let res = try await StudioAI.generate(kind: "background", extra: ["prompt": seed], draft: draft, styleID: styleID(), runner: runner)
            let bg = res["background"] as? [String: Any] ?? [:]
            if e.data.name.trimmingCharacters(in: .whitespaces).isEmpty, !StoryLogic.str(bg["name"]).isEmpty { e.data.name = String(StoryLogic.str(bg["name"]).prefix(40)) }
            if !StoryLogic.str(bg["description"]).isEmpty { e.data.description = String(StoryLogic.str(bg["description"]).prefix(300)) }
            if bgEditor != nil { bgEditor = e }
        } catch { show(error.localizedDescription) }
    }

    // MARK: - Image painting / upload

    func paintCharacter(expression: String? = nil, expressionKey: String? = nil) async {
        guard let e = charEditor else { return }
        guard ImageStore.shared.canPaint else { show("Connect to your PC first (Sync from PC on the start screen) so Lantern can paint with AI."); return }
        let name = e.data.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { show("Give the character a name first."); return }
        let role = [e.data.short, e.data.description].filter { !$0.isEmpty }.joined(separator: ". ")
        guard !role.isEmpty || !e.data.look.isEmpty else { show("Add a short description or appearance first."); return }
        let key = expressionKey == nil ? "charImage" : "expr:\(expressionKey ?? "")"
        guard !isBusy(key), !isBusy("expr") else { return }
        setBusy(key, true)
        defer { setBusy(key, false) }
        var body: [String: Any] = [
            "name": name, "role": role.isEmpty ? e.data.look : role, "look": e.data.look,
            "style_id": styleID(),
        ]
        if let expr = expression { body["expression"] = expr }
        if let o = currentOutfit, !o.description.isEmpty { body["outfit"] = o.description }
        for (k, v) in ImageStore.shared.selectedModels() { body[k] = v }
        do {
            let r = try await ImageStore.shared.pcPost("api/character/draft", body, timeout: 720)
            guard StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty else {
                throw StudioError.message(StoryLogic.str(r["error"]).isEmpty ? "Your PC couldn't paint that right now." : StoryLogic.str(r["error"]))
            }
            _ = await ImageStore.shared.downloadRef(url)
            if let ek = expressionKey {
                setExpressionRef(key: ek, ref: url)
            } else {
                updateOutfit(image: url)
            }
        } catch { show(error.localizedDescription) }
    }

    func generateAllExpressions() async {
        guard let e = charEditor else { return }
        guard !e.data.primaryImage.isEmpty else { show("Add a base character image first."); return }
        guard !isBusy("expr"), !isBusy("charImage") else { return }
        setBusy("expr", true)
        defer { setBusy("expr", false); busyNote = "" }
        var data = e.data
        for (idx, item) in StudioExpression.all.enumerated() {
            if !(data.expressions[item.key] ?? "").isEmpty { continue }
            busyNote = "Painting expressions \(idx + 1)/\(StudioExpression.all.count)\u{2026}"
            guard ImageStore.shared.canPaint else { show("Connect to your PC first to paint expressions."); break }
            let name = data.name.trimmingCharacters(in: .whitespaces)
            let role = [data.short, data.description].filter { !$0.isEmpty }.joined(separator: ". ")
            var body: [String: Any] = [
                "name": name, "role": role.isEmpty ? data.look : role, "look": data.look,
                "expression": item.phrase, "style_id": styleID(),
            ]
            if let o = currentOutfit, !o.description.isEmpty { body["outfit"] = o.description }
            for (k, v) in ImageStore.shared.selectedModels() { body[k] = v }
            do {
                let r = try await ImageStore.shared.pcPost("api/character/draft", body, timeout: 720)
                guard StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty else {
                    throw StudioError.message(StoryLogic.str(r["error"]).isEmpty ? "Your PC couldn't paint that expression right now." : StoryLogic.str(r["error"]))
                }
                _ = await ImageStore.shared.downloadRef(url)
                guard charEditor != nil else { return }
                data.expressions[item.key] = url
                var cur = e
                cur.data = data
                charEditor = cur
            } catch {
                show("\(item.label): \(error.localizedDescription)")
                break
            }
        }
    }

    func paintBackground() async {
        guard let e = bgEditor else { return }
        guard ImageStore.shared.canPaint else { show("Connect to your PC first to paint backgrounds."); return }
        let prompt = [e.data.name, e.data.description].filter { !$0.isEmpty }.joined(separator: ". ")
        guard !prompt.isEmpty else { show("Describe the background first \u{2014} it is painted from the description."); return }
        guard !isBusy("bgImage") else { return }
        setBusy("bgImage", true)
        defer { setBusy("bgImage", false) }
        var body: [String: Any] = ["prompt": prompt, "style_id": styleID()]
        for (k, v) in ImageStore.shared.selectedModels() { body[k] = v }
        do {
            let r = try await ImageStore.shared.pcPost("api/background/draft", body, timeout: 720)
            guard StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty else {
                throw StudioError.message(StoryLogic.str(r["error"]).isEmpty ? "Your PC couldn't paint that right now." : StoryLogic.str(r["error"]))
            }
            _ = await ImageStore.shared.downloadRef(url)
            setBackgroundEditorImage(url)
        } catch { show(error.localizedDescription) }
    }

    func paintCover() async {
        guard ImageStore.shared.canPaint else { show("Connect to your PC first to paint covers."); return }
        guard !draft.title.trimmingCharacters(in: .whitespaces).isEmpty else { show("Enter a title first."); return }
        guard !isBusy("cover") else { return }
        setBusy("cover", true)
        defer { setBusy("cover", false) }
        let bits = [draft.title, draft.oneLineIntro, draft.detailedIntro, draft.effectiveWorld].filter { !$0.isEmpty }.joined(separator: ". ")
        var body: [String: Any] = ["prompt": String(bits.prefix(420)), "style_id": styleID(), "aspect": "3:4"]
        for (k, v) in ImageStore.shared.selectedModels() { body[k] = v }
        do {
            let r = try await ImageStore.shared.pcPost("api/cover/draft", body, timeout: 720)
            guard StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty else {
                throw StudioError.message(StoryLogic.str(r["error"]).isEmpty ? "Your PC couldn't paint that right now." : StoryLogic.str(r["error"]))
            }
            _ = await ImageStore.shared.downloadRef(url)
            draft.coverImage = url
            show("Cover painted.")
        } catch { show(error.localizedDescription) }
    }

    // MARK: - Photos

    func handlePickedPhoto(_ item: PhotosPickerItem?, target: StudioPhotoTarget) async {
        photoTarget = nil
        guard let item else { return }
        guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
            show("Couldn't read that photo."); return
        }
        let key = "photo"
        guard !isBusy(key) else { return }
        setBusy(key, true)
        defer { setBusy(key, false) }
        do {
            let sized: UIImage
            let apiKind: String
            let subdir: String
            switch target {
            case .cover:
                sized = StudioImage.cropped(img, width: 768, height: 1024)
                apiKind = "cover"; subdir = "covers"
            case .background:
                sized = StudioImage.cropped(img, width: 1280, height: 720)
                apiKind = "background"; subdir = ""
            case .character, .expression(_):
                sized = StudioImage.prepared(img, maxW: 576, maxH: 1024)
                apiKind = "character"; subdir = "characters"
            }
            guard let ref = await StudioImage.upload(sized, kind: apiKind, subdir: subdir) else {
                throw StudioError.message("Couldn't save that image. Try a smaller one.")
            }
            switch target {
            case .cover: draft.coverImage = ref
            case .background: setBackgroundEditorImage(ref)
            case .character: updateOutfit(image: ref)
            case .expression(let k): setExpressionRef(key: k, ref: ref)
            }
        } catch { show(error.localizedDescription) }
    }

    // MARK: - Create story

    func makeStory() -> [String: Any]? {
        let c = checklist()
        guard coreValid else {
            var missing: [String] = []
            if !(c["world"] ?? false) { missing.append("world setting") }
            if !(c["characters"] ?? false) { missing.append("a character") }
            if !(c["players"] ?? false) { missing.append("a playable character") }
            if !(c["bg"] ?? false) { missing.append("a background") }
            if !(c["intro"] ?? false) { missing.append("an intro") }
            if !(c["choices"] ?? false) { missing.append("at least 2 choices") }
            show("Fill in " + missing.joined(separator: ", ") + " first.")
            return nil
        }
        let lead = draft.lead ?? StudioCharacter.blank()
        let player = draft.player ?? StudioCharacter.blank(isPlayer: true)
        let style = currentStyle()
        let acc = StoryLogic.str(style["accent"])
        let world = draft.effectiveWorld
        let title = draft.title.trimmingCharacters(in: .whitespaces).isEmpty ? (lead.name.isEmpty ? "A new story" : lead.name) : draft.title
        let charRole = [lead.short, lead.description].filter { !$0.isEmpty }.joined(separator: ". ")
        let playerRole = [player.description, player.short].filter { !$0.isEmpty }.joined(separator: ". ")
        let ps = draft.playSettings
        let features: [String: Bool] = ["dice": ps.diceEvent, "phone": ps.messages, "status": ps.statusWindow]
        let rp: [String: String] = [
            "pov": draft.roleplayStyle.pov, "tense": draft.roleplayStyle.tense,
            "length": draft.roleplayStyle.length, "emphasis": draft.roleplayStyle.emphasis,
            "pacing": draft.roleplayStyle.pacing, "difficulty": draft.roleplayStyle.difficulty,
            "genre": draft.roleplayStyle.genre, "voice": draft.roleplayStyle.voice,
        ]
        let firstBg = draft.backgrounds.first(where: { !$0.image.isEmpty })?.image ?? ""
        let studio = draft.wireDictionary()
        return StoryLogic.makeCustomStory(
            title: title, premise: world,
            charName: lead.name, charRole: charRole.isEmpty ? "a mysterious stranger" : charRole,
            playerName: player.name.isEmpty ? "Traveler" : player.name,
            playerRole: playerRole.isEmpty ? "a traveler who just arrived" : playerRole,
            artStyleID: StoryLogic.str(style["id"]), artStylePrompt: StoryLogic.str(style["prompt"]),
            accent: acc.isEmpty ? "#e8b063" : acc, palette: (style["palette"] as? [String]) ?? [],
            description: draft.oneLineIntro.isEmpty ? draft.description : draft.oneLineIntro,
            tone: draft.tone, openingBrief: draft.opening, characterLook: lead.look,
            features: features, playerPronouns: player.pronouns,
            coverImage: draft.coverImage, backgroundImage: firstBg,
            characterImage: lead.primaryImage, roleplayStyle: rp, studio: studio)
    }

    /// Build the updated story for an existing custom story: Studio fields come from the draft while
    /// saved progress (turns, saves, guests, calendar, recaps, current scene/background) stays intact.
    func makeEditedStory() -> [String: Any]? {
        guard let sid = editingStoryID else { return nil }
        guard let fresh = makeStory() else { return nil }
        let base = library.storyDict(id: sid) ?? editingBase ?? [:]
        var out = base
        let keys = [
            "title", "description", "premise", "player_name", "player_pronouns", "player_role",
            "character_name", "character_role", "character_look", "tone", "opening_brief",
            "world_setting", "additional_settings", "sourcebook_id", "characters", "player_characters",
            "backgrounds", "intro_turns", "intro_backgrounds", "intro_char_pos", "intro_title",
            "one_line_intro", "detailed_intro", "hashtags", "choices", "play_settings", "roleplay_style",
            "cover_image", "features", "art_style", "art_style_id", "accent", "palette",
            "system_prompt", "prompt_version",
        ]
        for k in keys {
            if let v = fresh[k] { out[k] = v }
        }
        // Merge any newly painted lead sprites without discarding existing mood art.
        if let cimgs = fresh["character_images"] as? [String: Any], !cimgs.isEmpty {
            var merged = out["character_images"] as? [String: Any] ?? [:]
            for (k, v) in cimgs { merged[k] = v }
            out["character_images"] = merged
            if let calm = cimgs["calm"] as? String, !calm.isEmpty {
                out["character_image"] = calm
                out["character_mood"] = "calm"
            }
        }
        // Keep the current backdrop (progress) unless the story never had one.
        let oldBg = StoryLogic.str(out["background_image"])
        let newBg = StoryLogic.str(fresh["background_image"])
        if oldBg.isEmpty && !newBg.isEmpty { out["background_image"] = newBg }
        // Turning luck checks off must not leave a locked check on the latest beat.
        if StoryLogic.storyFeatures(fresh)["dice"] != true,
           var turns = out["turns"] as? [[String: Any]], !turns.isEmpty {
            turns[turns.count - 1].removeValue(forKey: "check")
            turns[turns.count - 1].removeValue(forKey: "check_roll")
            out["turns"] = turns
        }
        out["id"] = sid
        out["preset_id"] = "custom"
        out["updated"] = Int(Date().timeIntervalSince1970)
        return out
    }
}

// MARK: - Studio image helpers

@MainActor
enum StudioImage {
    static func cropped(_ img: UIImage, width: CGFloat, height: CGFloat) -> UIImage {
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: fmt).image { _ in
            let iw = max(1, img.size.width), ih = max(1, img.size.height)
            let scale = max(width / iw, height / ih)
            let dw = iw * scale, dh = ih * scale
            img.draw(in: CGRect(x: (width - dw) / 2, y: (height - dh) / 2, width: dw, height: dh))
        }
    }

    static func prepared(_ img: UIImage, maxW: CGFloat, maxH: CGFloat) -> UIImage {
        let w = img.size.width, h = img.size.height
        guard w > 0, h > 0 else { return img }
        let scale = min(1.0, min(maxW / w, maxH / h))
        let nw = max(1, Int((w * scale).rounded())), nh = max(1, Int((h * scale).rounded()))
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1
        fmt.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: nw, height: nh), format: fmt).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
            img.draw(in: CGRect(x: 0, y: 0, width: nw, height: nh))
        }
    }

    static func upload(_ img: UIImage, kind: String, subdir: String) async -> String? {
        guard let png = img.pngData() else { return nil }
        let images = ImageStore.shared
        if images.canPaint {
            let dataURL = "data:image/png;base64," + png.base64EncodedString()
            if let r = try? await images.pcPost("api/upload", ["kind": kind, "data_url": dataURL], timeout: 90),
               StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty {
                _ = await images.downloadRef(url)
                return url
            }
        }
        return images.saveImageData(png, ext: "png", subdir: subdir)
    }
}

// MARK: - Studio AI helper (PC over Wi-Fi, fallback to on-device LlamaRunner)

@MainActor
enum StudioAI {
    static func generate(kind: String, extra: [String: Any], draft: StudioDraft, styleID: String, runner: LlamaRunner) async throws -> [String: Any] {
        let world = draft.effectiveWorld
        let wire = draft.wireDictionary()
        let cast = (wire["characters"] as? [[String: Any]]) ?? []
        var body: [String: Any] = [
            "kind": kind, "world": world, "title": draft.title.isEmpty ? draft.introTitle : draft.title,
            "tone": draft.tone, "genre": draft.roleplayStyle.genre,
            "cast": cast,
            "model": draft.model,
        ]
        for (k, v) in extra { body[k] = v }
        if ImageStore.shared.canPaint {
            do {
                let r = try await ImageStore.shared.pcPost("api/creator/generate", body, timeout: 240)
                if StoryLogic.boolVal(r["ok"]) || r["error"] == nil { return r }
                throw StudioError.message(StoryLogic.str(r["error"]))
            } catch let e as StudioError {
                if runner.loaded { return try await local(kind: kind, body: body, runner: runner) }
                throw e
            } catch {
                if runner.loaded { return try await local(kind: kind, body: body, runner: runner) }
                throw StudioError.message("Couldn't reach your PC to generate that.")
            }
        }
        if runner.loaded { return try await local(kind: kind, body: body, runner: runner) }
        if runner.loading { throw StudioError.message("The on-device model is still loading. Wait a moment and try again.") }
        throw StudioError.message("Connect to your PC or load the phone model first, then try generating again.")
    }

    private static func local(kind: String, body: [String: Any], runner: LlamaRunner) async throws -> [String: Any] {
        let base = "You are the story designer for Lantern, a local-first interactive visual novel. Write original, vivid, playable fiction. Never copy existing copyrighted characters or stories. Never mention AI."
        let world = StoryLogic.str(body["world"])
        let title = StoryLogic.str(body["title"])
        let tone = StoryLogic.str(body["tone"])
        let seed = StoryLogic.str(body["prompt"])
        let cast = (body["cast"] as? [[String: Any]] ?? []).prefix(8).map { c -> String in
            "- " + StoryLogic.str(c["name"]) + ": " + String(StoryLogic.str(c["short"]).isEmpty ? StoryLogic.str(c["description"]) : StoryLogic.str(c["short"])).prefix(160)
        }.joined(separator: "\n")
        var user = ""
        var maxTokens = 520
        switch kind {
        case "world":
            maxTokens = 650
            let sb = body["sourcebook"] as? [String: Any] ?? [:]
            let src = sb.isEmpty ? "" : "\nBase it on this local sourcebook: " + StoryLogic.str(sb["title"]) + " \u{2014} " + StoryLogic.str(sb["premise"])
            user = "Write an original world setting for an interactive visual novel.\nTitle idea: \(title.isEmpty ? "(untitled)" : title)\nTone: \(tone.isEmpty ? "fit the story" : tone)\nUser direction: \(seed.isEmpty ? "(open-ended, invent something memorable)" : seed)\(src)\nWrite 3-5 short paragraphs (about 700-1400 characters) covering place, rules/magic/technology, mood, conflicts and story hooks. Return ONLY JSON: {\"text\":\"...\"}."
        case "background":
            maxTokens = 220
            user = "World: \(world)\nTone: \(tone)\nBackground idea: \(seed.isEmpty ? "(invent a memorable location)" : seed)\nCreate one visual-novel background location. Return ONLY JSON: {\"name\":\"...\",\"description\":\"vivid visual details, lighting, architecture, weather, mood <= 220 chars\",\"prompt\":\"English image-generation prompt describing the empty location, no people, no text\"}."
        case "character":
            maxTokens = 420
            user = "Create a \(StoryLogic.boolVal(body["is_player"]) ? "playable main character" : "supporting character") for this world.\nWorld: \(world.isEmpty ? "(an evocative world of your choice)" : world)\nName hint: \(StoryLogic.str(body["name"]))\nCharacter notes: \(StoryLogic.str(body["role"]))\nReturn ONLY JSON: {\"name\":\"<=40 chars\",\"short\":\"one-line hook <=80 chars\",\"description\":\"personality, speech, habits, secrets <=600 chars\",\"look\":\"visual appearance <=180 chars\",\"outfit_name\":\"<=20 chars\",\"outfit_description\":\"<=60 chars\"}."
        case "intro":
            maxTokens = 800
            user = "World setting: \(world)\nTone: \(tone)\nCast:\n\(cast.isEmpty ? "- lead character and player" : cast)\nUser opening idea: \(seed.isEmpty ? "(open with a hook, a striking image and a reason to act)" : seed)\nWrite the opening intro for an interactive visual novel as 4-6 short narration turns (each 1-2 sentences) and 3 opening choices. Return ONLY JSON: {\"turns\":[\"...\"],\"choices\":[{\"text\":\"<=140 chars\",\"use_dice\":false}]}."
        case "choices":
            maxTokens = 260
            let introSeed = StoryLogic.str(body["intro"])
            user = "World: \(world)\nCast: \(cast.isEmpty ? "(lead and player)" : cast)\nOpening: \(introSeed.isEmpty ? (seed.isEmpty ? "(a striking encounter)" : seed) : introSeed)\nWrite 3 distinct opening choices the player can click or say, each <=140 chars. Mark use_dice true only for a risky physical or skill attempt. Return ONLY JSON: {\"choices\":[{\"text\":\"...\",\"use_dice\":false}]}."
        case "about":
            maxTokens = 420
            let introSeed = StoryLogic.str(body["intro"])
            user = "World: \(world)\nCast: \(cast.isEmpty ? "(lead)" : cast)\nOpening: \(introSeed.isEmpty ? (seed.isEmpty ? "(use the world)" : seed) : introSeed)\nCreate story metadata. Return ONLY JSON: {\"title\":\"<=40 chars\",\"one_line\":\"catchy one-sentence intro <=80 chars\",\"detailed\":\"engaging overview <=600 chars\",\"hashtags\":[\"tag1\",\"tag2\",\"tag3\"]}."
        default:
            throw StudioError.message("Unknown generator.")
        }
        let prompt = StoryLogic.renderChatML(messages: [("system", base), ("user", user)])
        let text = await runner.generateSide(prompt: prompt, maxTokens: maxTokens)
        let obj = StoryLogic.jsonObject(in: text) ?? [:]
        switch kind {
        case "world":
            let t = StoryLogic.str(obj["text"]).isEmpty ? text.trimmingCharacters(in: .whitespacesAndNewlines) : StoryLogic.str(obj["text"])
            guard !t.isEmpty else { throw StudioError.message("The model didn't return anything. Try again.") }
            return ["ok": true, "text": t]
        case "background":
            guard obj["name"] != nil || obj["description"] != nil else { throw StudioError.message("The model didn't return a background. Try again.") }
            return ["ok": true, "background": ["name": StoryLogic.str(obj["name"]), "description": StoryLogic.str(obj["description"]), "prompt": StoryLogic.str(obj["prompt"])]]
        case "character":
            guard obj["name"] != nil || obj["description"] != nil else { throw StudioError.message("The model didn't return character info. Try again.") }
            return ["ok": true, "character": obj]
        case "intro":
            let turns = (obj["turns"] as? [Any] ?? []).map { StoryLogic.str($0) }.filter { !$0.isEmpty }
            guard !turns.isEmpty else { throw StudioError.message("The model didn't return an intro. Try again.") }
            return ["ok": true, "turns": turns, "choices": StoryLogic.parseStudioChoices(obj["choices"]).map { ["text": $0.text, "use_dice": $0.useDice] }]
        case "choices":
            let choices = StoryLogic.parseStudioChoices(obj["choices"])
            guard !choices.isEmpty else { throw StudioError.message("The model didn't return any choices. Try again.") }
            return ["ok": true, "choices": choices.map { ["text": $0.text, "use_dice": $0.useDice] }]
        case "about":
            let tags = (obj["hashtags"] as? [Any] ?? []).map { StoryLogic.str($0).replacingOccurrences(of: "#", with: "") }.filter { !$0.isEmpty }
            return ["ok": true, "title": StoryLogic.str(obj["title"]), "one_line": StoryLogic.str(obj["one_line"]),
                    "detailed": StoryLogic.str(obj["detailed"]), "hashtags": tags]
        default:
            throw StudioError.message("Unknown generator.")
        }
    }
}

extension StoryLogic {
    static func parseStudioChoices(_ raw: Any?) -> [StudioChoice] {
        guard let arr = raw as? [Any] else { return [] }
        var out: [StudioChoice] = []
        for item in arr.prefix(4) {
            var text = ""
            var dice = false
            if let d = item as? [String: Any] {
                text = str(d["text"]).isEmpty ? str(d["choice"]) : str(d["text"])
                dice = boolVal(d["use_dice"]) || boolVal(d["useDice"])
            } else {
                text = str(item)
            }
            text = String(replace(text, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespaces).prefix(200))
            if !text.isEmpty { out.append(StudioChoice(text: text, useDice: dice)) }
        }
        return out
    }
}
