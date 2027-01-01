import SwiftUI
import PhotosUI
import UIKit
import QuartzCore
import AVFoundation

/// On-device read-aloud (AVSpeechSynthesizer) for the current beat. No network, no external voice service.
final class StorySpeech: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    static let shared = StorySpeech()
    @Published private(set) var speaking = false
    private let synth = AVSpeechSynthesizer()

    override init() {
        super.init()
        synth.delegate = self
    }

    func toggle(_ text: String) {
        if speaking || synth.isSpeaking {
            synth.stopSpeaking(at: .immediate)
            speaking = false
            return
        }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let u = AVSpeechUtterance(string: String(clean.prefix(4000)))
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        u.rate = AVSpeechUtteranceDefaultSpeechRate
        speaking = true
        synth.speak(u)
    }

    func stop() {
        if synth.isSpeaking || synth.isPaused { synth.stopSpeaking(at: .immediate) }
        if speaking { speaking = false }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { if !synthesizer.isSpeaking { self.speaking = false } }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async { if !synthesizer.isSpeaking { self.speaking = false } }
    }
}

// MARK: - Story screen — visual port of the PC in-game screen (screenshot 4)

struct StoryScreenView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @ObservedObject var library: LibraryStore
    @ObservedObject var store: ModelStore
    @Binding var inStory: Bool
    /// Opens the profile dialog at the root (ContentView), on top of the story screen.
    let onOpenProfile: () -> Void

    @StateObject private var director = ImageDirector()
    @ObservedObject private var images = ImageStore.shared
    @StateObject private var onDevice = OnDeviceImageEngine.shared

    @State private var actionText = ""
    @State private var pendingTyped: String?
    @State private var histIndex: Int? = nil
    /// Page within the current beat's bubble when the text needs more than one bubble.
    @State private var bubblePage = 0
    @State private var phoneSeen = 0
    @State private var sceneCard = ""
    @State private var sceneCardKicker = "Scene"
    @State private var sceneCardVisible = false
    @State private var sceneCardSeq = 0
    @State private var stageIn = false
    @State private var guestIn = false
    @State private var showBacklog = false
    @State private var showPhone = false
    @State private var showSaves = false
    @State private var showSettings = false
    @State private var showScene = false
    @State private var showMenu = false
    @StateObject private var inputHandle = ComposerFieldHandle()
    @State private var inputFocused = false
    // Zeta-style extras: quick choices, event cut lightbox, gallery, character sheet, timeline, read-aloud.
    @State private var quickExpanded = false
    @State private var lightbox: LightboxItem?
    @State private var showGallery = false
    @State private var showSheet = false
    @State private var showTimeline = false
    @State private var showMusic = false
    @State private var showEpisode = false
    @State private var ideaChips: [String] = []
    @State private var ideasBusy = false
    @State private var outfitRequests: Set<String> = []
    @State private var cutInflight: Set<String> = []
    @State private var memoryBusy = false
    @State private var bgRepaintBusy = false
    @State private var cutCheckedToken = ""
    @StateObject private var streamReveal = StreamRevealModel()
    @StateObject private var textCache = StoryTextCache()
    @State private var streamedStamp = 0
    @State private var streamBaseStory: [String: Any]?
    /// Drives the narration-only dimming with an explicit animation even when page changes use withoutAnimation.
    @State private var noSpeakerDim = false
    /// Unread-beat tracking: pages not in this set type out when first shown; read pages show instantly.
    @State private var readPages: Set<String> = []
    @State private var readInitialized = false
    @State private var readStoryID = ""
    @ObservedObject private var typingHub = StoryTypingHub.shared
    @ObservedObject private var speech = StorySpeech.shared
    @ObservedObject private var music = StoryMusic.shared

    init(player: StoryPlayer, runner: LlamaRunner, library: LibraryStore, store: ModelStore,
         inStory: Binding<Bool>, onOpenProfile: @escaping () -> Void) {
        self.player = player
        self.runner = runner
        self.library = library
        self.store = store
        self._inStory = inStory
        self.onOpenProfile = onOpenProfile
        let sid = player.storyID
        let d = UserDefaults.standard
        let tracked = !sid.isEmpty && d.bool(forKey: "lantern.readv2Tracked.\(sid)")
        _readPages = State(initialValue: tracked ? Set(d.stringArray(forKey: "lantern.readv2Pages.\(sid)") ?? []) : [])
        _readInitialized = State(initialValue: tracked)
        _readStoryID = State(initialValue: sid)
    }

    @AppStorage("lantern.theme") private var theme = "glass"
    @AppStorage("lantern.mood") private var backdropMood = "dusk"
    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.fontSize") private var fontSize = 16.0
    @AppStorage("lantern.boxOpacity") private var boxOpacity = 0.78
    @AppStorage("lantern.bgMotion") private var bgMotion = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("lantern.fontDesign") private var fontDesign = "bold"
    @AppStorage("lantern.playerName") private var profilePlayerName = "Traveler"
    @AppStorage("lantern.avatar") private var profileAvatar = ""
    @AppStorage("lantern.avatarFile") private var profileAvatarFile = ""
    @AppStorage("lantern.textSpeed") private var textSpeed = "normal"
    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.showChoices") private var showChoices = false
    @AppStorage("lantern.storyColors") private var storyColors = true
    @AppStorage("lantern.quickChoices") private var quickChoices = false
    @AppStorage("lantern.weatherFx") private var weatherFx = true
    @AppStorage("lantern.ambientAudio") private var ambientAudio = false

    private var accent: Color {
        // "Stories recolour the interface": each story's accent wins while that option is on.
        if storyColors {
            let s = storyString(player.story["accent"])
            if s.hasPrefix("#"), s.count >= 7 { return Color(hex: s) }
        }
        return accentHex.isEmpty ? lanternAccent : Color(hex: accentHex)
    }
    private var busyNow: Bool {
        player.busy || runner.generating || runner.loading || (runner.streamingActive && !streamReveal.caughtUp)
    }
    private var hasPending: Bool { player.pendingCheck != nil }
    /// True while the bubble is showing the player's own spoken line (no custom player image):
    /// the character sprite steps off stage and returns on the character's page.
    private var playerLineOnScreen: Bool {
        guard let beat = viewedBeat else { return false }
        let pages = bubblePages(for: beat)
        guard !pages.isEmpty else { return false }
        let streamPage = (histIndex == nil && runner.streamingActive) ? currentBubblePage(pages.count, streamingLive: true) : bubblePage
        let p = pages[min(max(0, streamPage), pages.count - 1)]
        let say = storyString(p.say)
        let narr = storyString(p.narration)
        let dlg = storyString(p.dialogue)
        return !say.isEmpty && narr.isEmpty && dlg.isEmpty
    }
    private var streamFinalReady: Bool {
        runner.streamingActive && !runner.generating && !player.busy &&
            streamedStamp != 0 && streamedStamp == beatStamp
    }
    /// Same quote normalization the final saved beat gets, applied to live partials too so the
    /// streamed text never rewrites itself or reflows when the beat completes.
    private func streamTargets() -> (narr: String, dial: String) {
        let finalReady = streamFinalReady
        let rawN = finalReady ? storyString(player.beat?["narration"]) : runner.streamNarration
        let rawD = finalReady ? storyString(player.beat?["dialogue"]) : runner.streamDialogue
        let pulled = StoryLogic.pullNarrationQuotes(rawN, rawD)
        return (pulled.0, StoryLogic.smoothDialogueInterruptions(pulled.1))
    }

    private func syncStreamReveal() {
        let t = streamTargets()
        streamReveal.update(narr: t.narr, dial: t.dial)
    }

    /// Partial beat while the model/PC is still writing: only the revealed prefix is shown so the
    /// text types smoothly with no blinking cursor, matching the PC stream reveal.
    private var liveStreamBeat: [String: Any]? {
        guard histIndex == nil, runner.streamingActive else { return nil }
        let finalReady = streamFinalReady
        let targets = streamTargets()
        let targetN = targets.narr
        let targetD = targets.dial
        guard !targetN.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
              !targetD.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let n = streamReveal.prefixNarr(targetN)
        let d = streamReveal.prefixDial(targetD)
        let sp = finalReady
            ? storyString(player.beat?["speaker"])
            : (runner.streamSpeaker.isEmpty ? storyString(player.story["character_name"]) : runner.streamSpeaker)
        let ps = finalReady ? storyString(player.beat?["player_say"]) : ""
        let key = "\(n.count)|\(n.hashValue)|\(d.count)|\(d.hashValue)|\(sp)|\(ps)"
        if textCache.liveKey == key, let cached = textCache.liveBeat { return cached }
        let beat: [String: Any] = ["narration": n, "speaker": sp, "dialogue": d, "player_say": ps,
                "choices": [String](), "_streaming": true]
        textCache.liveKey = key
        textCache.liveBeat = beat
        return beat
    }
    /// Beat on screen: the streaming partial, the live beat, or the earlier turn picked with ‹ ›.
    private var viewedBeat: [String: Any]? {
        var b: [String: Any]?
        if let sb = liveStreamBeat { b = sb }
        else if let i = histIndex, i >= 0, i < player.turns.count { b = player.turns[i] }
        else { b = player.beat }
        guard var beat = b else { return nil }
        // Quoted speech inside narration is moved to dialogue (duplicates of dialogue dropped), so
        // even older saved turns show one seamless Zeta-style paragraph without narrator quotes.
        // While a beat is still streaming, keep the raw partial un-pulled so a half-arrived
        // dialogue field can never duplicate a quote prefix; the final retarget does the fold.
        let isStream = (beat["_streaming"] as? Bool) == true
        let rawNarr = storyString(beat["narration"])
        let rawDlg = storyString(beat["dialogue"])
        if !isStream {
            let pulled = StoryLogic.pullNarrationQuotes(rawNarr, rawDlg)
            let smoothedDlg = StoryLogic.smoothDialogueInterruptions(pulled.1)
            if pulled.0 != rawNarr || smoothedDlg != rawDlg {
                beat["narration"] = pulled.0
                beat["dialogue"] = smoothedDlg
                if storyString(beat["speaker"]).isEmpty && !smoothedDlg.isEmpty {
                    beat["speaker"] = storyString(player.story["character_name"])
                }
            }
        }
        // Display parity with the PC beatSpeech: hide outer quote marks around model-written
        // player speech unless the player's line is verbatim.
        let rawSay = storyString(beat["player_say"])
        if !rawSay.isEmpty && (beat["player_verbatim"] as? Bool) != true {
            let stripped = StoryLogic.stripOuterQuotes(rawSay)
            if stripped != rawSay { beat["player_say"] = stripped }
        }
        return beat
    }
    private var viewingHistory: Bool {
        guard let i = histIndex else { return false }
        return i >= 0 && i < player.turns.count
    }
    /// Multiple-choice mode (Profile "Multiple-choice buttons"): choice buttons are listed above
    /// the narration box; the composer stays visible underneath so the player can also type.
    private var choicesModeActive: Bool {
        guard showChoices, !hasPending, !busyNow, histIndex == nil else { return false }
        let c = (player.beat?["choices"] as? [String]) ?? []
        return !c.isEmpty
    }
    private var beatTextSpeed: String { histIndex == nil ? textSpeed : "instant" }
    private var trimmedInput: String { actionText.trimmingCharacters(in: .whitespacesAndNewlines) }
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// Reading size follows the profile text size and the system Dynamic Type setting, so
    /// larger accessibility text sizes scale the bubble text, bubble height and pagination together.
    private var bodyPoint: CGFloat {
        let base = CGFloat(fontSize)
        let factor: CGFloat
        switch dynamicTypeSize {
        case .xSmall: factor = 0.88
        case .small: factor = 0.94
        case .medium: factor = 1.0
        case .large: factor = 1.06
        case .xLarge: factor = 1.14
        case .xxLarge: factor = 1.24
        case .xxxLarge: factor = 1.34
        case .accessibility1: factor = 1.48
        case .accessibility2: factor = 1.6
        case .accessibility3: factor = 1.72
        case .accessibility4: factor = 1.84
        case .accessibility5: factor = 1.96
        @unknown default: factor = 1.0
        }
        return min(38, max(12, (base * factor).rounded()))
    }
    private var panelFill: Color {
        let op = min(0.95, max(0.15, boxOpacity))
        if theme == "black" { return Color.black.opacity(op) }
        if theme == "gray" { return Color(white: 0.16).opacity(op) }
        return Color(red: 0.09, green: 0.07, blue: 0.2).opacity(op)
    }
    private var readerFont: Font {
        switch fontDesign {
        case "serif": return .system(size: bodyPoint, weight: .medium, design: .serif)
        case "mono": return .system(size: max(12, bodyPoint - 1), weight: .medium, design: .monospaced)
        case "sans": return .system(size: bodyPoint, weight: .regular)
        default: return .system(size: bodyPoint, weight: .semibold)
        }
    }
    private var dialogueFont: Font {
        switch fontDesign {
        case "serif": return .system(size: bodyPoint, weight: .semibold, design: .serif)
        case "mono": return .system(size: max(12, bodyPoint - 1), weight: .semibold, design: .monospaced)
        case "sans": return .system(size: bodyPoint, weight: .medium)
        default: return .system(size: bodyPoint, weight: .bold)
        }
    }

    /// Previous snapshot while a streamed beat is still typing: the new beat's stage/HUD/backdrop
    /// changes only when the reveal settles, so nothing hard-cuts mid-sentence.
    private var streamBaseActive: Bool { histIndex == nil && runner.streamingActive && streamBaseStory != nil }
    private var uiStory: [String: Any] { streamBaseActive ? (streamBaseStory ?? player.story) : player.story }
    private var uiBeat: [String: Any]? {
        if let i = histIndex, i >= 0, i < player.turns.count { return player.turns[i] }
        let turns = (uiStory["turns"] as? [[String: Any]]) ?? []
        if streamBaseActive { return turns.last }
        return turns.last ?? player.beat
    }
    private var uiCalendar: [String: Any]? {
        streamBaseActive ? (uiStory["calendar"] as? [String: Any]) : player.calendar
    }
    private var uiStatus: [String: String] {
        if streamBaseActive {
            let raw = (uiStory["status"] as? [String: Any]) ?? [:]
            return raw.reduce(into: [:]) { $0[$1.key] = StoryLogic.str($1.value) }
        }
        return player.status
    }
    private func readAloudText() -> String {
        guard let b = viewedBeat else { return "" }
        var parts: [String] = []
        let narr = storyString(b["narration"])
        if !narr.isEmpty { parts.append(narr) }
        let ps = storyString(b["player_say"])
        if !ps.isEmpty { parts.append(ps) }
        let dlg = storyString(b["dialogue"])
        if !dlg.isEmpty {
            let sp = storyString(b["speaker"])
            parts.append((sp.isEmpty ? "" : sp + ": ") + dlg)
        }
        return parts.joined(separator: "\n\n")
    }
    /// During streaming, bubblePage >= 999 means "follow the tail" (newest page); a finite
    /// bubblePage means the reader paged back and must stay on that page while text keeps growing.
    private func currentBubblePage(_ pageCount: Int, streamingLive: Bool) -> Int {
        let n = max(1, pageCount)
        if streamingLive && bubblePage >= 999 { return n - 1 }
        return min(max(0, bubblePage), n - 1)
    }
    private var uiSuddenEvent: [String: Any]? {
        if let i = histIndex, i >= 0, i < player.turns.count,
           let se = player.turns[i]["sudden_event"] as? [String: Any], !storyString(se["goal"]).isEmpty {
            return se
        }
        if let se = uiStory["sudden_event"] as? [String: Any], !storyString(se["goal"]).isEmpty { return se }
        return nil
    }

    private var bgRef: String {
        let b = uiBeat
        let direct = storyString(b?["bg_image"])
        if !direct.isEmpty { return direct }
        // PC bgUrlForTurn parity: a beat without its own bg_image inherits the previous painted
        // background for the SAME scene tag (walking back over consecutive same-scene beats) before
        // falling back to the story's latest background_image (which can lag behind a newer paint).
        let turns = (uiStory["turns"] as? [[String: Any]]) ?? player.turns
        if let b, let bts = StoryLogic.intVal(b["ts"]),
           let idx = turns.firstIndex(where: { StoryLogic.intVal($0["ts"]) == bts }) {
            func sceneKey(_ t: [String: Any]) -> String {
                let tag = storyString(t["scene_tag"])
                return tag.isEmpty ? storyString(t["scene_name"]) : tag
            }
            let key = sceneKey(b)
            if !key.isEmpty {
                var k = idx - 1
                while k >= 0 {
                    let t = turns[k]
                    if sceneKey(t) != key { break }
                    let ref = storyString(t["bg_image"])
                    if !ref.isEmpty { return ref }
                    k -= 1
                }
            }
        }
        return storyString(uiStory["background_image"])
    }
    private var bgImage: UIImage? {
        _ = images.version
        return ImageStore.uiImage(ref: bgRef, maxPixel: 860)
    }
    private struct StageArt {
        var lead: UIImage?
        var guest: UIImage?
    }
    /// Same pick as the PC's storyMoodUrls/guestMoodUrls: the beat's mood if painted, else calm,
    /// else any painted mood, else the base image.
    private func stageRef(_ imgs: [String: Any], base: String, mood: String) -> String {
        let m = storyString(imgs[mood])
        if !m.isEmpty { return m }
        let c = storyString(imgs["calm"])
        if !c.isEmpty { return c }
        for k in imgs.keys.sorted() {
            let s = storyString(imgs[k])
            if !s.isEmpty { return s }
        }
        return base
    }
    /// Current outfit of the lead character (Zeta-style outfits): the player's live value, else the story field.
    private var currentOutfit: String {
        StoryLogic.str(uiStory["current_outfit"]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    /// Painted slot for an outfit: story["character_outfits"][outfit] (case-insensitive key fallback).
    private func outfitSlot(_ outfit: String) -> [String: Any]? {
        let key = outfit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let slots = uiStory["character_outfits"] as? [String: Any] else { return nil }
        if let slot = slots[key] as? [String: Any] { return slot }
        let low = key.lowercased()
        if let hit = slots.keys.first(where: { $0.lowercased() == low }), let slot = slots[hit] as? [String: Any] { return slot }
        return nil
    }
    private func outfitImages(_ outfit: String) -> [String: Any]? {
        guard let imgs = outfitSlot(outfit)?["images"] as? [String: Any], !imgs.isEmpty else { return nil }
        return imgs
    }
    /// Lead sprites for a mood: the current outfit's painted slot when present, else character_images.
    private func leadMoodImages() -> [String: Any] {
        if let o = outfitImages(currentOutfit) { return o }
        return (uiStory["character_images"] as? [String: Any]) ?? [:]
    }
    private var stageArt: StageArt {
        guard autoCharacters, let beat = uiBeat else { return StageArt() }
        _ = images.version
        let mood = storyString(beat["mood"]).isEmpty ? "calm" : storyString(beat["mood"])
        // The lead's character sprite is locked to the story's original base image. Mood and
        // story outfit changes must never silently swap it for another painted picture.
        let baseRef = storyString(uiStory["character_image"])
        let leadRef = baseRef.isEmpty
            ? stageRef(leadMoodImages(), base: "", mood: mood)
            : baseRef
        let lead = ImageStore.uiImage(ref: leadRef, maxPixel: 900)
        // PC `syncGuestStage`: the guest speaking, or whoever just walked in on this beat.
        let speaker = storyString(beat["speaker"]).lowercased()
        let leadName = storyString(uiStory["character_name"]).lowercased()
        let uiGuests = (uiStory["guests"] as? [[String: Any]]) ?? player.guests
        var guest: [String: Any]?
        if !speaker.isEmpty && speaker != leadName {
            guest = uiGuests.first(where: { storyString($0["name"]).lowercased() == speaker })
        }
        if guest == nil, let arr = beat["arrive"] as? [String: Any] {
            let gid = storyString(arr["id"])
            if !gid.isEmpty {
                guest = player.guests.first(where: { storyString($0["id"]) == gid })
            }
        }
        var guestImg: UIImage?
        if let g = guest {
            let gImgs = (g["images"] as? [String: Any]) ?? [:]
            let gref = stageRef(gImgs, base: storyString(g["image"]), mood: mood)
            guestImg = ImageStore.uiImage(ref: gref, maxPixel: 620)
        }
        return StageArt(lead: lead, guest: guestImg)
    }

    private var refreshKey: String {
        let b = player.beat
        return "\(StoryLogic.intVal(b?["ts"]) ?? 0)|\(images.version)|\(StoryLogic.str(b?["speaker"]))|\(StoryLogic.str(b?["mood"]))|\(autoBackgrounds)|\(autoCharacters)|\(currentOutfit)|\(runner.streamingActive)"
    }
    /// Sprite entrance key: beat/speaker/mood only — NOT images.version, so downloading or
    /// repainting any image never replays the sprite rise-in while the reader is on the beat.
    private var stageKey: String {
        let b = player.beat
        return "\(StoryLogic.intVal(b?["ts"]) ?? 0)|\(StoryLogic.str(b?["speaker"]))|\(StoryLogic.str(b?["mood"]))|\(autoCharacters)"
    }
    private var beatStamp: Int { StoryLogic.intVal(player.beat?["ts"]) ?? 0 }
    // MARK: Scene title card / phone unread (Windows announceScene + phone badge)

    private func announceScene(_ stamp: Int) {
        guard stamp != 0, let beat = player.beat else { return }
        let name = sceneLabel(for: beat)
        guard !name.isEmpty else { return }
        let arrName = storyString((beat["arrive"] as? [String: Any])?["name"])
        sceneCard = name
        sceneCardKicker = arrName.isEmpty ? "Scene" : "A new face \u{00B7} \(arrName)"
        sceneCardSeq += 1
        let seq = sceneCardSeq
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { sceneCardVisible = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if sceneCardSeq == seq {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { sceneCardVisible = false }
            }
        }
    }

    private var themMessageCount: Int {
        player.phoneMessages.filter { storyString($0["from"]) == "them" }.count
    }
    private var hasUnreadPhone: Bool {
        player.features["phone"] == true && themMessageCount > phoneSeen
    }
    private func loadPhoneSeen() {
        let map = (UserDefaults.standard.dictionary(forKey: "lantern.phoneSeenMap") as? [String: Int]) ?? [:]
        phoneSeen = map[player.storyID] ?? 0
    }
    private func markPhoneSeen() {
        phoneSeen = themMessageCount
        var map = (UserDefaults.standard.dictionary(forKey: "lantern.phoneSeenMap") as? [String: Int]) ?? [:]
        map[player.storyID] = phoneSeen
        UserDefaults.standard.set(map, forKey: "lantern.phoneSeenMap")
    }

    /// PC `char-in` / `char-pop` / `guest-in`: reset without animation, then let the sprite rise in.
    private func playStageIn() {
        if reduceMotion {
            withoutAnimation { stageIn = true; guestIn = true }
            return
        }
        withoutAnimation {
            stageIn = false
            guestIn = false
        }
        DispatchQueue.main.async {
            withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.42)) {
                stageIn = true
                guestIn = true
            }
        }
    }
    /// Keep the beat box / growing composer pinned to the bottom of the scroll area.
    private func pinBottom(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            withoutAnimation { proxy.scrollTo("story-bottom", anchor: .bottom) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.28) {
            withoutAnimation { proxy.scrollTo("story-bottom", anchor: .bottom) }
        }
    }
    /// Copy for the "writing" pills: the PC engine writes on the desktop, the phone engine on-device.
    private var engineLine: String {
        let onPC = (UserDefaults.standard.string(forKey: "lantern.textEngine") ?? "phone") == "pc"
        if onPC { return "Writing via your PC's cloud pool \u{00B7} usually 1\u{2013}5 s" }
        let file = UserDefaults.standard.string(forKey: "lantern.modelFile") ?? ""
        let name = file.isEmpty ? "on-device model" : file.replacingOccurrences(of: ".gguf", with: "")
        return "On this phone (\(name)) \u{00B7} usually 20\u{2013}40 s"
    }
    private var busyLine: String {
        if !director.status.isEmpty { return director.status }
        if onDevice.busy { return onDevice.status.isEmpty ? "Painting on your phone…" : onDevice.status }
        return ""
    }
    /// Scene chip / scene card label for a beat. Never the story title: the title stays hidden
    /// inside a story, and some openings echo it into `scene_name` (e.g. the tavern's own name).
    private func sceneLabel(for beat: [String: Any]?) -> String {
        let raw = storyString(beat?["scene_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return "" }
        let title = storyString(player.story["title"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty, raw.compare(title, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame {
            return ""
        }
        return raw
    }
    private var sceneName: String { sceneLabel(for: uiBeat) }
    private var avatarText: String {
        let n = (UserDefaults.standard.string(forKey: "lantern.playerName") ?? "Traveler").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "T" : String(n.prefix(1)).uppercased()
    }
    /// The same profile picture stored by ProfileView (lantern.avatar == "photo"), if set.
    private var storyProfilePhoto: UIImage? {
        guard profileAvatar == "photo" else { return nil }
        let f = profileAvatarFile.isEmpty ? "avatar.jpg" : profileAvatarFile
        let path = ImageStore.docs.appendingPathComponent("profile", isDirectory: true)
            .appendingPathComponent(f).path
        return ImageStore.decodedImage(path: path, maxPixel: 96)
    }

    // MARK: Zeta-style extras helpers (atmosphere, outfit paint, event cuts, recap, read-aloud)

    /// Story calendar hour as a fraction: the viewed beat's calendar while browsing history,
    /// else the live story calendar, else the real clock (like the PC does).
    private var storyHour: Double {
        if histIndex != nil, let cal = viewedBeat?["calendar"] as? [String: Any],
           let dt = StoryLogic.calendarDate(cal) {
            let c = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: dt)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60.0
        }
        if let dt = StoryLogic.calendarDate(uiCalendar) {
            let c = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: dt)
            return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60.0
        }
        let c = Calendar(identifier: .gregorian).dateComponents([.hour, .minute], from: Date())
        return Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60.0
    }
    private var atmospherePhase: AtmospherePhase {
        let h = storyHour
        if h >= 5 && h < 7.5 { return .dawn }
        if h >= 7.5 && h < 17 { return .day }
        if h >= 17 && h < 20.5 { return .dusk }
        return .night
    }
    private var atmosphereWeather: WeatherKind {
        var text = ""
        if let b = viewedBeat, let st = b["status"] as? [String: Any], !st.isEmpty {
            text = storyString(st["weather"])
            if text.isEmpty { text = storyString(st["forecast"]) }
        }
        if text.isEmpty {
            let st = uiStatus
            let w = st["weather"] ?? ""
            text = w.isEmpty ? (st["forecast"] ?? "") : w
        }
        let kind = WeatherKind.from(text)
        // Clear night skies get the PC's default firefly drift.
        if kind == .none && atmospherePhase == .night { return .firefly }
        return kind
    }

    // MARK: Ambient soundscape context (PC `detectAmbientKind` inputs)

    /// Location + weather from the viewed beat's status (older turn) or the live story status,
    /// plus the place text the PC detector reads: story `current_scene`, the viewed/last turn's
    /// `scene_name` and `bg_prompt`, and the first 260 characters of its narration.
    private func ambientContext() -> (weather: String, scene: String, location: String) {
        let live = histIndex == nil
        let last: [String: Any]
        if !live, let i = histIndex, i >= 0, i < player.turns.count {
            last = player.turns[i]
        } else {
            last = uiBeat ?? player.turns.last ?? player.beat ?? [:]
        }
        var location = ""
        var weather = ""
        if !live, let st = last["status"] as? [String: Any], !st.isEmpty {
            location = storyString(st["location"])
            let w = storyString(st["weather"])
            weather = w.isEmpty ? storyString(st["forecast"]) : w
        } else {
            let st = uiStatus
            location = st["location"] ?? ""
            let w = st["weather"] ?? ""
            weather = w.isEmpty ? (st["forecast"] ?? "") : w
        }
        let narration = String(storyString(last["narration"]).prefix(260))
        let parts: [String] = [
            storyString(uiStory["current_scene"]),
            storyString(last["scene_name"]),
            storyString(last["bg_prompt"]),
            narration,
        ]
        return (weather: weather, scene: parts.joined(separator: " "), location: location)
    }

    private func ambientUpdate(forceOff: Bool = false) {
        let ctx = ambientContext()
        AmbientSoundscape.shared.setStoryAmbient(forceOff ? false : ambientAudio,
                                                 weather: ctx.weather, scene: ctx.scene, location: ctx.location)
    }

    private var outfitPaintKey: String {
        let b = player.beat
        return "\(player.storyID)|\(StoryLogic.intVal(b?["ts"]) ?? 0)|\(storyString(b?["outfit"]))|\(currentOutfit)|\(images.version)|\(autoCharacters)"
    }
    /// Paint the lead's new outfit once per beat when the beat changes clothes and no slot exists yet.
    private func ensureOutfitPainted() async {
        guard autoCharacters, let beat = player.beat else { return }
        let outfit = storyString(beat["outfit"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !outfit.isEmpty, outfit.lowercased() == currentOutfit.lowercased() else { return }
        if outfitImages(currentOutfit) != nil { return }
        guard ImageStore.shared.canPaint else { return }
        let sid = player.storyID
        let key = "\(sid)|\(outfit.lowercased())"
        guard !outfitRequests.contains(key) else { return }
        outfitRequests.insert(key)
        defer { outfitRequests.remove(key) }
        // The PC's outfit painter needs the beat/story on the PC first: flush the pending push.
        guard await library.pushStoryNow(player.story) else { return }
        guard player.storyID == sid else { return }
        let mood = storyString(beat["mood"]).isEmpty ? "calm" : storyString(beat["mood"])
        let res = await ImageStore.shared.paintCharacter(
            storyID: sid, mood: mood, guestID: nil, force: false,
            draftName: storyString(player.story["character_name"]), draftRole: storyString(player.story["character_role"]),
            draftLook: storyString(player.story["character_look"]), draftStyleID: storyString(player.story["art_style_id"]),
            allowDraft: false, outfit: outfit)
        guard player.storyID == sid, let res else { return }
        applyPaintedOutfit(player, url: res.url, mood: mood, outfit: outfit, serverStory: res.story)
    }
    /// Caption/ref for the "✦ Event cut" chip: the viewed beat's cut, else the newest cut in the story.
    private var eventCutForChip: (ref: String, caption: String)? {
        var hit: [String: Any]?
        if let b = viewedBeat, !storyString(b["event_cut_image"]).isEmpty { hit = b }
        if hit == nil { hit = player.turns.last(where: { !storyString($0["event_cut_image"]).isEmpty }) }
        guard let t = hit else { return nil }
        let ref = storyString(t["event_cut_image"])
        let g = player.gallery.first(where: { storyString($0["image"]) == ref })
        let desc = storyString(g?["description"])
        let title = storyString(g?["title"])
        let cap = !desc.isEmpty ? desc : (!title.isEmpty ? title : storyString(t["event_cut"]))
        return (ref, cap)
    }
    /// Identifies the live beat for once-per-beat side effects (new turn, undo, open, load save).
    private var liveBeatToken: String {
        if runner.streamingActive || (runner.didStreamTokens && streamedStamp != 0 && streamedStamp == beatStamp) {
            return "s|\(player.storyID)|\(runner.streamId)"
        }
        return "\(player.beatSeq)|\(beatStamp)"
    }
    /// After a new beat with an event-cut description, ask the PC to paint it (once per beat).
    /// Event cuts are independent of the background setting (mirrors the PC). The checked token is
    /// only burned when there is nothing to paint or after the cut lands, so a failed sync/request
    /// stays retryable from onAppear / beat / history / app-foreground.
    private func maybePaintEventCut() {
        guard player.beat != nil else { return }
        let token = "\(player.storyID)|\(liveBeatToken)"
        guard cutCheckedToken != token else { return }
        guard let beat = player.beat else { return }
        let cut = storyString(beat["event_cut"]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cut.isEmpty, storyString(beat["event_cut_image"]).isEmpty else {
            cutCheckedToken = token
            return
        }
        guard ImageStore.shared.canPaint else { return }
        let sid = player.storyID
        let ts = StoryLogic.intVal(beat["ts"]) ?? 0
        let key = "\(sid)|\(ts)"
        guard !cutInflight.contains(key) else { return }
        cutInflight.insert(key)
        Task { @MainActor in
            defer { cutInflight.remove(key) }
            // The PC endpoint needs the latest beat/story on the PC: flush the debounced push first.
            guard await library.pushStoryNow(player.story) else { return }
            guard let res = await ImageStore.shared.requestEventCut(storyID: sid, turnTS: ts) else { return }
            guard player.storyID == sid else { return }
            cutCheckedToken = token
            player.addEventCutImage(turnTs: String(ts), url: res.url, description: cut)
            // The PC also returns the fresh gallery; merge it in case the player didn't carry it.
            if let g = res.gallery, !g.isEmpty {
                var updated = player.story
                var gallery = (updated["gallery"] as? [[String: Any]]) ?? []
                let before = gallery.count
                for item in g where !gallery.contains(where: { storyString($0["image"]) == storyString(item["image"]) }) {
                    gallery.append(item)
                }
                if gallery.count != before {
                    updated["gallery"] = gallery
                    player.applyStoryEdit(updated)
                }
            }
            player.save()
        }
    }
    /// Long-story recap: refresh in the background every 8 beats when the PC is reachable.
    private func maybeAutoMemory() {
        guard !memoryBusy, player.turns.count >= 8 else { return }
        let at = StoryLogic.intVal(player.memory?["at_turn"]) ?? 0
        guard player.turns.count - at >= 8 else { return }
        guard ImageStore.shared.canPaint else { return }
        let sid = player.storyID
        memoryBusy = true
        Task { @MainActor in
            defer { memoryBusy = false }
            // The PC writes the recap from its copy of the story: flush the pending push first.
            guard await library.pushStoryNow(player.story) else { return }
            let res = await ImageStore.shared.storyMemory(storyID: sid)
            guard player.storyID == sid, let mem = res.memory else { return }
            player.applyMemory(mem, pinned: res.pinned)
        }
    }

    private var streamDrainKey: String {
        "\(runner.streamingActive)|\(runner.generating)|\(streamReveal.caughtUp)|\(streamFinalReady)|\(player.busy)|\(streamedStamp == beatStamp ? 1 : 0)"
    }

    private var storyContent: some View {
        VStack(alignment: .leading, spacing: 0) {
                    topBar
                    // Windows keeps the calendar/status HUD visible while the player types.
                    calendarAndStatus
                    if let cut = eventCutForChip {
                        Button {
                            lightbox = LightboxItem(ref: cut.ref, caption: cut.caption)
                        } label: {
                            HStack(spacing: 5) {
                                Text("\u{2726}").font(.caption)
                                Text("Event cut").font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white.opacity(0.95))
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .glassCapsule(tint: accent, tintOpacity: 0.30, border: accent.opacity(0.45),
                                          shadowOpacity: 0.2, shadowRadius: 10, shadowY: 4)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .padding(.horizontal, 14).padding(.top, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("event-cut-chip")
                        .accessibilityLabel("Event cut")
                    }
                    if !busyLine.isEmpty { paintingPill.padding(.horizontal, 14).padding(.top, 6) }
                    if sceneCardVisible && !inputFocused {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sceneCardKicker.uppercased())
                                .font(.caption2.weight(.bold)).tracking(1.4).foregroundStyle(accent)
                            Text(sceneCard)
                                .font(.headline.weight(.semibold)).foregroundStyle(.white)
                                .lineLimit(2)
                        }
                        .padding(.horizontal, 18).padding(.vertical, 12)
                        .glassSurface(radius: 18, tintOpacity: 0.62, border: Color.white.opacity(0.10),
                                      shadowOpacity: 0.34, shadowRadius: 20, shadowY: 10, topHighlight: true)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 12)
                        .transition(.opacity)
                    }
                    // PC dialogue-box behaviour: the beat sits at the bottom just above the composer
                    // (bottom-anchored, scrolling up only when it's taller than the space), and the
                    // bottom is re-pinned when the keyboard opens or the box grows.
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 10) {
                                content
                                errorArea
                                Color.clear.frame(height: 1).id("story-bottom")
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14)
                            .padding(.top, 12)
                            .padding(.bottom, 10)
                            .dismissKeyboardOnTap()
                        }
                        .defaultScrollAnchor(.bottom)
                        // The dialogue box is fixed-size: don't let drags bounce/shift it when the
                        // beat already fits. Scrolling only engages when the text really overflows.
                        .scrollBounceBehavior(.basedOnSize)
                        .scrollDismissesKeyboard(.immediately)
                        .onAppear { pinBottom(proxy) }
                        .onChange(of: inputFocused) { _, focused in
                            if focused { pinBottom(proxy) } else { pinBottom(proxy) }
                        }
                        .onChange(of: actionText) { _, _ in
                            if inputFocused { pinBottom(proxy) }
                        }
                        .onChange(of: beatStamp) { _, _ in pinBottom(proxy) }
                        .onChange(of: player.busy) { _, _ in pinBottom(proxy) }
                        .onChange(of: hasPending) { _, _ in pinBottom(proxy) }
                    }
                    bottomBar
                }
        .onChange(of: noSpeakerPage) { _, dim in
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.38)) {
                noSpeakerDim = dim
            }
        }
    }

    private var animatedDimOverlay: some View {
        noSpeakerDimOverlay
            .opacity(noSpeakerDim ? 1 : 0)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    var body: some View {
        withErrorAndPhone
            .sheet(isPresented: $showBacklog) { BacklogView(player: player).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showPhone) { PhoneView(player: player, runner: runner).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showSaves) { SavesView(player: player).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showSettings) { StorySettingsView(player: player, runner: runner, inStory: $inStory).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showScene) { SceneSettingsView(player: player, library: library).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showMenu) { gameMenu.noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showGallery) { GallerySheetView(player: player).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showSheet) { CharacterSheetView(player: player, library: library).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showTimeline) { TimelineSheetView(player: player).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showMusic) { StoryMusicSheet(music: music, player: player).noImplicitAnimations().glassSheet() }
            .sheet(isPresented: $showEpisode) { StoryEpisodeSheet(player: player, library: library).noImplicitAnimations().glassSheet() }
            .fullScreenCover(item: $lightbox) { item in
                CutLightboxView(item: item).noImplicitAnimations()
            }
    }

    private var storySurface: some View {
        GeometryReader { geo in
            ZStack {
                backdrop(geo)
                narrationDimmedStage
                animatedDimOverlay
                storyContent
            }
            .dismissKeyboardOnTap()
        }
    }

    private var surfaceWithLifecycle: some View {
        storySurface
            .task(id: refreshKey) {
                guard !runner.streamingActive else { return }
                director.refresh(player: player, beat: player.beat,
                                 allowBackground: autoBackgrounds, allowCharacter: autoCharacters)
            }
            // Auto outfit repainting is intentionally disabled: it changed the character's image
            // without the player asking. Manual repaints in the character panel still work.
            .onAppear {
                playStageIn()
                noSpeakerDim = noSpeakerPage
                ensureReadStateLoaded()
                let autoModel = (player.story["model_auto"] as? Bool) == true
                ImageStore.shared.warmPCModel(storyModel: autoModel ? "" : storyString(player.story["model"]))
                loadPhoneSeen()
                announceScene(beatStamp)
                music.sync(story: player.story)
                if runner.streamingActive {
                    if histIndex == nil { bubblePage = 999 }
                    textCache.resetStreamChunks()
                    if runner.generating {
                        if streamBaseStory == nil { streamBaseStory = player.story }
                        streamReveal.reset()
                        syncStreamReveal()
                    } else {
                        runner.cancelStream()
                        streamedStamp = 0
                        streamReveal.reset()
                    }
                }
                ambientUpdate()
                maybePaintEventCut()
                maybeAutoMemory()
            }
            .onChange(of: stageKey) { _, _ in
                if !runner.streamingActive { playStageIn() }
            }
            .onChange(of: player.storyID) { oldID, newID in
                // Branching keeps the same StoryScreenView alive: drop transient UI from the old story.
                guard !newID.isEmpty, newID != oldID else { return }
                actionText = ""
                pendingTyped = nil
                histIndex = nil
                bubblePage = 0
                quickExpanded = false
                cutCheckedToken = ""
                runner.cancelStream()
                streamedStamp = 0
                streamBaseStory = nil
                streamReveal.reset()
                bubblePage = 0
                ideaChips = []
                ideasBusy = false
                music.stop()
                music.sync(story: player.story, force: true)
                loadPhoneSeen()
                loadReadState(for: newID)
                ensureReadStateLoaded()
            }
    }

    private var withStreamEvents: some View {
        surfaceWithLifecycle
            .onChange(of: runner.streamNarration) { _, _ in
                syncStreamReveal()
            }
            .onChange(of: runner.streamDialogue) { _, _ in
                syncStreamReveal()
            }
            .onChange(of: runner.streamingActive) { _, active in
                textCache.resetStreamChunks()
                if active {
                    if histIndex == nil { bubblePage = 999 }
                    streamBaseStory = player.story
                    streamReveal.reset()
                    syncStreamReveal()
                } else {
                    streamBaseStory = nil
                }
            }
            .onChange(of: streamDrainKey) { _, _ in
                // Only hand off to the final beat once the real beat is installed AND its text has
                // finished revealing - otherwise falling back early flashes the previous/next beat.
                if runner.streamingActive && streamFinalReady && streamReveal.caughtUp {
                    runner.streamingActive = false
                    streamBaseStory = nil
                    // If the reader watched the stream finish on the live beat, mark its pages read so
                    // the hand-off to the final beat never replays a second typing animation. If they
                    // stepped back to an earlier beat instead, leave it unread: stepping forward later
                    // types it out.
                    if histIndex == nil, let b = player.beat { markBeatRead(b) }
                    if streamedStamp != 0 {
                        playStageIn()
                        announceScene(streamedStamp)
                        ambientUpdate()
                        maybePaintEventCut()
                        maybeAutoMemory()
                    }
                }
            }
            .onChange(of: player.beatSeq) { _, _ in
                if histIndex != nil { histIndex = nil }
                runner.cancelStream()
                streamedStamp = 0
                streamBaseStory = nil
                streamReveal.reset()
                textCache.resetStreamChunks()
                // Keep following the tail if the final beat lands while the stream is still draining.
                bubblePage = runner.streamingActive ? 999 : 0
                ideaChips = []
                quickExpanded = false
                maybePaintEventCut()
                maybeAutoMemory()
            }
    }

    private var withBeatEvents: some View {
        withStreamEvents
            .onChange(of: ambientAudio) { _, _ in ambientUpdate() }
            .onChange(of: histIndex) { _, _ in
                ambientUpdate()
                maybePaintEventCut()
                maybeAutoMemory()
            }
            .onChange(of: scenePhase) { _, phase in
                guard phase == .active else { return }
                if ambientAudio { ambientUpdate() }
                maybePaintEventCut()
                maybeAutoMemory()
            }
            .onDisappear {
                // The PC soundscape only plays in-game: silence it when the story screen closes.
                ambientUpdate(forceOff: true)
                music.stop()
                speech.stop()
                streamReveal.reset()
            }
            .onChange(of: beatStamp) { _, stamp in
                pendingTyped = nil
                quickExpanded = false
                if runner.streamingActive {
                    // The streamed beat is already on screen: retarget the reveal to the final
                    // normalised text (continuity from the already-shown count), stay on its last
                    // page, and defer new-beat side effects until typing settles. If the reader
                    // stepped back to an earlier beat while it was typing, keep them there.
                    streamedStamp = stamp
                    // Follow the tail unless the reader paged back inside this streaming beat.
                    if histIndex == nil && bubblePage >= 999 { bubblePage = 999 }
                    music.sync(story: player.story)
                    syncStreamReveal()
                    return
                }
                // A new/undone live beat always returns the reader to "Latest" in normal mode.
                if histIndex != nil { histIndex = nil }
                streamedStamp = 0
                bubblePage = 0
                ideaChips = []
                music.sync(story: player.story)
                announceScene(stamp)
                ambientUpdate()
                maybePaintEventCut()
                maybeAutoMemory()
            }
    }

    private var withErrorAndPhone: some View {
        withBeatEvents
            .onChange(of: player.error) { _, err in
                // A failed send restores the typed line so it doesn't have to be retyped.
                if err != nil, let t = pendingTyped, actionText.isEmpty { actionText = t }
                pendingTyped = nil
                // A failed/empty streamed reply never installs a final beat: drop the frozen
                // partial stream so the screen returns to the real last beat instead of sticking
                // in a half-typed state.
                if err != nil, runner.streamingActive, !runner.generating, !player.busy, !streamFinalReady {
                    runner.cancelStream()
                    streamBaseStory = nil
                    streamedStamp = 0
                    streamReveal.reset()
                }
            }
            .onChange(of: showPhone) { _, _ in
                // Mark seen on open AND close: a text that arrives while the sheet is open was already read.
                markPhoneSeen()
            }
    }

    // MARK: Backdrop

    private func backdrop(_ geo: GeometryProxy) -> some View {
        ZStack {
            LanternBackdrop(mood: theme == "gray" ? "gray" : (theme == "black" ? "black" : backdropMood),
                            palette: storyColors ? ((player.story["palette"] as? [String]) ?? []) : [])
            if let ui = bgImage {
                GeometryReader { g in
                    DriftingImage(image: ui, width: g.size.width, height: g.size.height,
                                  enabled: bgMotion && !reduceMotion, bloom: weatherFx)
                }
                .ignoresSafeArea()
                // PC `.bg-vignette` parity: radial edge falloff + linear top/bottom shade.
                ZStack {
                    EllipticalGradient(stops: [
                        .init(color: Color.clear, location: 0.42),
                        .init(color: Color(red: 4 / 255.0, green: 4 / 255.0, blue: 10 / 255.0).opacity(0.55), location: 1.0)
                    ], center: UnitPoint(x: 0.5, y: 0.4), startRadiusFraction: 0, endRadiusFraction: 1.0)
                    LinearGradient(stops: [
                        .init(color: Color(red: 5 / 255.0, green: 5 / 255.0, blue: 12 / 255.0).opacity(0.55), location: 0.0),
                        .init(color: Color.clear, location: 0.18),
                        .init(color: Color.clear, location: 0.52),
                        .init(color: Color(red: 5 / 255.0, green: 5 / 255.0, blue: 12 / 255.0).opacity(0.86), location: 1.0)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .ignoresSafeArea()
            }
            // Zeta-style atmosphere: time-of-day tint + procedural weather (profile `weatherFx`).
            if weatherFx {
                AtmosphereOverlay(phase: atmospherePhase, weather: atmosphereWeather,
                                  animate: bgMotion && !reduceMotion)
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        // Full-bleed: the palette/background must paint under the home-indicator safe area too,
        // otherwise the bottom inset shows as a black bar behind the composer.
        .ignoresSafeArea()
    }

    /// PC `.char-stage`: full-screen layer, sprites bottom-aligned with their feet at the bottom
    /// edge (6 px gap), lead centred and nearly screen height; when a guest shares the stage the
    /// lead shifts left and shrinks a little and the guest stands bottom-right.
    private var characterStage: some View {
        let art = stageArt
        return GeometryReader { g in
            let bottomGap: CGFloat = 6
            let h = max(1, g.size.height - bottomGap)
            let hasGuest = art.guest != nil
            ZStack(alignment: .bottom) {
                if let lead = art.lead {
                    Image(uiImage: lead)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: g.size.width * (hasGuest ? 0.80 : 0.96),
                               maxHeight: h * (hasGuest ? 0.90 : 0.88))
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.5), radius: 16, x: 0, y: 10)
                        .offset(x: hasGuest ? -g.size.width * 0.19 : 0)
                        .offset(y: stageIn ? 0 : 10)
                        .scaleEffect(stageIn ? 1 : (hasGuest ? 0.93 * 0.98 : 0.98))
                        .opacity(stageIn ? 1 : 0.35)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
                if let guest = art.guest {
                    Image(uiImage: guest)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: g.size.width * 0.56, maxHeight: h * 0.93)
                        .compositingGroup()
                        .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .offset(x: guestIn ? g.size.width * 0.01 : g.size.width * 0.12)
                        .scaleEffect(guestIn ? 1 : 0.96, anchor: .bottomTrailing)
                        .opacity(guestIn ? 1 : 0)
                }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .bottom)
            .padding(.bottom, bottomGap)
            .clipped()
        }
        .ignoresSafeArea(edges: .bottom)
        .allowsHitTesting(false)
    }

    /// Leave the story with a zoom + fade (ContentView animates the start screen back in).
    private func closeStory() {
        inputFocused = false
        speech.stop()
        music.stop()
        withAnimation(.easeInOut(duration: 0.36)) { inStory = false }
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 6) {
            circleButton("line.3.horizontal", id: "story-menu", action: { showMenu = true })
            // Leaving is allowed even while the next beat is still being written.
            circleButton("house", id: "story-home", action: { closeStory() })
            if sceneName.isEmpty {
                Spacer(minLength: 0)
            } else {
                HStack(spacing: 5) {
                    Circle().fill(accent).frame(width: 6, height: 6)
                    Text(sceneName).font(.caption2.weight(.semibold)).foregroundStyle(Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.82))
                        .lineLimit(1).truncationMode(.tail)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .glassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.09), shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .layoutPriority(-1)
            }
            Button {
                onOpenProfile()
            } label: {
                ZStack {
                    if let img = storyProfilePhoto {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        Circle().fill(LinearGradient(colors: [accent, accent.opacity(0.72)],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                        Text(avatarText).font(.system(size: 13, weight: .bold)).foregroundStyle(.white)
                    }
                }
                .frame(width: 32, height: 32)
                .clipShape(Circle())
                .overlay(Circle().strokeBorder(Color.white.opacity(0.20), lineWidth: 1))
                .shadow(color: .black.opacity(0.28), radius: 6, y: 3)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Profile and settings")
            .accessibilityIdentifier("story-profile")
            .fixedSize()
            if player.features["phone"] == true {
                circleButton("message.fill", id: "story-phone", action: { showPhone = true })
                    .overlay(alignment: .topTrailing) {
                        if hasUnreadPhone {
                            Circle().fill(accent).frame(width: 8, height: 8)
                                .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1.5))
                                .offset(x: 1, y: -1)
                        }
                    }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 6)
    }

    private func circleButton(_ name: String, id: String, action: @escaping () -> Void, disabled: Bool = false) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(disabled ? 0.38 : 0.86))
                .glassCircle(size: 32, border: Color.white.opacity(disabled ? 0.06 : 0.10))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
        .fixedSize()
        .accessibilityIdentifier(id)
    }

    // MARK: Calendar card + status chips

    private var calendarAndStatus: some View {
        let cal = uiCalendar
        let chipDate = calendarCard(cal)
        let st = uiStatus
        let chips = StoryLogic.storyFeatures(uiStory)["status"] == true ? StoryLogic.statusKeys.compactMap { k -> (String, String)? in
            let v = st[k] ?? ""
            return v.isEmpty ? nil : (k, v)
        } : []
        let se = uiSuddenEvent
        return Group {
            if chipDate || !chips.isEmpty || se != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if chipDate { calendarCardView(cal) }
                        if let se { suddenEventCard(se) }
                        ForEach(Array(chips.enumerated()), id: \.offset) { item in
                            HStack(spacing: 4) {
                                Image(systemName: iconFor(item.element.0)).font(.caption2)
                                Text(item.element.1).font(.caption.weight(.semibold)).lineLimit(1)
                            }
                            .foregroundStyle(.white.opacity(0.9))
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .glassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.09), shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
                        }
                    }
                    .padding(.horizontal, 12)
                }
                .padding(.top, 8)
            }
        }
    }

    private func calendarCard(_ cal: [String: Any]?) -> Bool {
        StoryLogic.calendarDate(cal) != nil
    }

    private func calendarCardView(_ cal: [String: Any]?) -> some View {
        let parts = calendarParts(cal)
        return HStack(spacing: 8) {
            Image(systemName: "calendar").font(.footnote.weight(.semibold))
                .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(LinearGradient(colors: [accent, accent.opacity(0.82)], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: accent.opacity(0.35), radius: 6, x: 0, y: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(parts.0).font(.caption.weight(.bold)).foregroundStyle(.white)
                HStack(spacing: 6) {
                    Text(parts.1).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(parts.2).font(.system(size: 9, weight: .bold)).tracking(0.5)
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(accent.opacity(0.15)))
                        .overlay(Capsule().stroke(accent.opacity(0.34), lineWidth: 1))
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 7)
        .glassSurface(radius: 14, tint: Color(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 20.0 / 255.0),
                      tintOpacity: 0.58, border: Color.white.opacity(0.10),
                      shadowOpacity: 0.3, shadowRadius: 14, shadowY: 8, topHighlight: true)
        .appearRise(distance: -6, scale: 0.99)
    }

    private func calendarParts(_ cal: [String: Any]?) -> (String, String, String) {
        guard let dt = StoryLogic.calendarDate(cal) else { return ("", "", "") }
        let c = Calendar(identifier: .gregorian).dateComponents([.month, .day, .hour, .minute], from: dt)
        let monthsShort = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]
        let mo = monthsShort[(((c.month ?? 1) - 1) % 12 + 12) % 12]
        let h24 = c.hour ?? 0
        let h12 = h24 % 12 == 0 ? 12 : h24 % 12
        let ampm = h24 < 12 ? "AM" : "PM"
        let time = "\(h12):\(String(format: "%02d", c.minute ?? 0)) \(ampm)"
        let phase = StoryLogic.partOfDay(h24).uppercased()
        return ("\(mo) \(c.day ?? 1)", time, phase)
    }

    private func suddenEventCard(_ se: [String: Any]) -> some View {
        let goal = storyString(se["goal"])
        let gname = storyString(se["gauge_name"]).isEmpty ? "Progress" : storyString(se["gauge_name"])
        let cur = max(0, min(100, StoryLogic.intVal(se["current"]) ?? 0))
        let tgt = max(1, StoryLogic.intVal(se["target"]) ?? 100)
        let status = storyString(se["status"]).isEmpty ? "active" : storyString(se["status"])
        let frac = max(0, min(1, Double(cur) / Double(tgt)))
        let turns = max(0, StoryLogic.intVal(se["turns_left"]) ?? 0)
        let outcome = storyString(se["outcome"])
        let sub: String = status == "active"
            ? "\(gname) \(cur)/\(tgt) \u{00B7} \(turns) turn\(turns == 1 ? "" : "s") left"
            : ((status == "won" ? "Achieved" : (status == "lost" ? "Failed" : status.capitalized)) + (outcome.isEmpty ? "" : " \u{2014} " + outcome))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Image(systemName: status == "won" ? "checkmark.circle.fill" : (status == "lost" ? "xmark.circle.fill" : "target"))
                    .font(.caption2.weight(.bold)).foregroundStyle(accent)
                Text(goal).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            }
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(accent.opacity(0.9)).frame(width: max(4, geo.size.width * frac))
                }
            }
            .frame(width: 150, height: 5)
            Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.78)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .glassSurface(radius: 14, tint: Color(red: 12.0 / 255.0, green: 12.0 / 255.0, blue: 20.0 / 255.0),
                      tintOpacity: 0.58, border: Color.white.opacity(0.10),
                      shadowOpacity: 0.3, shadowRadius: 14, shadowY: 8, topHighlight: true)
    }

    private func iconFor(_ key: String) -> String {
        switch key {
        case "location": return "mappin.and.ellipse"
        case "weather": return "cloud.sun"
        case "money": return "banknote"
        case "condition": return "heart"
        case "mood": return "face.smiling"
        case "pose": return "figure.stand"
        case "goal": return "target"
        case "thought": return "bubble.left"
        default: return "heart"
        }
    }

    private var paintingPill: some View {
        HStack(spacing: 8) {
            ProgressView().tint(accent)
            Text(busyLine).font(.caption).foregroundStyle(.white.opacity(0.9))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .glassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.09), shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
    }

    // MARK: Main content (choices + narration box)

    @ViewBuilder
    private var content: some View {
        if let beat = viewedBeat {
            let live = histIndex == nil
            if live, choicesModeActive, let choices = beat["choices"] as? [String], !choices.isEmpty {
                if quickChoices && choices.count >= 2 && !quickExpanded {
                    quickChoicesView(choices)
                } else {
                    choicesView(choices)
                }
            }
            ZStack(alignment: .topTrailing) {
                boxView(beat, instant: false)
                beatActionsRow
                    .offset(y: -28)
            }
            .background(TypingFinishWatcher(hub: typingHub, key: currentRevealKey(beat)) { markCurrentPageRead() })
            if live && hasPending && !player.busy {
                dicePanel
                .padding(.top, 2)
            }
        } else {
            openingButton
        }
    }

    // MARK: Read tracking + unread beat typing

    private func beatReadSig(_ beat: [String: Any]) -> String {
        let raw = [StoryLogic.str(beat["narration"]), StoryLogic.str(beat["dialogue"]),
                   StoryLogic.str(beat["player_say"]), StoryLogic.str(beat["speaker"])].joined(separator: "\u{1F}")
        var h: UInt64 = 5381
        for b in raw.utf8 { h = (h &* 33) &+ UInt64(b) }
        return String(h, radix: 16)
    }

    /// Content-aware read key: includes the beat's text signature and page count, so edited /
    /// regenerated beats and re-paginated pages are not mistaken for already-read pages.
    private func pageReadKey(_ beat: [String: Any], _ page: Int) -> String {
        let stamp = StoryLogic.intVal(beat["ts"]) ?? 0
        let n = max(1, bubblePages(for: beat).count)
        let p = max(0, min(page, n - 1))
        return "\(stamp)|\(beatReadSig(beat))|\(n)|\(p)"
    }

    private func isPageRead(_ beat: [String: Any], _ page: Int) -> Bool {
        if (beat["_streaming"] as? Bool) == true { return false }
        if !readInitialized || readStoryID != player.storyID { return true }
        return readPages.contains(pageReadKey(beat, page))
    }

    private func persistReadPages() {
        let sid = player.storyID
        guard !sid.isEmpty else { return }
        let d = UserDefaults.standard
        d.set(true, forKey: "lantern.readv2Tracked.\(sid)")
        d.set(Array(readPages), forKey: "lantern.readv2Pages.\(sid)")
        d.removeObject(forKey: "lantern.readTracked.\(sid)")
        d.removeObject(forKey: "lantern.readPages.\(sid)")
    }

    private func loadReadState(for sid: String) {
        guard !sid.isEmpty else { return }
        let d = UserDefaults.standard
        let tracked = d.bool(forKey: "lantern.readv2Tracked.\(sid)")
        readPages = tracked ? Set(d.stringArray(forKey: "lantern.readv2Pages.\(sid)") ?? []) : []
        readInitialized = tracked
        readStoryID = sid
    }

    /// First time a story is seen after this feature shipped, treat all existing beats as read
    /// (don't replay old stories); from then on only newly arrived unread beats animate.
    private func ensureReadStateLoaded() {
        let sid = player.storyID
        guard !sid.isEmpty else { return }
        if readStoryID != sid { loadReadState(for: sid) }
        if !readInitialized {
            var set = readPages
            for t in player.turns {
                let n = max(1, bubblePages(for: t).count)
                for i in 0..<n { set.insert(pageReadKey(t, i)) }
            }
            readPages = set
            readInitialized = true
            persistReadPages()
        }
    }

    private func markPageRead(_ beat: [String: Any], _ page: Int) {
        if (beat["_streaming"] as? Bool) == true { return }
        let k = pageReadKey(beat, page)
        if readPages.contains(k) { return }
        readPages.insert(k)
        persistReadPages()
    }

    private func markBeatRead(_ beat: [String: Any]) {
        if (beat["_streaming"] as? Bool) == true { return }
        let n = max(1, bubblePages(for: beat).count)
        var changed = false
        for i in 0..<n {
            let k = pageReadKey(beat, i)
            if !readPages.contains(k) { readPages.insert(k); changed = true }
        }
        if changed { persistReadPages() }
    }

    private func markCurrentPageRead() {
        guard let beat = viewedBeat else { return }
        if (beat["_streaming"] as? Bool) == true { return }
        if histIndex == nil && runner.streamingActive { return }
        let pages = bubblePages(for: beat)
        guard !pages.isEmpty else { return }
        let page = min(max(0, bubblePage), pages.count - 1)
        markPageRead(beat, page)
    }

    // MARK: History paging (the bubble arrows handle both bubble pages and earlier beats)

    private func stepHistory(_ delta: Int, landingLastPage: Bool = false) {
        let n = player.turns.count
        // While the next beat is still streaming, "live" is a virtual slot after the saved turns,
        // so stepping back from the typing beat lands on the previous saved turn and stepping
        // forward from there returns to the live stream.
        let streaming = runner.streamingActive
        let liveIdx = streaming ? n : n - 1
        guard liveIdx > 0 || n > 1 else { return }
        let cur = min(liveIdx, max(0, histIndex ?? liveIdx))
        let target = min(liveIdx, max(0, cur + delta))
        if target == cur { return }
        actionText = ""
        inputFocused = false
        withoutAnimation {
            bubblePage = landingLastPage ? 999 : 0
            histIndex = target >= liveIdx ? nil : target
        }
    }

    private func choicesView(_ choices: [String]) -> some View {
        VStack(spacing: 8) {
            ForEach(Array(choices.enumerated()), id: \.offset) { item in
                Button {
                    actionText = ""
                    inputFocused = false
                    player.sendAction(item.element, using: runner, isChoice: true)
                } label: {
                    HStack(spacing: 10) {
                        Text("\(item.offset + 1)")
                            .font(.caption.weight(.bold)).foregroundStyle(accent)
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(accent.opacity(0.2)))
                            .overlay(Circle().stroke(accent.opacity(0.4), lineWidth: 1))
                        Text(item.element)
                            .font(.subheadline.weight(.medium)).foregroundStyle(Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.88))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 11)
                    .glassSurface(radius: 15, tintOpacity: 0.48, border: Color.white.opacity(0.09),
                                  shadowOpacity: 0.22, shadowRadius: 10, shadowY: 6)
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(busyNow)
                .appearRise(delay: Double(item.offset) * 0.05)
            }
        }
    }

    /// Quick! two-button mode (profile `quickChoices`): the first two choices become two large
    /// buttons; "More choices (N)" reveals the standard numbered list. The composer below stays.
    private func quickChoicesView(_ choices: [String]) -> some View {
        let picks = Array(choices.prefix(2))
        return VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(picks.enumerated()), id: \.offset) { item in
                    Button {
                        actionText = ""
                        inputFocused = false
                        player.sendAction(item.element, using: runner, isChoice: true)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(item.offset + 1)")
                                .font(.caption.weight(.bold)).foregroundStyle(accent)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(accent.opacity(0.2)))
                                .overlay(Circle().stroke(accent.opacity(0.4), lineWidth: 1))
                            Text(item.element)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.94))
                                .multilineTextAlignment(.leading)
                                .lineLimit(5)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, minHeight: 86, alignment: .topLeading)
                        .glassSurface(radius: 16, tint: accent, tintOpacity: 0.16, border: accent.opacity(0.30),
                                      shadowOpacity: 0.24, shadowRadius: 12, shadowY: 6, topHighlight: true)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(busyNow)
                    .accessibilityIdentifier("quick-choice-\(item.offset + 1)")
                    .appearRise(delay: Double(item.offset) * 0.05)
                }
            }
            if choices.count > 2 {
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { quickExpanded = true }
                } label: {
                    Text("More choices (\(choices.count - 2))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .glassCapsule(tintOpacity: 0.32, border: Color.white.opacity(0.09),
                                      shadowOpacity: 0.14, shadowRadius: 8, shadowY: 3)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("quick-more")
            }
        }
    }

    private func pageSpeakerLabel(say: String, narr: String, dialogue: String, beat: [String: Any]) -> String? {
        if !say.isEmpty { return playerSpeakerName }
        let charSpeaker = storyString(beat["speaker"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !charSpeaker.isEmpty && (!narr.isEmpty || !dialogue.isEmpty) { return charSpeaker }
        return nil
    }

    /// True when the page on screen has no name tag (narration / action only): drop the glass
    /// bubble and dim the stage + top/bottom edges, matching Windows.
    private var noSpeakerPage: Bool {
        guard let beat = viewedBeat else { return false }
        let pages = bubblePages(for: beat)
        guard !pages.isEmpty else { return true }
        let streamingLive = histIndex == nil && runner.streamingActive
        let page = currentBubblePage(pages.count, streamingLive: streamingLive)
        let pg = pages[page]
        return pageSpeakerLabel(say: storyString(pg.say), narr: storyString(pg.narration),
                                dialogue: storyString(pg.dialogue), beat: beat) == nil
    }

    /// Character sprite with the narration-only dim applied as an animatable modifier.
    /// `colorMultiply` darkens every pixel proportionally (highlights + shadows), so the whole
    /// sprite dims evenly and stays fully opaque (opacity-based dim made it see-through).
    private var narrationDimmedStage: some View {
        characterStage
            .colorMultiply(noSpeakerDim ? Color(white: 0.86) : Color.white)
            .saturation(noSpeakerDim ? 0.94 : 1)
            .modifier(StagePresenceModifier(hidden: playerLineOnScreen))
    }

    private var noSpeakerDimOverlay: some View {
        LinearGradient(stops: [
            .init(color: Color.black.opacity(0.16), location: 0.0),
            .init(color: Color.clear, location: 0.28),
            .init(color: Color.clear, location: 0.60),
            .init(color: Color.black.opacity(0.26), location: 1.0)
        ], startPoint: .top, endPoint: .bottom)
    }

    private func boxView(_ beat: [String: Any], instant: Bool = false) -> some View {
        let isStreaming = (beat["_streaming"] as? Bool) == true
        let pages = bubblePages(for: beat)
        let pageCount = pages.count
        let streamingLive = histIndex == nil && runner.streamingActive
        let page = currentBubblePage(pageCount, streamingLive: streamingLive)
        // Typewriter only for text the reader hasn't seen yet: read pages show instantly, an
        // unread beat/page (including one the AI finished while the reader was on an earlier beat)
        // types out when reached. Streaming partials use StreamRevealModel instead.
        let pageRead = !streamingLive && isPageRead(beat, page)
        let speed = (instant || isStreaming || pageRead) ? "instant" : textSpeed
        let liveIdx = max(0, runner.streamingActive ? player.turns.count : player.turns.count - 1)
        let curBeat = min(liveIdx, max(0, histIndex ?? liveIdx))
        let canPrev = page > 0 || curBeat > 0
        let canNext = page < pageCount - 1 || curBeat < liveIdx
        // While a beat is typing out, the arrows stay live so either one can skip the animation.
        let canSkip = typingHub.isAnimating
        let prevEnabled = canPrev || canSkip
        let nextEnabled = canNext || canSkip
        let pg = pages[page]
        let pgSay = storyString(pg.say)
        let pgNarr = storyString(pg.narration)
        let pgDialogue = storyString(pg.dialogue)
        // Player keeps a name tag with just their character name (no "You" prefix, no custom
        // player image); a character name tag shows only when that character speaks/narrates.
        let label: String? = pageSpeakerLabel(say: pgSay, narr: pgNarr, dialogue: pgDialogue, beat: beat)
        let hideBubble = label == nil
        return VStack(alignment: .leading, spacing: 0) {
            // Name tab straddles the bubble's top edge (half on, half off), Zeta-style; no profile
            // picture. Undo/redo live just above the text input under the story.
            if let label = label {
                speakerTab(label)
                    .accessibilityIdentifier(label == playerSpeakerName ? "player-chip" : "speaker-chip")
                    .padding(.leading, 16)
                    .padding(.bottom, -12)
                    .beatEntrance(token: "speaker|\(player.storyID)|\(liveBeatToken)|\(label)",
                                  distance: 4, scale: 0.94, delay: 0.03, anchor: .leading)
                    .zIndex(2)
            }
            VStack(alignment: .leading, spacing: 0) {
                // One clamped bubble at a time. Tapping the bubble moves forward only; the small
                // arrows in its bottom-right corner go back / forward through the rest of the text.
                bubblePageView(page, pages: pages, beat: beat, speed: speed)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: hideBubble ? Color.black.opacity(0.75) : Color.clear, radius: 8, x: 0, y: 2)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded {
                        // Tap = forward only (never backwards); the arrows handle both ways.
                        handleBubbleTap(page: page, pageCount: pageCount)
                    })
                Spacer(minLength: 0)
                // Apple Music-style solid rounded play triangles: always present; grayed out
                    // (and disabled) when there is no previous/next page or beat, optically centred,
                    // 56x44 touch target.
                    HStack(spacing: 0) {
                        Button {
                            if typingHub.isAnimating { typingHub.skipAll(); return }
                            if page > 0 { withoutAnimation { bubblePage = page - 1 } }
                            else { stepHistory(-1, landingLastPage: true) }
                        } label: {
                            PlayTriangleGlyph(pointingRight: false)
                                .opacity(prevEnabled ? 1 : 0.38)
                                .offset(x: -1)
                                .frame(width: 56, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BrightPressButtonStyle())
                        .disabled(!prevEnabled)
                        .accessibilityLabel(page > 0 ? "Previous bubble" : "Previous beat")
                        .accessibilityIdentifier("bubble-prev")
                        Spacer(minLength: 0)
                        Button {
                            if typingHub.isAnimating { typingHub.skipAll(); return }
                            if page < pageCount - 1 {
                                let next = page + 1
                                withoutAnimation { bubblePage = (streamingLive && next >= pageCount - 1) ? 999 : next }
                            } else { stepHistory(1) }
                        } label: {
                            PlayTriangleGlyph(pointingRight: true)
                                .opacity(nextEnabled ? 1 : 0.38)
                                .offset(x: 1)
                                .frame(width: 56, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(BrightPressButtonStyle())
                        .disabled(!nextEnabled)
                        .accessibilityLabel("Next bubble")
                        .accessibilityIdentifier("bubble-next")
                    }
                .padding(.top, 0)
                .padding(.bottom, 7)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, -7)
            }
            .padding(.horizontal, 18).padding(.top, 20).padding(.bottom, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Fixed height for every beat: comfortable, stable, never jumps when text length changes.
            .frame(height: bubbleBoxHeight, alignment: .topLeading)
            .clipped()
            // Empty area of the fixed-height bubble is tappable too (text has its own gesture).
            .background(Color.clear.contentShape(Rectangle()).onTapGesture {
                handleBubbleTap(page: page, pageCount: pageCount)
            })
            .background {
                if !hideBubble {
                    DialogueGlassBackground(boxOpacity: boxOpacity)
                }
            }
            // New beat or next bubble page: glide up softly. No opacity/scale pop here because fading
            // a live Material makes the glass flash; a tiny lift keeps the backdrop stable and smooth.
            .beatEntrance(token: "box|\(player.storyID)|\(liveBeatToken)",
                          distance: 12, scale: 0.992, anchor: .bottom, fade: false)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Page order matches the PC buildBeatPages flow: player spoken line first, then all narration
    /// chunks in reading order, then the character's spoken dialogue (the last narration chunk shares
    /// a page with the first dialogue chunk when both exist). Never dialogue before narration.
    private func bubblePages(for beat: [String: Any]) -> [(say: String?, narration: String?, dialogue: String?)] {
        // Fixed-height bubble fits up to ~6 lines whole; only genuinely longer beats paginate.
        let maxLines = 6.0
        let sayRaw = (beat["player_say"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let narrRaw = normalizedProse(beat["narration"] as? String ?? "")
        let dialogRaw = (beat["dialogue"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isStreaming = (beat["_streaming"] as? Bool) == true
        let ck = "\(sayRaw.count)|\(sayRaw.hashValue)|\(narrRaw.count)|\(narrRaw.hashValue)|\(dialogRaw.count)|\(dialogRaw.hashValue)|\(bodyPoint)|\(isStreaming ? 1 : 0)"
        if textCache.pagesKey == ck { return textCache.pages }
        let result = buildBubblePages(sayRaw: sayRaw, narrRaw: narrRaw, dialogRaw: dialogRaw, maxLines: maxLines, isStreaming: isStreaming)
        textCache.pagesKey = ck
        textCache.pages = result
        return result
    }

    private func buildBubblePages(sayRaw: String, narrRaw: String, dialogRaw: String,
                                  maxLines: Double, isStreaming: Bool = false) -> [(say: String?, narration: String?, dialogue: String?)] {
        let say = chunkText(sayRaw, lines: 5, charsPerLine: 36)
        let narr = isStreaming ? streamingChunks(narrRaw, lines: 6, charsPerLine: 34, isNarr: true)
                               : chunkText(narrRaw, lines: 6, charsPerLine: 34)
        let dialog = isStreaming ? streamingChunks(dialogRaw, lines: 6, charsPerLine: 32, isNarr: false)
                                 : chunkText(dialogRaw, lines: 6, charsPerLine: 32)
        var pages: [(say: String?, narration: String?, dialogue: String?)] = []
        for s in say { pages.append((say: s, narration: nil, dialogue: nil)) }
        // If the whole narration + reply fits the expanded bubble, keep it on one page.
        if !narrRaw.isEmpty || !dialogRaw.isEmpty,
           estTextLines(narrRaw) + estTextLines(dialogRaw) <= maxLines {
            pages.append((say: nil,
                          narration: narrRaw.isEmpty ? nil : narrRaw,
                          dialogue: dialogRaw.isEmpty ? nil : dialogRaw))
            return pages
        }
        if !narr.isEmpty {
            for n in narr.dropLast() { pages.append((say: nil, narration: n, dialogue: nil)) }
            let lastN = narr[narr.count - 1]
            if let d0 = dialog.first, estTextLines(lastN) + estTextLines(d0) <= maxLines {
                pages.append((say: nil, narration: lastN, dialogue: d0))
                for d in dialog.dropFirst() { pages.append((say: nil, narration: nil, dialogue: d)) }
            } else {
                pages.append((say: nil, narration: lastN, dialogue: nil))
                for d in dialog { pages.append((say: nil, narration: nil, dialogue: d)) }
            }
        } else {
            for d in dialog { pages.append((say: nil, narration: nil, dialogue: d)) }
        }
        if pages.isEmpty { pages.append((say: nil, narration: nil, dialogue: nil)) }
        return pages
    }

    /// Approximate wrapped line count for the current font size (same estimate for layout + paging).
    private var bubbleCharsPerLine: Double {
        max(18.0, 34.0 * 16.0 / Double(max(12, bodyPoint)))
    }
    private func estTextLines(_ s: String) -> Double {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return 0 }
        return ceil(Double(t.count) / bubbleCharsPerLine)
    }


    private func currentRevealKey(_ beat: [String: Any]) -> String {
        let st = StoryLogic.intVal(beat["ts"]) ?? 0
        let pages = bubblePages(for: beat)
        let streaming = histIndex == nil && runner.streamingActive
        let p = currentBubblePage(pages.count, streamingLive: streaming)
        return "\(player.storyID)|\(st)|\(p)|\((beat["_streaming"] as? Bool) == true ? runner.streamId : 0)"
    }

    @ViewBuilder
    private func bubblePageView(_ page: Int, pages: [(say: String?, narration: String?, dialogue: String?)],
                                beat: [String: Any], speed: String) -> some View {
        if page >= 0, page < pages.count {
            let p = pages[page]
            let st = StoryLogic.intVal(beat["ts"]) ?? 0
            let rk = "\(player.storyID)|\(st)|\(page)|\((beat["_streaming"] as? Bool) == true ? runner.streamId : 0)"
            mainBoxContent(beat: beat, speed: speed, say: p.say.map { [$0] } ?? [],
                           narration: p.narration, dialogue: p.dialogue, first: page == 0,
                           revealKey: rk)
        }
    }

    private func mainBoxContent(beat: [String: Any], speed: String, say: [String],
                                narration: String?, dialogue: String?, first: Bool,
                                revealKey: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if first, let arr = beat["arrive"] as? [String: Any], !storyString(arr["name"]).isEmpty {
                let extra = storyString(arr["role"]).isEmpty ? "" : " \u{2014} \(storyString(arr["role"]))"
                Text("\(storyString(arr["name"])) enters the scene\(extra)")
                    .font(.caption).foregroundStyle(accent.opacity(0.95))
            }
            ForEach(say.indices, id: \.self) { i in
                playerSayBubble(say[i], speed: speed,
                                token: "say|\(liveBeatToken)|\(say[i])",
                                revealKey: revealKey)
            }
            let hasNarration = !(narration ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasDialogue = !(dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // Zeta-style bubble: name tab sits above this bubble; inside is one flowing text block
            // where the dim italic action/narration and the bold white spoken dialogue live together.
            if hasNarration || hasDialogue {
                RevealAttributedText(text: cachedSpeechAttributed(narration, dialogue), speed: speed,
                                     revealKey: revealKey)
                    .font(dialogueFont)
                    .lineSpacing(4)
                    .lineLimit(6)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("story-dialogue")
            }
            if first, let res = StoryLogic.resolvedCheck(beat) {
                HStack(spacing: 6) {
                    Text("DICE \(res["roll"] ?? 0)").font(.caption2.weight(.bold)).monospacedDigit()
                    Text("\u{00B7} \(storyString(res["trait"])) \(res["target"] ?? 0)+ \u{00B7} \(storyString(res["verdict"]))").font(.caption)
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassCapsule(tint: accent, tintOpacity: 0.12, border: accent.opacity(0.35),
                              shadowOpacity: 0.0, shadowRadius: 0, shadowY: 0)
            }
            if first, let texts = beat["texts"] as? [String], !texts.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "message.fill").font(.caption2)
                    Text(texts.count == 1 ? "New text message" : "\(texts.count) new text messages").font(.caption)
                }
                .foregroundStyle(accent)
            }
        }
    }

    private func cachedSpeechAttributed(_ narration: String?, _ dialogue: String?) -> AttributedString {
        let ak = "\(narration ?? "")\u{1}\(dialogue ?? "")"
        if textCache.attrKey == ak { return textCache.attrVal }
        let attr = beatSpeechAttributed(narration: narration, dialogue: dialogue)
        textCache.attrKey = ak
        textCache.attrVal = attr
        return attr
    }

    /// Narration paragraph (5-line clamp; overflow pages through the bubble arrows).
    private func narrationText(_ text: String, speed: String) -> some View {
        RevealText(text: text, speed: speed, markdown: true, italic: true)
            .font(readerFont)
            .foregroundStyle(Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.62))
            .lineSpacing(5)
            .lineLimit(5)
            .truncationMode(.tail)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A narration-only continuation page uses the same dim italic text style as the narration
    /// that shares a bubble with dialogue; the speaker tab is rendered above the bubble by boxView.
    private func narrationPage(_ text: String, speaker sp: String, beat: [String: Any], speed: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            RevealAttributedText(text: narrationAttributed(text), speed: speed)
                .font(dialogueFont)
                .lineSpacing(4)
                .lineLimit(3)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .accessibilityIdentifier("story-dialogue")
        }
    }

    /// Spoken/action dialogue (6-line clamp); the speaker tab is rendered above the bubble by boxView.
    private func dialogueContent(_ text: String, speaker sp: String, beat: [String: Any], speed: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            dialogueSpeech(text, speed: speed)
        }
    }

    /// The spoken/action text alone (Zeta-style: no inner chip; the bubble's top tag is the speaker).
    private func dialogueSpeech(_ text: String, speed: String) -> some View {
        RevealAttributedText(text: speechAttributed(text), speed: speed)
            .font(dialogueFont)
            .lineSpacing(4)
            .lineLimit(3)
            .truncationMode(.tail)
            .textSelection(.enabled)
            .accessibilityIdentifier("story-dialogue")
    }

    /// Undo last beat + redo background, right-aligned directly above the chat bubble (iOS layout;
    /// the composer sits below the story, unlike Windows where it sits above).
    private var beatActionsRow: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            beatActionButtons
        }
        .padding(.horizontal, 2)
    }

    /// Undo/redo buttons shared by the bubble action row.
    private var beatActionButtons: some View {
        HStack(spacing: 8) {
            Button {
                if busyNow { player.error = "Hold on \u{2014} the story is still writing." }
                else { player.undo() }
            } label: {
                Image(systemName: "arrow.uturn.backward").font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.86))
                    .glassCircle(size: 36, border: Color.white.opacity(0.10))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityLabel("Undo last beat")
            .accessibilityIdentifier("story-undo")
            Button {
                redoBackground()
            } label: {
                Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(bgRepaintBusy ? 0.38 : 0.86))
                    .glassCircle(size: 36, border: Color.white.opacity(bgRepaintBusy ? 0.06 : 0.10))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(bgRepaintBusy)
            .accessibilityLabel("Redo background image")
            .accessibilityIdentifier("story-repaint")
        }
    }

    /// Zeta-style name-tag tints: pastel pill, dark ink. The chosen lead character always gets the
    /// first (lavender) tint; every guest/other speaker gets a stable tint from their own name so
    /// separate characters in one story stay visually distinct.
    private static let speakerTints: [(bg: Color, fg: Color)] = [
        (Color(red: 0.725, green: 0.659, blue: 0.961), Color(red: 0.141, green: 0.086, blue: 0.310)),
        (Color(red: 0.663, green: 0.769, blue: 0.969), Color(red: 0.078, green: 0.145, blue: 0.302)),
        (Color(red: 0.659, green: 0.875, blue: 0.776), Color(red: 0.059, green: 0.227, blue: 0.161)),
        (Color(red: 0.957, green: 0.765, blue: 0.651), Color(red: 0.290, green: 0.141, blue: 0.063)),
        (Color(red: 0.953, green: 0.698, blue: 0.780), Color(red: 0.290, green: 0.071, blue: 0.161)),
        (Color(red: 0.655, green: 0.851, blue: 0.949), Color(red: 0.051, green: 0.200, blue: 0.278)),
        (Color(red: 0.910, green: 0.843, blue: 0.624), Color(red: 0.235, green: 0.188, blue: 0.063))
    ]
    /// The player's own character name (no "You" prefix), used as the player's name tag.
    private var playerSpeakerName: String {
        let fromStory = storyString(player.story["player_name"]).trimmingCharacters(in: .whitespacesAndNewlines)
        if !fromStory.isEmpty { return fromStory }
        let saved = (UserDefaults.standard.string(forKey: "lantern.playerName") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return saved.isEmpty ? "Traveler" : saved
    }
    private func speakerTint(_ name: String) -> (bg: Color, fg: Color) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Player's own tag is a darker neutral pill; characters get pastel tints.
        if key == "you" || key == playerSpeakerName.lowercased() {
            return (Color(red: 0.122, green: 0.114, blue: 0.161), Color(red: 0.902, green: 0.886, blue: 0.949))
        }
        let lead = storyString(player.story["character_name"]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !lead.isEmpty && key == lead { return Self.speakerTints[0] }
        var h: UInt32 = 0
        for u in key.unicodeScalars { h = h &* 31 &+ u.value }
        return Self.speakerTints[1 + Int(h % UInt32(Self.speakerTints.count - 1))]
    }

    /// Name pill shown above the chat bubble (no profile picture), Zeta-style: pastel per-speaker
    /// fill with dark ink text and soft rounded corners.
    private func speakerTab(_ label: String) -> some View {
        let tint = speakerTint(label)
        return Text(label).font(.footnote.weight(.bold)).tracking(0.2)
            .foregroundStyle(tint.fg)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(tint.bg))
            .shadow(color: .black.opacity(0.28), radius: 7, x: 0, y: 3)
    }

    /// Fixed height for the whole text bubble (including arrows): comfortable for ~6 lines at the
    /// default font and scales with the reader font.
    private var bubbleBoxHeight: CGFloat { 122 + bodyPoint * 6.0 }

    /// Tap on the chat bubble: next page first, then the next older beat when browsing history.
    /// It never writes/continues the story; only the Continue button does that.
    private func handleBubbleTap(page: Int, pageCount: Int) {
        if typingHub.isAnimating { typingHub.skipAll(); return }
        if page < pageCount - 1 {
            let streaming = histIndex == nil && runner.streamingActive
            let next = page + 1
            withoutAnimation { bubblePage = (streaming && next >= pageCount - 1) ? 999 : next }
        } else if viewingHistory {
            stepHistory(1)
        }
    }

    /// Split a long text into bubble-sized pages (conservative width estimate for the current
    /// text size). Breaks prefer a sentence end in the second half, then a clause end later on,
    /// and never split a word or an `*italic*` span.
    private func chunkText(_ raw: String?, lines: Int, charsPerLine: Int) -> [String] {
        guard let raw else { return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return [] }
        let scale = 16.0 / Double(max(12, bodyPoint))
        let budget = max(28, Int(Double(charsPerLine * max(1, lines)) * scale))
        guard text.count > budget else { return [text] }
        var chunks: [String] = []
        var rest = text[...]
        while rest.count > budget {
            let cut = chunkBreakIndex(in: rest, budget: budget)
            let head = rest[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            if !head.isEmpty { chunks.append(head) }
            rest = rest[cut...].drop(while: { $0.isWhitespace })
        }
        let tail = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { chunks.append(tail) }
        return chunks.isEmpty ? [text] : chunks
    }

    private func chunkBreakIndex(in text: Substring, budget: Int) -> Substring.Index {
        var idx = text.index(text.startIndex, offsetBy: min(budget, text.count))
        while idx < text.endIndex, !text[idx].isWhitespace { idx = text.index(after: idx) }
        if idx >= text.endIndex { return text.endIndex }
        let head = text[text.startIndex..<idx]
        let boundaries: [(String, Double)] = [(".!?\u{2026}", 0.4), (",;:\u{2014}", 0.6)]
        for (set, frac) in boundaries {
            if let p = head.lastIndex(where: { set.contains($0) }) {
                let after = text.index(after: p)
                let len = text.distance(from: text.startIndex, to: after)
                if Double(len) >= Double(budget) * frac, after < text.endIndex, text[after].isWhitespace {
                    idx = after
                    break
                }
            }
        }
        // Never cut through an *italic* / **bold** span (odd number of asterisks in the head).
        let stars = text[text.startIndex..<idx].filter { $0 == "*" }.count
        if stars % 2 == 1, let open = text[text.startIndex..<idx].lastIndex(of: "*"),
           open > text.startIndex {
            idx = open
        }
        if idx <= text.startIndex {
            idx = text.index(text.startIndex, offsetBy: min(budget, text.count))
        }
        return idx
    }

    /// Incremental chunker for a streaming beat: earlier chunks are committed only once a stable
    /// break exists, so pages already on screen never reflow while the tail keeps growing.
    private func streamingChunks(_ raw: String?, lines: Int, charsPerLine: Int, isNarr: Bool) -> [String] {
        func clear() {
            if isNarr { textCache.streamNarrText = ""; textCache.streamNarrDone = 0; textCache.streamNarrChunks = [] }
            else { textCache.streamDialText = ""; textCache.streamDialDone = 0; textCache.streamDialChunks = [] }
        }
        guard let raw else { clear(); return [] }
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { clear(); return [] }
        let scale = 16.0 / Double(max(12, bodyPoint))
        let budget = max(28, Int(Double(charsPerLine * max(1, lines)) * scale))
        let prevText = isNarr ? textCache.streamNarrText : textCache.streamDialText
        var done = isNarr ? textCache.streamNarrDone : textCache.streamDialDone
        var chunks = isNarr ? textCache.streamNarrChunks : textCache.streamDialChunks
        if !text.hasPrefix(prevText) || done > text.count {
            done = 0
            chunks = []
        }
        var rest = text.dropFirst(done)
        while rest.count > budget {
            let ws = rest.prefix { $0.isWhitespace }.count
            if ws > 0 {
                done += ws
                rest = rest.dropFirst(ws)
            }
            if rest.count <= budget { break }
            let cut = chunkBreakIndex(in: rest, budget: budget)
            if cut >= rest.endIndex { break }  // no stable break yet: keep growing the tail chunk
            let head = rest[..<cut].trimmingCharacters(in: .whitespacesAndNewlines)
            let consumed = rest[..<cut].count
            let after = rest[cut...]
            let ws2 = after.prefix { $0.isWhitespace }.count
            if !head.isEmpty { chunks.append(head) }
            done += consumed + ws2
            rest = rest.dropFirst(consumed + ws2)
        }
        let tail = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = chunks
        if !tail.isEmpty { out.append(tail) }
        if out.isEmpty { out = [text] }
        if isNarr {
            textCache.streamNarrText = text
            textCache.streamNarrDone = done
            textCache.streamNarrChunks = chunks
        } else {
            textCache.streamDialText = text
            textCache.streamDialDone = done
            textCache.streamDialChunks = chunks
        }
        return out
    }

    /// Player's own line: right-aligned accent glass bubble; the "You" tab sits above the chat bubble.
    private func playerSayBubble(_ say: String, speed: String, token: String, revealKey: String) -> some View {
        // The player gets no separate inner capsule: their spoken line is plain bold white text
        // inside the one main bubble, styled exactly like the character's dialogue.
        RevealText(text: say, speed: speed, markdown: true, revealKey: revealKey)
            .font(dialogueFont)
            .foregroundStyle(.white)
            .lineSpacing(4)
            .lineLimit(6)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
            .beatEntrance(token: token, distance: 4, dx: 0, scale: 1, delay: 0.06, anchor: .leading)
    }

    // MARK: Dice panel

    private var dicePanel: some View {
        let chk = player.pendingCheck ?? [:]
        let locked = player.lockedRoll
        return VStack(alignment: .leading, spacing: 10) {
            Text("LUCK CHECK").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(accent)
            Text(storyString(chk["reason"])).font(.headline).foregroundStyle(.white)
            Text("\(storyString(chk["trait"]).isEmpty ? "Luck" : storyString(chk["trait"])) \(chk["target"] ?? 0)+ \u{00B7} roll a d6 \u{2014} one try, no re-rolls")
                .font(.caption).foregroundStyle(.white.opacity(0.65))
            if let locked {
                HStack(spacing: 12) {
                    Text(dieFace(locked)).font(.system(size: 42)).foregroundStyle(accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You rolled \(locked) of 6").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(verdictHint(locked, target: StoryLogic.intVal(chk["target"]) ?? 0))
                            .font(.caption).foregroundStyle(.white.opacity(0.65))
                    }
                }
                Button {
                    player.resolveCheck(using: runner)
                } label: {
                    Text("See what happens").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
                .disabled(busyNow)
            } else {
                Button {
                    _ = player.rollDice()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "dice.fill")
                        Text("Roll the dice").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
                .disabled(busyNow)
            }
            if let fail = chk["fail"] as? String, !fail.isEmpty {
                Text("On failure: \(fail)").font(.caption).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(radius: 18, tint: accent, tintOpacity: 0.10, border: accent.opacity(0.4),
                      shadowOpacity: 0.24, shadowRadius: 16, shadowY: 8, topHighlight: true)
        .appearRise()
    }

    private func dieFace(_ n: Int) -> String {
        switch n {
        case 1: return "\u{2680}"
        case 2: return "\u{2681}"
        case 3: return "\u{2682}"
        case 4: return "\u{2683}"
        case 5: return "\u{2684}"
        default: return "\u{2685}"
        }
    }

    private func verdictHint(_ roll: Int, target: Int) -> String {
        if roll == 6 { return "Natural 6 \u{2014} critical success" }
        if roll == 1 { return "Natural 1 \u{2014} critical failure" }
        return roll >= target ? "Success" : "Failure"
    }

    // MARK: Bottom bar (composer / ideas row)

    /// Number of bubble pages in a beat (same chunking rules as `boxView`).
    private func bubblePageCount(for beat: [String: Any]) -> Int {
        return max(1, bubblePages(for: beat).count)
    }

    @ViewBuilder
    private var bottomBar: some View {
        let choices = (player.beat?["choices"] as? [String]) ?? []
        // Must be the SAME quote-normalised beat the bubble paginates (viewedBeat), not raw player.beat.
        let liveBeat = (histIndex == nil ? (viewedBeat ?? player.beat) : player.beat) ?? [:]
        let streamingLive = histIndex == nil && runner.streamingActive
        let livePageCount = bubblePageCount(for: liveBeat)
        let atLatestPage = histIndex == nil && currentBubblePage(livePageCount, streamingLive: streamingLive) >= livePageCount - 1
        let barHidden = viewingHistory || !atLatestPage
        if barHidden {
            // Reading earlier beats / earlier bubble pages of the latest beat: no composer, and
            // no reserved gap either — the bubble drops down to the lower part of the screen.
            EmptyView()
        } else {
            VStack(spacing: 8) {
                let rowChoices: [String] = showChoices ? choices : []
                if !hasPending, !busyNow, player.beat != nil, (!rowChoices.isEmpty || !ideaChips.isEmpty) {
                    ideasRow(rowChoices)
                }
                composerRow
            }
            .padding(.bottom, 4)
        }
    }

    private var composerRow: some View {
        HStack(spacing: 8) {
            if busyNow {
                // While the beat is being written the composer shows only a small spinner where
                // the "Say a dialog or action..." field normally sits.
                HStack(spacing: 8) {
                    ProgressView().tint(accent)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(minHeight: 36)
                .accessibilityIdentifier("story-writing-spinner")
            } else {
                // UIKit-backed field so the "*" button can place the caret / wrap a selection exactly
                // like the exe's `toggleFreeItalic`.
                ComposerTextField(text: $actionText, focused: $inputFocused, handle: inputHandle) {
                    sendTyped()
                }
                // Flexible width like SwiftUI's TextField: the HStack must hand it all the space left
                // of the "*" and Continue/Send buttons (otherwise it shrinks to its intrinsic width
                // and the whole composer capsule collapses to the left). No layoutPriority here: that
                // stole width from the Continue pill and wrapped its label into a vertical orange bar.
                .frame(maxWidth: .infinity, alignment: .leading)
                // PC "*" button (`#free-italic`): exact 6-spoke asterisk glyph, centred in a 36 pt
                // circle; wraps the typed line / selection in *asterisks*.
                Button {
                    toggleItalic()
                } label: {
                    AsteriskGlyph()
                        .stroke(Color.white.opacity(0.72), style: StrokeStyle(lineWidth: 16.0 * 2.3 / 24.0, lineCap: .round, lineJoin: .round))
                        .frame(width: 16, height: 16)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Color.white.opacity(0.06)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
                .accessibilityLabel("Wrap in asterisks")
                .accessibilityIdentifier("story-italic")
                // Zeta-style Ideas: ask the local model (or the PC) for 3 quick next actions.
                Button {
                    fetchIdeas()
                } label: {
                    Group {
                        if ideasBusy {
                            ProgressView().controlSize(.mini).tint(accent)
                        } else {
                            Image(systemName: "lightbulb")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color.white.opacity(0.06)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    .contentShape(Circle())
                }
                .buttonStyle(PressableButtonStyle(scale: 0.94))
                .disabled(ideasBusy || busyNow || hasPending)
                .opacity((ideasBusy || busyNow || hasPending) ? 0.5 : 1)
                .accessibilityLabel("Suggest ideas")
                .accessibilityIdentifier("story-ideas")
                // One send/continue button that never changes shape when you type: the same
                // big play circle sends typed text, or continues the story when the field is empty.
                let empty = trimmedInput.isEmpty
                let disabled = busyNow || hasPending || (empty && player.beat == nil)
                Button {
                    if empty {
                        inputFocused = false
                        player.sendAction("", using: runner, isContinue: true)
                    } else {
                        sendTyped()
                    }
                } label: {
                    ZStack {
                        Circle()
                            .fill(accent)
                            .frame(width: 36, height: 36)
                        Image(systemName: "play.fill")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Color(red: 0.06, green: 0.05, blue: 0.12))
                            .offset(x: 1.2)
                    }
                    .contentShape(Circle())
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(disabled)
                .opacity(disabled ? 0.4 : 1)
                .accessibilityLabel(empty ? "Continue" : "Send")
                .accessibilityIdentifier(empty ? "story-continue" : "story-send")
            }
        }
        .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 8)
        .glassCapsule(tintOpacity: 0.55, border: Color.white.opacity(0.11),
                      shadowOpacity: 0.3, shadowRadius: 18, shadowY: 8)
        .padding(.horizontal, 10)
    }

    /// Exact port of the exe's `toggleFreeItalic` (static/app.js):
    /// - empty field (or "*") -> drops in `**` with the caret between them so you can type the
    ///   italic phrase straight away; "**" -> clears it.
    /// - no selection: wraps the whole line in `*asterisks*` (caret stays on the same word inside
    ///   the stars), or unwraps one outer layer when the line is already `*wrapped*`.
    /// - with a selection: wraps just the selected phrase, unwraps `*selected*`, or removes the
    ///   stars hugging the selection.
    /// The field keeps focus and its selection after every tap.
    private func toggleItalic() {
        let tf = inputHandle.field
        let v = tf?.text ?? actionText
        let nsv = v as NSString
        var s = nsv.length
        var e = nsv.length
        if let tf, let r = tf.selectedTextRange {
            s = tf.offset(from: tf.beginningOfDocument, to: r.start)
            e = tf.offset(from: tf.beginningOfDocument, to: r.end)
            if s > e { swap(&s, &e) }
            s = max(0, min(nsv.length, s))
            e = max(s, min(nsv.length, e))
        }
        var next = v
        var ns = s
        var ne = e
        if nsv.length == 0 || v == "*" {
            next = "**"; ns = 1; ne = 1
        } else if v == "**" {
            next = ""; ns = 0; ne = 0
        } else if s == e {
            if nsv.length >= 2, nsv.substring(with: NSRange(location: 0, length: 1)) == "*",
               nsv.substring(with: NSRange(location: nsv.length - 1, length: 1)) == "*" {
                let inner = nsv.substring(with: NSRange(location: 1, length: nsv.length - 2))
                next = inner
                let innerLen = (inner as NSString).length
                ns = max(0, min(innerLen, s - 1)); ne = ns
            } else {
                next = "*" + v + "*"
                ns = s + 1; ne = s + 1
            }
        } else {
            let sel = nsv.substring(with: NSRange(location: s, length: e - s))
            let selNS = sel as NSString
            if selNS.length >= 2, selNS.substring(with: NSRange(location: 0, length: 1)) == "*",
               selNS.substring(with: NSRange(location: selNS.length - 1, length: 1)) == "*" {
                next = nsv.substring(to: s) + selNS.substring(with: NSRange(location: 1, length: selNS.length - 2)) + nsv.substring(from: e)
                ns = s; ne = e - 2
            } else if s > 0, e < nsv.length,
                      nsv.substring(with: NSRange(location: s - 1, length: 1)) == "*",
                      nsv.substring(with: NSRange(location: e, length: 1)) == "*" {
                next = nsv.substring(to: s - 1) + sel + nsv.substring(from: e + 1)
                ns = s - 1; ne = e - 1
            } else {
                next = nsv.substring(to: s) + "*" + sel + "*" + nsv.substring(from: e)
                ns = s + 1; ne = e + 1
            }
        }
        if next.count > 300 {
            next = String(next.prefix(300))
        }
        let len = (next as NSString).length
        ns = max(0, min(len, ns))
        ne = max(ns, min(len, ne))
        actionText = next
        if let tf {
            if tf.text != next { tf.text = next }
            if let p1 = tf.position(from: tf.beginningOfDocument, offset: ns),
               let p2 = tf.position(from: tf.beginningOfDocument, offset: ne) {
                tf.selectedTextRange = tf.textRange(from: p1, to: p2)
            }
        }
        if !inputFocused { inputFocused = true }
        if let tf, !tf.isFirstResponder { tf.becomeFirstResponder() }
    }

    private func sendTyped() {
        let a = trimmedInput
        guard !a.isEmpty, !busyNow, !hasPending else { return }
        pendingTyped = a
        actionText = ""
        inputFocused = false
        player.sendAction(a, using: runner)
    }

    /// PC "ideas": tappable suggestions from the beat's choices that fill the input for editing.
    private func ideasRow(_ choices: [String]) -> some View {
        let shown = ideaChips.isEmpty ? Array(choices.prefix(4)) : Array(ideaChips.prefix(4))
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.caption2).foregroundStyle(accent.opacity(0.9))
                ForEach(Array(shown.enumerated()), id: \.offset) { item in
                    Button {
                        actionText = String(item.element.prefix(300))
                        inputFocused = true
                    } label: {
                        Text("\u{2726} " + item.element).font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .glassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.09),
                                          shadowOpacity: 0.14, shadowRadius: 8, shadowY: 3)
                    }
                    .buttonStyle(PressableButtonStyle())
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollClipDisabled()
        .padding(.horizontal, 4)
    }

    /// Fetch 3 quick next-action ideas: PC `/api/game/suggest` when reachable, otherwise the
    /// loaded on-device model. Never changes the story; chips fill the composer when tapped.
    private func fetchIdeas() {
        guard !ideasBusy, !busyNow, player.beat != nil else { return }
        ideasBusy = true
        let hint = String(actionText.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
        let sid = player.storyID
        let snapshot = player.story
        let usePC = ImageStore.shared.canPaint
        Task { @MainActor in
            var list: [String] = []
            if usePC, !sid.isEmpty {
                _ = await library.pushStoryNow(snapshot)
                if let r = try? await ImageStore.shared.pcPost("api/game/suggest",
                                                               ["story_id": sid, "action": hint], timeout: 100) {
                    list = StoryLogic.sanitizeSuggestions(r["suggestions"])
                }
            }
            if list.isEmpty, !Task.isCancelled {
                let msgs = StoryLogic.ideaMessages(snapshot, hint: hint)
                let out = await runner.generateSide(prompt: StoryLogic.renderChatML(messages: msgs), maxTokens: 180)
                list = StoryLogic.parseIdeas(out)
            }
            guard player.storyID == sid else { return }
            ideasBusy = false
            if list.isEmpty {
                player.error = "No ideas came back \u{2014} try again."
            } else {
                ideaChips = list
            }
        }
    }

    private var openingButton: some View {
        VStack(alignment: .leading, spacing: 10) {
            if player.busy {
                Text("Writing the opening beat").font(.headline).foregroundStyle(.white)
                ProgressView(value: min(1, max(0, runner.progress))).tint(accent)
                Text(runner.progress < 0.08 ? "Reading the prompt\u{2026}" : engineLine)
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
            } else {
                Button {
                    player.writeOpening(using: runner)
                } label: {
                    Text("Write the opening beat").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
                .disabled(busyNow)
                Text(engineLine)
                    .font(.caption).foregroundStyle(.white.opacity(0.65))
            }
        }
        .padding(16)
        .glassSurface(radius: 20, tintOpacity: 0.62, border: Color.white.opacity(0.10),
                      shadowOpacity: 0.3, shadowRadius: 22, shadowY: 12, topHighlight: true)
    }

    private var errorArea: some View {
        Group {
            if let err = player.error ?? runner.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
                    .padding(.horizontal, 4)
            }
        }
    }

    /// Top-bar "Redo background image" (PC #btn-repaint): force-repaint the latest beat's background
    /// with its existing prompt and art style; the Scene sheet still offers prompt edits / high-detail.
    private func redoBackground() {
        guard !bgRepaintBusy else { return }
        if busyNow { player.error = "Let the story beat finish first."; return }
        guard ImageStore.shared.canPaint else {
            player.error = "Connect to your PC first (Sync from PC on the start screen) so Lantern can paint."
            return
        }
        guard let beat = player.turns.last else {
            player.error = "There's no scene yet \u{2014} write the opening beat first."
            return
        }
        let ts = StoryLogic.intVal(beat["ts"]) ?? 0
        let prompt = storyString(beat["bg_prompt"]).isEmpty ? storyString(beat["scene_name"]) : storyString(beat["bg_prompt"])
        guard !prompt.isEmpty else {
            player.error = "No background prompt yet \u{2014} open Scene, style & character to set one."
            return
        }
        let sid = player.storyID
        let tag = storyString(beat["scene_tag"])
        let styleID = storyString(player.story["art_style_id"])
        bgRepaintBusy = true
        sceneCardKicker = "Background"
        sceneCard = "Redrawing the background\u{2026}"
        sceneCardSeq += 1
        let seq = sceneCardSeq
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { sceneCardVisible = true }
        Task { @MainActor in
            defer { bgRepaintBusy = false }
            // The PC paints onto its own copy of the story: flush the debounced push first.
            guard await library.pushStoryNow(player.story) else {
                guard player.storyID == sid else { return }
                flashRepaintCard("Sync with PC first, then try again.", seq: seq)
                return
            }
            let res = await ImageStore.shared.repaintBackground(storyID: sid, turnTS: ts, bgPrompt: prompt,
                                                                 sceneTag: tag, tier: "auto", styleID: styleID)
            guard player.storyID == sid else { return }
            if let res {
                player.setBackgroundImage(res.url, turnTS: ts, fromDirector: true, renderTier: res.tier)
                player.setBackgroundPrompt(prompt, turnTS: ts)
                flashRepaintCard(res.tier == "advanced" ? "High-detail background ready." : "Background updated.", seq: seq)
            } else {
                player.error = "The PC couldn't paint that \u{2014} check that ComfyUI is running."
                flashRepaintCard("Background repaint failed.", seq: seq)
            }
        }
    }

    private func flashRepaintCard(_ text: String, seq: Int) {
        guard sceneCardSeq == seq else { return }
        sceneCard = text
        let delay = 2.4
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            if sceneCardSeq == seq {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) { sceneCardVisible = false }
            }
        }
    }

    // MARK: Game menu (hamburger)

    private var gameMenu: some View {
        ZStack {
            GlassSheetBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .center) {
                        Text("Menu").font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                        Spacer()
                        Button { showMenu = false } label: {
                            Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundStyle(.white.opacity(0.9))
                                .glassCircle(size: 32, tintOpacity: 0.36)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityIdentifier("menu-close")
                    }
                    .padding(.bottom, 14)
                    VStack(spacing: 9) {
                        menuButton("Resume story", primary: true, id: "menu-resume") { showMenu = false }
                        menuButton("Undo last beat", icon: "arrow.uturn.backward", id: "menu-undo") {
                            showMenu = false
                            if busyNow { player.error = "Hold on \u{2014} the story is still writing." }
                            else { player.undo() }
                        }
                        menuButton("Regenerate last beat", icon: "arrow.clockwise", id: "menu-regen") {
                            showMenu = false
                            if busyNow { player.error = "Hold on \u{2014} the story is still writing." }
                            else { player.regenerate(using: runner) }
                        }
                        menuButton(speech.speaking ? "Stop reading aloud" : "Read this beat aloud", icon: "speaker.wave.2", id: "menu-tts") {
                            showMenu = false
                            speech.toggle(readAloudText())
                        }
                        menuButton("Story music", icon: "music.note", id: "menu-music") { showMenu = false; showMusic = true }
                        menuButton("New episode (same world)", icon: "plus.rectangle.on.rectangle", id: "menu-episode") {
                            showMenu = false
                            if busyNow { player.error = "Hold on \u{2014} the story is still writing." }
                            else { showEpisode = true }
                        }
                        menuButton("Edit title & description", icon: "pencil", id: "menu-settings") { showMenu = false; showSettings = true }
                        menuButton("Character, bonds & recap", icon: "sparkle", id: "menu-sheet") { showMenu = false; showSheet = true }
                        menuButton("Event cuts & gallery", id: "menu-gallery") { showMenu = false; showGallery = true }
                        menuButton("Story timeline & branches", id: "menu-timeline") { showMenu = false; showTimeline = true }
                        menuButton("Scene, style & character", id: "menu-scene") { showMenu = false; showScene = true }
                        menuButton("Open backlog", id: "menu-log") { showMenu = false; showBacklog = true }
                        menuButton("Saves & autosave", id: "menu-saves") { showMenu = false; showSaves = true }
                        menuButton("Back to start screen", id: "menu-new") { showMenu = false; closeStory() }
                    }
                    Text("Tap a choice \u{00B7} Use \u{2039} \u{203A} to step through who spoke \u{00B7} Undo removes the newest beat")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                        .padding(.horizontal, 4)
                }
                .padding(.horizontal, 22)
                .padding(.top, 20)
                .padding(.bottom, 26)
                .frame(maxWidth: 380)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
    }

    /// Windows menu pill: centered semibold label, optional leading icon, accent primary or soft ghost.
    private func menuButton(_ title: String, icon: String? = nil, primary: Bool = false, id: String,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let icon = icon {
                    Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                }
                Text(title).font(.system(size: 15, weight: .semibold))
            }
            .foregroundStyle(primary ? Color(red: 0.086, green: 0.067, blue: 0.039) : Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.92))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 11)
            .background {
                if primary {
                    Capsule().fill(accent).shadow(color: accent.opacity(0.28), radius: 10, y: 5)
                } else {
                    Capsule().fill(Color.white.opacity(0.075))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(id)
    }


}

// MARK: - Zeta-style extras (atmosphere, lightbox, gallery, character sheet, timeline, read-aloud)

/// One image shown in the full-screen event-cut lightbox.
struct LightboxItem: Identifiable {
    let id = UUID()
    let ref: String
    let caption: String
}

/// Full-screen viewer for an event-cut illustration (PC #modal-cutview): black canvas, close button,
/// caption card at the bottom. Loads from the phone cache, downloading from the PC when missing.
struct CutLightboxView: View {
    let item: LightboxItem
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea(edges: .bottom)
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.largeTitle).foregroundStyle(.white.opacity(0.45))
                    Text("This illustration isn't on your phone yet. Connect to your PC to fetch it.")
                        .font(.caption).foregroundStyle(.white.opacity(0.65))
                        .multilineTextAlignment(.center).padding(.horizontal, 30)
                }
            } else {
                ProgressView().tint(.white)
            }
            VStack {
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.92))
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.2), lineWidth: 1))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityLabel("Close")
                    .accessibilityIdentifier("cutview-close")
                }
                .padding(.horizontal, 16).padding(.top, 8)
                Spacer()
                if !item.caption.isEmpty {
                    Text(item.caption)
                        .font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .glassSurface(radius: 16, tint: Color.black, tintOpacity: 0.45,
                                      border: Color.white.opacity(0.10), shadowOpacity: 0.2, shadowRadius: 12, shadowY: 6)
                        .padding(.horizontal, 16).padding(.bottom, 24)
                }
            }
        }
        .task(id: item.ref) {
            if let img = await ImageStore.shared.fetchImage(ref: item.ref, maxPixel: 1600) {
                image = img
            } else {
                failed = true
            }
        }
    }
}

/// Event-cut gallery (PC #modal-gallery): newest first, two columns, tap for the lightbox.
struct GallerySheetView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var lightbox: LightboxItem?

    /// Stable identity for a gallery entry so a newly painted cut never reuses another row's view
    /// state (offset keys over the reversed list shift every row when a cut is prepended).
    private struct GalleryEntry: Identifiable {
        let id: String
        let item: [String: Any]
    }
    private var items: [[String: Any]] {
        Array(player.gallery.filter { !storyString($0["image"]).isEmpty }.reversed())
    }
    private var entries: [GalleryEntry] {
        var seen = Set<String>()
        return items.enumerated().map { idx, g in
            var key = storyString(g["id"])
            if key.isEmpty { key = storyString(g["image"]) }
            if key.isEmpty { key = "\(StoryLogic.intVal(g["ts"]) ?? 0)|\(idx)" }
            var unique = key
            var n = 1
            while seen.contains(unique) {
                unique = "\(key)#\(n)"
                n += 1
            }
            seen.insert(unique)
            return GalleryEntry(id: unique, item: g)
        }
    }
    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    if entries.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "photo.stack").font(.largeTitle).foregroundStyle(.white.opacity(0.35))
                            Text("No event cuts yet. When a beat is truly iconic, Lantern paints it as a collectible illustration that appears here.")
                                .font(.footnote).foregroundStyle(.white.opacity(0.55))
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 30).padding(.top, 60)
                    } else {
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(entries) { entry in
                                galleryCard(entry.item)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle("Gallery")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
        .fullScreenCover(item: $lightbox) { item in CutLightboxView(item: item).noImplicitAnimations() }
    }

    private func galleryCard(_ g: [String: Any]) -> some View {
        let ref = storyString(g["image"])
        let title = storyString(g["title"]).isEmpty ? "Event cut" : storyString(g["title"])
        let desc = storyString(g["description"])
        return Button {
            lightbox = LightboxItem(ref: ref, caption: desc.isEmpty ? title : desc)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                GalleryThumb(ref: ref)
                    .id(ref)
                    .frame(maxWidth: .infinity)
                    .frame(height: 110)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                Text(title)
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.leading)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .innerCard(radius: 14)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("gallery-item")
    }
}

/// Async thumbnail for a gallery "/media/..." ref: cached local decode first, PC download otherwise.
private struct GalleryThumb: View {
    let ref: String
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Color.white.opacity(0.05)
                    Image(systemName: "photo").font(.title3).foregroundStyle(.white.opacity(0.3))
                }
            }
        }
        .task(id: ref) {
            // Reset first so a reused thumb never keeps the previous ref's picture.
            image = nil
            let loaded = await ImageStore.shared.fetchImage(ref: ref, maxPixel: 520)
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

/// Simple wrapping layout for inventory / skill chips (no external layout dependency).
struct SheetFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                x = 0; y += rowH + spacing; rowH = 0
            }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: proposal.width ?? max(0, x - spacing), height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxW = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxW {
                x = 0; y += rowH + spacing; rowH = 0
            }
            v.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                    proposal: ProposedViewSize(width: s.width, height: s.height))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}

/// Character sheet (PC #modal-sheet): outfit, inventory chips, skill pips, relationship bars and the
/// story recap ("story bible") with a Refresh/Write button that calls the PC's /api/story/memory.
struct CharacterSheetView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var recapBusy = false
    @State private var recapNote = ""
    @State private var recapError = ""
    @State private var newPin = ""

    private var story: [String: Any] { player.story }
    private var accent: Color {
        let s = storyString(story["accent"])
        return s.hasPrefix("#") ? Color(hex: s) : lanternAccent
    }
    private var outfit: String {
        let live = player.currentOutfit.trimmingCharacters(in: .whitespacesAndNewlines)
        return live.isEmpty ? storyString(story["current_outfit"]).trimmingCharacters(in: .whitespacesAndNewlines) : live
    }
    private var inventory: [String] {
        ((story["inventory"] as? [Any]) ?? []).map { storyString($0).trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    private var skillRows: [(name: String, level: Int)] {
        let sk = (story["skills"] as? [String: Any]) ?? [:]
        return sk.keys.sorted().map { k in (k, max(0, min(5, StoryLogic.intVal(sk[k]) ?? 0))) }
    }
    private var memory: [String: Any]? { player.memory }

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        heroCard
                        section("INVENTORY") {
                            if inventory.isEmpty {
                                emptyNote("Nothing noted yet \u{2014} items appear as the story gives or takes them.")
                            } else {
                                SheetFlowLayout(spacing: 6) {
                                    ForEach(Array(inventory.enumerated()), id: \.offset) { item in
                                        Text(item.element)
                                            .font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.9))
                                            .padding(.horizontal, 10).padding(.vertical, 6)
                                            .glassCapsule(tint: accent, tintOpacity: 0.16, border: accent.opacity(0.30),
                                                          shadowOpacity: 0, shadowRadius: 0, shadowY: 0)
                                    }
                                }
                            }
                        }
                        section("SKILLS") {
                            if skillRows.isEmpty {
                                emptyNote("Skills appear when your character uses or learns them. Dice checks can call on them.")
                            } else {
                                SheetFlowLayout(spacing: 6) {
                                    ForEach(Array(skillRows.enumerated()), id: \.offset) { item in
                                        skillChip(name: item.element.name, level: item.element.level)
                                    }
                                }
                            }
                        }
                        section("RELATIONSHIPS") {
                            if player.relationships.isEmpty {
                                emptyNote("Bonds form as you play \u{2014} trust, affection and tension with the people who matter.")
                            } else {
                                ForEach(Array(player.relationships.enumerated()), id: \.offset) { item in
                                    relationshipCard(item.element)
                                }
                            }
                        }
                        pinnedSection
                        recapSection
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Character sheet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var heroCard: some View {
        let name = storyString(story["character_name"]).isEmpty ? "Your character" : storyString(story["character_name"])
        let role = storyString(story["character_role"])
        let scene = storyString(story["current_scene"])
        let sub = [role, scene].filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(name).font(.title3.weight(.bold)).foregroundStyle(.white)
                Text(sub.isEmpty ? "Lead character" : sub)
                    .font(.caption).foregroundStyle(.white.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if !outfit.isEmpty {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("NOW WEARING").font(.system(size: 9, weight: .bold)).tracking(0.6).foregroundStyle(accent.opacity(0.9))
                    Text(outfit).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                        .multilineTextAlignment(.trailing).lineLimit(2)
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .glassCapsule(tint: accent, tintOpacity: 0.16, border: accent.opacity(0.30), shadowOpacity: 0, shadowRadius: 0, shadowY: 0)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassSurface(radius: 18, tintOpacity: 0.5, border: Color.white.opacity(0.10),
                      shadowOpacity: 0.24, shadowRadius: 16, shadowY: 8, topHighlight: true)
    }

    private func section<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(label).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 16)
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.white.opacity(0.5))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func skillChip(name: String, level: Int) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
            HStack(spacing: 3) {
                ForEach(1...5, id: \.self) { i in
                    Circle()
                        .fill(i <= level ? accent : Color.white.opacity(0.16))
                        .frame(width: 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Level \(level) of 5")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glassCapsule(tintOpacity: 0.34, border: Color.white.opacity(0.09), shadowOpacity: 0, shadowRadius: 0, shadowY: 0)
    }

    private func relationshipCard(_ r: [String: Any]) -> some View {
        let name = storyString(r["name"])
        let note = storyString(r["note"])
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(name.isEmpty ? "Someone" : name).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                if !note.isEmpty {
                    Text(note).font(.caption2).foregroundStyle(.white.opacity(0.55))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            relBar("Trust", value: StoryLogic.intVal(r["trust"]) ?? 0, color: Color(red: 0.45, green: 0.82, blue: 0.62))
            relBar("Affection", value: StoryLogic.intVal(r["affection"]) ?? 0, color: Color(red: 0.95, green: 0.55, blue: 0.68))
            relBar("Tension", value: StoryLogic.intVal(r["tension"]) ?? 0, color: Color(red: 0.98, green: 0.62, blue: 0.32))
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.045)))
    }

    private func relBar(_ label: String, value: Int, color: Color) -> some View {
        let v = max(0, min(100, value))
        return HStack(spacing: 8) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.65)).frame(width: 58, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(color).frame(width: max(0, g.size.width * CGFloat(v) / 100.0))
                }
            }
            .frame(height: 6)
            Text("\(v)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white.opacity(0.8)).frame(width: 26, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var pinnedFacts: [String] { StoryLogic.normalizePinnedFacts(story["pinned_facts"]) }

    private var pinnedSection: some View {
        let pinned = pinnedFacts
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("ALWAYS REMEMBER").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Text("\(pinned.count) / \(StoryLogic.pinnedMaxFacts)")
                    .font(.caption2.weight(.semibold)).monospacedDigit().foregroundStyle(.white.opacity(0.45))
            }
            Text("Pinned canon for this story only \u{2014} sent to the model with every beat and never overwritten by recaps. The AI can also pin durable facts automatically when it writes a recap; remove any you don\u{2019}t want.")
                .font(.caption2).foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
            if pinned.isEmpty {
                emptyNote("Nothing pinned yet. Pin exact details you want the story to always keep \u{2014} player preferences, promises, names, rules of the world.")
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(pinned.enumerated()), id: \.offset) { item in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\u{2022}").font(.caption.weight(.bold)).foregroundStyle(accent.opacity(0.9))
                            Text(item.element).font(.caption).foregroundStyle(.white.opacity(0.84))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            Button("Remove") {
                                var next = pinned
                                if item.offset < next.count { next.remove(at: item.offset) }
                                player.setPinnedFacts(next)
                            }
                            .font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.55))
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            HStack(spacing: 7) {
                TextField("e.g. Player dislikes salt on eggs", text: $newPin)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    .onSubmit { addPinnedFact() }
                    .submitLabel(.done)
                    .accessibilityIdentifier("sheet-pin-input")
                Button {
                    addPinnedFact()
                } label: {
                    Text("Pin fact").font(.caption.weight(.semibold)).foregroundStyle(accent)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(Capsule().fill(accent.opacity(0.16)))
                        .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("sheet-pin-add")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 16)
    }

    private func addPinnedFact() {
        let v = newPin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        player.setPinnedFacts(pinnedFacts + [v])
        newPin = ""
    }

    private var recapSection: some View {
        let mem = memory
        let summary = storyString(mem?["summary"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let facts = ((mem?["facts"] as? [Any]) ?? []).map { storyString($0) }.filter { !$0.isEmpty }
        let threads = ((mem?["threads"] as? [Any]) ?? []).map { storyString($0) }.filter { !$0.isEmpty }
        let atTurn = StoryLogic.intVal(mem?["at_turn"]) ?? 0
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("STORY RECAP").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Button {
                    refreshRecap()
                } label: {
                    HStack(spacing: 5) {
                        if recapBusy { ProgressView().controlSize(.mini).tint(accent) }
                        Text(recapBusy ? "Writing recap\u{2026}" : (mem == nil ? "Write recap" : "Refresh recap"))
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(0.16)))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(recapBusy)
                .accessibilityIdentifier("sheet-refresh-memory")
            }
            if !summary.isEmpty {
                Text(summary).font(.footnote).foregroundStyle(.white.opacity(0.86)).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if !facts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(facts.enumerated()), id: \.offset) { item in
                            recapBullet("Fact", item.element)
                        }
                    }
                }
                if !threads.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(threads.enumerated()), id: \.offset) { item in
                            recapBullet("Open thread", item.element)
                        }
                    }
                }
                Text("\(atTurn > 0 ? "Updated after beat \(atTurn)" : "Recap") \u{00B7} used automatically to keep long stories consistent")
                    .font(.caption2).foregroundStyle(.white.opacity(0.45))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                emptyNote("No recap yet. Lantern writes a story bible every 8 beats (and whenever you tap \u{201C}Write recap\u{201D}) and feeds it back to the model so long stories stay consistent.")
            }
            if !recapNote.isEmpty {
                Text(recapNote).font(.caption).foregroundStyle(Color(red: 0.55, green: 0.86, blue: 0.66))
            }
            if !recapError.isEmpty {
                Text(recapError).font(.caption).foregroundStyle(lanternRed)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 16)
    }

    private func recapBullet(_ label: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text("\(label):").font(.caption.weight(.bold)).foregroundStyle(accent.opacity(0.9))
            Text(text).font(.caption).foregroundStyle(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func refreshRecap() {
        guard !recapBusy else { return }
        recapError = ""
        recapNote = ""
        recapBusy = true
        let sid = player.storyID
        Task { @MainActor in
            // The PC writes the recap from its own copy: flush the pending story push first.
            guard await library.pushStoryNow(player.story) else {
                recapBusy = false
                guard player.storyID == sid else { return }
                recapError = "Sync with your PC first, then try the recap again."
                return
            }
            let res = await ImageStore.shared.storyMemory(storyID: sid)
            recapBusy = false
            guard player.storyID == sid else { return }
            if let mem = res.memory {
                let before = Set(player.pinnedFacts.map { $0.lowercased() })
                player.applyMemory(mem, pinned: res.pinned)
                let added = player.pinnedFacts.filter { !before.contains($0.lowercased()) }.count
                recapNote = added > 0 ? "Recap updated \u{00B7} \(added) fact\(added == 1 ? "" : "s") pinned." : "Recap updated."
            } else {
                recapError = res.error ?? "Could not write the recap. Try again when your PC is reachable."
            }
        }
    }
}

/// Timeline (PC #modal-timeline): every beat newest-first with "Branch from here"/"Rewind & branch".
/// Branching goes through `player.branchStory(upTo:)` + `player.switchToStory(_:)`; the original is untouched.
struct TimelineSheetView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var branchBusy = false
    @State private var branchError = ""

    private var parentTitle: String {
        let live = player.parentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        return live.isEmpty ? storyString(player.story["parent_title"]).trimmingCharacters(in: .whitespacesAndNewlines) : live
    }
    private var parentID: String { storyString(player.story["parent_id"]) }
    private var branchedAt: Int { StoryLogic.intVal(player.story["branched_at_turn"]) ?? 0 }

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if !parentTitle.isEmpty || !parentID.isEmpty {
                            Text("Branched from \u{201C}\(parentTitle.isEmpty ? "an earlier story" : parentTitle)\u{201D}\(branchedAt > 0 ? " at beat \(branchedAt)" : ""). Your original is untouched.")
                                .font(.caption).foregroundStyle(.white.opacity(0.72))
                                .padding(11)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .glassCapsule(tint: lanternAccent, tintOpacity: 0.14, border: lanternAccent.opacity(0.28),
                                              shadowOpacity: 0, shadowRadius: 0, shadowY: 0)
                        }
                        if !branchError.isEmpty {
                            Text(branchError).font(.caption).foregroundStyle(lanternRed)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if player.turns.isEmpty {
                            Text("No beats yet.").font(.footnote).foregroundStyle(.white.opacity(0.55)).padding(.top, 20)
                        } else {
                            ForEach(Array(player.turns.indices.reversed()), id: \.self) { i in
                                turnRow(index: i, turn: player.turns[i], total: player.turns.count)
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Timeline")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func turnRow(index i: Int, turn t: [String: Any], total: Int) -> some View {
        let isLatest = i == total - 1
        let action = storyString(t["player_action"])
        let say = storyString(t["player_say"])
        let narr = storyString(t["narration"])
        let scene = storyString(t["scene_name"])
        let rawTitle = [action, say, narr, scene].first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) ?? "Beat \(i + 1)"
        let title = rawTitle.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let snip = [scene, storyString(t["dialogue"]), narr]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: " \u{00B7} ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return HStack(alignment: .top, spacing: 10) {
            Text("\(i + 1)")
                .font(.caption.weight(.bold)).monospacedDigit()
                .foregroundStyle(isLatest ? Color(red: 0.09, green: 0.07, blue: 0.04) : .white.opacity(0.8))
                .frame(width: 26, height: 26)
                .background(Circle().fill(isLatest ? lanternAccent : Color.white.opacity(0.10)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title.isEmpty ? "Beat \(i + 1)" : title)
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Text(snip.isEmpty ? "\u{2014}" : snip)
                    .font(.caption2).foregroundStyle(.white.opacity(0.55))
                    .lineLimit(2).multilineTextAlignment(.leading)
                Button {
                    branch(from: i)
                } label: {
                    Text(isLatest ? "Branch from here" : "Rewind & branch")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(lanternAccent)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(lanternAccent.opacity(0.16)))
                        .overlay(Capsule().strokeBorder(lanternAccent.opacity(0.30), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(branchBusy || player.busy)
                .opacity((branchBusy || player.busy) ? 0.5 : 1)
                .padding(.top, 2)
                .accessibilityIdentifier("timeline-branch-\(i + 1)")
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 13, open: isLatest)
    }

    private func branch(from i: Int) {
        guard !branchBusy, !player.busy else { return }
        branchError = ""
        branchBusy = true
        if let branch = player.branchStory(upTo: i + 1) {
            player.switchToStory(branch)
            branchBusy = false
            dismiss()
        } else {
            branchBusy = false
            branchError = "Couldn't create the branch. Branches are made on your PC \u{2014} check that it's connected (phone-only stories need to sync first)."
        }
    }
}

/// Solid rounded play triangle (Apple Music style); used for the in-bubble prev/next arrows.
/// Opacity is applied AFTER compositing so the fill/stroke seam never shows as an outline.
struct PlayTriangleGlyph: View {
    let pointingRight: Bool
    var body: some View {
        let shape = RoundedTriangleShape(pointingRight: pointingRight)
        ZStack {
            shape.fill(Color.white)
            shape.stroke(Color.white, style: StrokeStyle(lineWidth: 2.8, lineJoin: .round))
        }
        .frame(width: 8.5, height: 10.5)
        .compositingGroup()
        .opacity(0.46)
    }
}

struct RoundedTriangleShape: Shape {
    let pointingRight: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        if pointingRight {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            p.move(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

/// Memoizes the expensive text derivations (streaming beat dict, bubble pages, attributed
/// dialogue) across the many body re-evaluations that happen while a beat streams/reveals.
final class StoryTextCache: ObservableObject {
    var liveKey = ""
    var liveBeat: [String: Any]?
    var pagesKey = ""
    var pages: [(say: String?, narration: String?, dialogue: String?)] = []
    var attrKey = ""
    var attrVal = AttributedString()
    // Stable streaming chunking: finalized chunks stay fixed while the tail grows.
    var streamNarrText = ""
    var streamNarrDone = 0
    var streamNarrChunks: [String] = []
    var streamDialText = ""
    var streamDialDone = 0
    var streamDialChunks: [String] = []

    func resetStreamChunks() {
        streamNarrText = ""
        streamNarrDone = 0
        streamNarrChunks = []
        streamDialText = ""
        streamDialDone = 0
        streamDialChunks = []
    }
}

/// Smooth display-link streaming reveal: follows the model's growing partial narration/dialogue
/// and shows a prefix that catches up smoothly (no blinking caret, no token-size jumps).
/// Driven by CADisplayLink so characters advance in sync with the screen instead of a jittery timer.
final class StreamRevealModel: NSObject, ObservableObject {
    @Published private(set) var shownNarr = 0
    @Published private(set) var shownDial = 0
    @Published private(set) var caughtUp = false
    private var targetNarr = ""
    private var targetDial = ""
    private var link: CADisplayLink?
    private var lastTs: CFTimeInterval = 0
    private var acc = 0.0
    private var speed = 26.0

    func reset() {
        link?.invalidate()
        link = nil
        lastTs = 0
        targetNarr = ""
        targetDial = ""
        shownNarr = 0
        shownDial = 0
        caughtUp = false
        acc = 0
        speed = baseCPS()
    }

    private func baseCPS() -> Double {
        let sp = UserDefaults.standard.string(forKey: "lantern.textSpeed") ?? "normal"
        if sp == "slow" { return 18 }
        if sp == "fast" { return 38 }
        return 26
    }

    func update(narr: String, dial: String) {
        let beforeN = targetNarr.count
        let beforeD = targetDial.count
        targetNarr = narr
        targetDial = dial
        shownNarr = min(shownNarr, narr.count)
        shownDial = min(shownDial, dial.count)
        if narr.count > beforeN || dial.count > beforeD || shownNarr < narr.count || shownDial < dial.count {
            caughtUp = false
        }
        let rem = max(0, narr.count - shownNarr) + max(0, dial.count - shownDial)
        let hasText = !narr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !dial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if rem > 0 {
            if link == nil { start() }
        } else if hasText {
            if link != nil {
                link?.invalidate()
                link = nil
                lastTs = 0
                acc = 0
            }
            caughtUp = true
        }
    }

    func prefixNarr(_ target: String) -> String {
        guard shownNarr < target.count else { return target }
        return String(target.prefix(max(0, shownNarr)))
    }

    func prefixDial(_ target: String) -> String {
        guard shownDial < target.count else { return target }
        return String(target.prefix(max(0, shownDial)))
    }

    private func start() {
        link?.invalidate()
        speed = baseCPS()
        acc = 0
        lastTs = 0
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        l.add(to: .main, forMode: .common)
        link = l
    }

    @objc private func tick(_ link: CADisplayLink) {
        if lastTs == 0 { lastTs = link.timestamp }
        let dt = min(0.1, max(0.0, link.timestamp - lastTs))
        lastTs = link.timestamp
        let remN = max(0, targetNarr.count - shownNarr)
        let remD = max(0, targetDial.count - shownDial)
        let rem = remN + remD
        if rem <= 0 {
            acc = 0
            link.invalidate()
            self.link = nil
            lastTs = 0
            if !targetNarr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                !targetDial.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                caughtUp = true
            }
            return
        }
        // Slightly slower, gentler catch-up than before: stays readable and never bursts.
        let wanted = baseCPS() + min(16.0, Double(rem) * 0.32)
        speed += (wanted - speed) * (1 - exp(-dt / 0.30))
        acc += dt * speed
        let take = Int(acc)
        if take >= 1 {
            acc -= Double(take)
            var left = take
            let kn = min(left, remN)
            if kn > 0 {
                shownNarr += kn
                left -= kn
            }
            if left > 0 { shownDial += min(left, remD) }
        }
    }
}

/// Store a painted outfit sprite returned by PC /api/character with `outfit`: the server story carries
/// the refreshed `character_outfits`; fall back to patching the slot locally when it doesn't.
@MainActor
func applyPaintedOutfit(_ player: StoryPlayer, url: String, mood: String, outfit: String, serverStory: [String: Any]?) {
    var updated = player.story
    if let s = serverStory {
        for key in ["character_outfits", "character_images", "character_image", "character_mood", "character_prompt", "guests"] {
            if let v = s[key] { updated[key] = v }
        }
    }
    var slots = (updated["character_outfits"] as? [String: Any]) ?? [:]
    var slotKey = outfit
    if slots[slotKey] == nil, let hit = slots.keys.first(where: { $0.lowercased() == outfit.lowercased() }) { slotKey = hit }
    var slot = (slots[slotKey] as? [String: Any]) ?? [:]
    var imgs = (slot["images"] as? [String: Any]) ?? [:]
    if imgs[mood] == nil {
        imgs[mood] = url
        slot["images"] = imgs
        if storyString(slot["image"]).isEmpty { slot["image"] = url }
        slots[slotKey] = slot
        updated["character_outfits"] = slots
    }
    player.applyStoryEdit(updated)
}

/// Time-of-day tint phase (PC `phaseFromHour`).
enum AtmospherePhase: Equatable {
    case dawn, day, dusk, night

    /// Exact PC `#time-tint[data-phase]` gradients and opacity (static/style.css).
    var stops: [Gradient.Stop] {
        func c(_ r: Double, _ g: Double, _ b: Double, _ a: Double) -> Color {
            Color(red: r / 255.0, green: g / 255.0, blue: b / 255.0).opacity(a)
        }
        switch self {
        case .dawn:
            return [.init(color: c(255, 160, 120, 0.22), location: 0),
                    .init(color: c(120, 140, 220, 0.12), location: 1)]
        case .day:
            return [.init(color: c(255, 244, 214, 0.12), location: 0),
                    .init(color: c(255, 255, 255, 0.0), location: 0.62),
                    .init(color: c(255, 255, 255, 0.0), location: 1)]
        case .dusk:
            return [.init(color: c(255, 120, 56, 0.24), location: 0),
                    .init(color: c(48, 24, 90, 0.36), location: 0.55),
                    .init(color: c(18, 12, 48, 0.48), location: 1)]
        case .night:
            return [.init(color: c(10, 20, 64, 0.44), location: 0),
                    .init(color: c(4, 8, 28, 0.62), location: 0.60),
                    .init(color: c(2, 4, 18, 0.70), location: 1)]
        }
    }

    var opacity: Double { self == .day ? 0.6 : 1.0 }
}

/// Procedural weather kinds (PC `weatherKindOf`).
enum WeatherKind: String, Equatable {
    case none, rain, snow, fog, ember, firefly, leaf

    static func from(_ text: String) -> WeatherKind {
        let w = text.lowercased()
        if w.isEmpty { return .none }
        if matches("thunder|storm|lightning|tempest|squall", w) { return .rain }
        if matches("rain|drizzle|shower|downpour|monsoon|wet", w) { return .rain }
        if matches("snow|blizzard|sleet|frost|hail|flurr", w) { return .snow }
        if matches("fog|mist|haze|smog", w) { return .fog }
        if matches("ember|ash|lava|inferno|wildfire", w) { return .ember }
        if matches("firefl|glow ?worm", w) { return .firefly }
        if matches("leaf|leaves|autumn|windy|gust|gale|breeze|petal|blossom", w) { return .leaf }
        return .none
    }

    private static func matches(_ pattern: String, _ text: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) != nil
    }
}

/// Non-interactive overlay on the story background: a soft time-of-day tint plus procedural weather
/// particles drawn on a Canvas (rain / snow / fog / embers / fireflies / leaves). No external assets.
struct AtmosphereOverlay: View {
    let phase: AtmospherePhase
    let weather: WeatherKind
    let animate: Bool

    var body: some View {
        ZStack {
            LinearGradient(gradient: Gradient(stops: phase.stops), startPoint: .top, endPoint: .bottom)
                .opacity(phase.opacity)
                .animation(.easeInOut(duration: 1.6), value: phase)
            if weather != .none {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !animate)) { timeline in
                    Canvas { context, size in
                        let t = animate ? timeline.date.timeIntervalSinceReferenceDate : 0
                        draw(&context, size: size, time: t)
                    }
                }
            }
        }
        .allowsHitTesting(false)
    }

    /// Deterministic pseudo-random in 0..<1 so particles stay stable across redraws.
    private func rnd(_ i: Int, _ salt: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(salt) * 78.233) * 43758.5453
        return v - floor(v)
    }

    private func lerp(_ a: Double, _ b: Double, _ p: Double) -> Double { a + (b - a) * p }
    private func easeInOut(_ p: Double) -> Double { 0.5 - 0.5 * cos(max(0, min(1, p)) * Double.pi) }

    /// Piecewise-linear keyframe lookup for CSS opacity/transform tracks.
    private func keyframes(_ p: Double, _ keys: [(Double, Double)]) -> Double {
        if p <= keys[0].0 { return keys[0].1 }
        for i in 1..<keys.count {
            let (t0, v0) = keys[i - 1]
            let (t1, v1) = keys[i]
            if p <= t1 { return v0 + (v1 - v0) * ((p - t0) / max(1e-9, t1 - t0)) }
        }
        return keys[keys.count - 1].1
    }

    /// Port of the PC CSS weather particles (static/extras.js + style.css) so the iOS look matches:
    /// long slanted rain streaks, drifting glowing snow, shuttling fog banks, rising embers,
    /// pulsing fireflies and tumbling autumn leaves.
    private func draw(_ ctx: inout GraphicsContext, size: CGSize, time t: Double) {
        let w = Double(size.width), h = Double(size.height)
        guard w > 1, h > 1 else { return }
        switch weather {
        case .none:
            break
        case .rain:
            // 78 drops (35% heavy); 16vh/22vh long, 8deg tilt, fall -20vh -> 120vh while sliding -12vw.
            for i in 0..<78 {
                let heavy = rnd(i, 6) < 0.35
                let dur = 0.55 + rnd(i, 2) * 0.60
                let prog = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 1)
                let x0 = rnd(i, 1) * 1.23 * w - 0.15 * w
                let x = x0 - 0.12 * w * prog
                let y = -0.20 * h + prog * 1.40 * h
                let len = max(46.0, (heavy ? 0.22 : 0.16) * h)
                let dx = sin(8.0 * Double.pi / 180.0) * len / 2
                let dy = cos(8.0 * Double.pi / 180.0) * len / 2
                let top = CGPoint(x: x + dx, y: y - dy)
                let bottom = CGPoint(x: x - dx, y: y + dy)
                var p = Path()
                p.move(to: top)
                p.addLine(to: bottom)
                let a = (0.35 + rnd(i, 5) * 0.50) * 0.62
                let shade = Gradient(colors: [Color(red: 190 / 255.0, green: 220 / 255.0, blue: 1.0).opacity(0),
                                              Color(red: 200 / 255.0, green: 225 / 255.0, blue: 1.0).opacity(a)])
                ctx.stroke(p, with: .linearGradient(shade, startPoint: top, endPoint: bottom),
                           style: StrokeStyle(lineWidth: heavy ? 2.0 : 1.5, lineCap: .round))
            }
        case .snow:
            // 54 flakes, 4-9px, 8-17s drift: -12vh -> 55vh (+drift) -> 122vh (-0.6*drift).
            for i in 0..<54 {
                let dur = 8.0 + rnd(i, 2) * 9.0
                let prog = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 1)
                let left = (rnd(i, 1) * 1.23 - 0.15) * w
                let drift = (rnd(i, 6) * 18.0 - 9.0) / 100.0 * w
                let ox: Double
                if prog <= 0.5 { ox = drift * (prog / 0.5) }
                else { ox = drift * (1.0 - 3.2 * (prog - 0.5)) }
                let x = left + ox
                let y = -0.12 * h + prog * 1.34 * h
                let r = (4.0 + rnd(i, 4) * 5.0) / 2.0
                let glow = CGRect(x: x - r - 3, y: y - r - 3, width: (r + 3) * 2, height: (r + 3) * 2)
                ctx.fill(Path(ellipseIn: glow), with: .color(Color.white.opacity(0.16)))
                let rect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.82)))
                let core = CGRect(x: x - r * 0.45, y: y - r * 0.45, width: r * 0.9, height: r * 0.9)
                ctx.fill(Path(ellipseIn: core), with: .color(Color.white.opacity(0.95)))
            }
        case .fog:
            // 5 banks, 70vw x 36vh, alternate shuttling -28vw -> +28vw, rising -4vh and scaling to 1.2.
            for i in 0..<5 {
                let dur = 18.0 + rnd(i, 2) * 16.0
                let cycle = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 2)
                let p = cycle <= 1 ? cycle : 2 - cycle
                let ep = easeInOut(p)
                let leftVw = -25.0 + Double(i) * 24.0 + (rnd(i, 1) * 10.0 - 5.0)
                let topPct = 18.0 + rnd(i, 4) * 44.0
                let tx = lerp(-28.0, 28.0, ep) / 100.0 * w
                let ty = lerp(0.0, -4.0, ep) / 100.0 * h
                let cx = (leftVw + 35.0) / 100.0 * w + tx
                let cy = topPct / 100.0 * h + 0.18 * h + ty
                let rx = 0.35 * w * lerp(1.0, 1.2, ep)
                let ry = 0.18 * h
                let alpha = 0.35 + rnd(i, 5) * 0.37
                let fogC = Color(red: 220 / 255.0, green: 226 / 255.0, blue: 238 / 255.0)
                let shade = Gradient(stops: [.init(color: fogC.opacity(0.34 * alpha), location: 0),
                                             .init(color: fogC.opacity(0.0), location: 0.70),
                                             .init(color: fogC.opacity(0.0), location: 1)])
                var g = ctx
                g.translateBy(x: cx, y: cy)
                g.scaleBy(x: 1, y: ry / max(1, rx))
                let circle = Path(ellipseIn: CGRect(x: -rx, y: -rx, width: rx * 2, height: rx * 2))
                g.fill(circle, with: .radialGradient(shade, center: .zero, startRadius: 0, endRadius: rx))
            }
        case .ember:
            // 30 embers, 5px, ease-in rise 0 -> -115vh, drift +/-8vw, fade in by 15% then out.
            for i in 0..<30 {
                let dur = 6.0 + rnd(i, 2) * 7.0
                let prog = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 1)
                let ep = pow(prog, 2.2)
                let x = (rnd(i, 1) * 1.23 - 0.15) * w + (rnd(i, 6) * 16.0 - 8.0) / 100.0 * w * ep
                let y = 1.05 * h - ep * 1.15 * h
                let r = 2.5 * (0.7 + 0.4 * prog)
                let env = prog < 0.15 ? (prog / 0.15) * 0.9 : 0.9 * (1.0 - (prog - 0.15) / 0.85)
                let a = max(0, env)
                let glow = CGRect(x: x - r * 3.2, y: y - r * 3.2, width: r * 6.4, height: r * 6.4)
                ctx.fill(Path(ellipseIn: glow), with: .color(Color(red: 1.0, green: 160 / 255.0, blue: 70 / 255.0).opacity(a * 0.30)))
                let core = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                let emberC = Color(red: 1.0, green: 210 / 255.0, blue: 130 / 255.0)
                ctx.fill(Path(ellipseIn: core), with: .color(emberC.opacity(a * 0.90)))
                let hot = CGRect(x: x - r * 0.45, y: y - r * 0.45, width: r * 0.9, height: r * 0.9)
                ctx.fill(Path(ellipseIn: hot), with: .color(Color(red: 1.0, green: 140 / 255.0, blue: 60 / 255.0).opacity(a * 0.5)))
            }
        case .firefly:
            // 20 fireflies, 6px, bottom 10%, drift +/-12vw up -12vh at 45%, pulsing opacity track.
            let opKeys: [(Double, Double)] = [(0.0, 0.0), (0.15, 0.85), (0.45, 0.35), (0.70, 0.90), (0.85, 0.30), (1.0, 0.0)]
            for i in 0..<20 {
                let dur = 9.0 + rnd(i, 2) * 9.0
                let prog = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 1)
                let bx = (rnd(i, 1) * 1.23 - 0.15) * w
                let by = 0.90 * h - 3.0
                let drift = (rnd(i, 4) * 24.0 - 12.0) / 100.0 * w
                let q: Double
                if prog <= 0.45 { q = easeInOut(prog / 0.45) }
                else { q = easeInOut((1.0 - prog) / 0.55) }
                let x = bx + drift * q
                let y = by - 0.12 * h * q
                let pulse = keyframes(prog, opKeys)
                let r = 3.0
                let glow = CGRect(x: x - r * 2.8, y: y - r * 2.8, width: r * 5.6, height: r * 5.6)
                ctx.fill(Path(ellipseIn: glow), with: .color(Color(red: 200 / 255.0, green: 1.0, blue: 130 / 255.0).opacity(pulse * 0.22)))
                let core = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: core), with: .color(Color(red: 244 / 255.0, green: 1.0, blue: 176 / 255.0).opacity(pulse * 0.90)))
            }
        case .leaf:
            // 22 leaves, 10x6px, left -4% blown -8vw -> 112vw, falling 5-30vh, 540deg spin.
            let opKeys: [(Double, Double)] = [(0.0, 0.0), (0.12, 0.85), (1.0, 0.10)]
            for i in 0..<22 {
                let dur = 6.0 + rnd(i, 2) * 7.0
                let prog = (t / dur + rnd(i, 3)).truncatingRemainder(dividingBy: 1)
                let x = (-0.12 + 1.20 * prog) * w
                let topPct = 8.0 + rnd(i, 4) * 62.0
                let fall = (5.0 + rnd(i, 5) * 25.0) / 100.0 * h
                let y = topPct / 100.0 * h + prog * fall
                let alpha = keyframes(prog, opKeys)
                let angle = prog * 540.0 * Double.pi / 180.0
                var leaf = ctx
                leaf.translateBy(x: x, y: y)
                leaf.rotate(by: .radians(angle))
                let rect = CGRect(x: -5, y: -3, width: 10, height: 6)
                leaf.fill(Path(ellipseIn: rect), with: .color(Color(red: 230 / 255.0, green: 160 / 255.0, blue: 80 / 255.0).opacity(alpha * 0.75)))
            }
        }
    }
}

/// PC `richNodes` parity: single-line inline markup where `**bold**` becomes bold and `*italic*`
/// becomes italic; an unmatched `*` (or one spanning a newline) stays literal, and angle brackets
/// stay plain text. Mirrors the exe regex `/\*\*([^*\n]+)\*\*|\*([^*\n]+)\*/g`.
private let richInlineRegex: NSRegularExpression? = try? NSRegularExpression(
    pattern: "\\*\\*([^*\\n]+)\\*\\*|\\*([^*\\n]+)\\*")

func richInline(_ raw: String) -> AttributedString {
    let ns = raw as NSString
    guard let re = richInlineRegex else { return AttributedString(raw) }
    var out = AttributedString()
    var last = 0
    for m in re.matches(in: raw, range: NSRange(location: 0, length: ns.length)) {
        if m.range.location > last {
            out += AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last)))
        }
        if m.range(at: 1).location != NSNotFound {
            var piece = AttributedString(ns.substring(with: m.range(at: 1)))
            piece.inlinePresentationIntent = .stronglyEmphasized
            out += piece
        } else {
            var piece = AttributedString(ns.substring(with: m.range(at: 2)))
            piece.inlinePresentationIntent = .emphasized
            out += piece
        }
        last = m.range.location + m.range.length
    }
    if last < ns.length {
        out += AttributedString(ns.substring(with: NSRange(location: last, length: ns.length - last)))
    }
    return out
}

/// Invisible lifecycle watcher: calls `onFinish` whenever a page's typewriter completes.
struct TypingFinishWatcher: View {
    @ObservedObject var hub: StoryTypingHub
    var key: String = ""
    let onFinish: () -> Void
    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .onChange(of: hub.finishTick) { _, _ in
                if key.isEmpty || hub.finishedKey == key { onFinish() }
            }
    }
}

/// Coordinates the single active bubble typewriter: lets the bubble arrows skip the current
/// animation, and tells StoryScreenView when a page finished typing so it can be marked read.
@MainActor
final class StoryTypingHub: ObservableObject {
    static let shared = StoryTypingHub()
    @Published private(set) var skipTick = 0
    @Published private(set) var finishTick = 0
    @Published private(set) var finishedKey = ""
    @Published private(set) var isAnimating = false
    private var active = 0
    func begin() {
        active += 1
        if !isAnimating { isAnimating = true }
    }
    func end() {
        active = max(0, active - 1)
        if active == 0 && isAnimating { isAnimating = false }
    }
    func skipAll() { if active > 0 { skipTick &+= 1 } }
    func finish(_ key: String = "") { finishedKey = key; finishTick &+= 1 }
}

/// Typewriter text that honours the "Text speed" setting (slow / normal / fast / instant).
/// `instant` renders the full text right away; the others reveal characters over time.
struct RevealText: View {
    let text: String
    let speed: String
    var markdown: Bool = false
    var italic: Bool = false
    var revealKey: String = ""
    @ObservedObject private var typingHub = StoryTypingHub.shared
    @State private var shown = 0

    private var full: AttributedString {
        var a = markdown ? richInline(text) : AttributedString(text)
        if italic {
            for run in a.runs {
                var intent = run.inlinePresentationIntent ?? []
                intent.insert(.emphasized)
                a[run.range].inlinePresentationIntent = intent
            }
        }
        return a
    }
    private var charsPerSecond: Double {
        switch speed {
        case "slow": return 18
        case "normal": return 26
        case "fast": return 38
        default: return 0
        }
    }
    private func visible(_ a: AttributedString, _ count: Int) -> AttributedString {
        if speed == "instant" || count >= a.characters.count { return a }
        let n = max(0, min(count, a.characters.count))
        let end = a.characters.index(a.startIndex, offsetBy: n)
        return AttributedString(a[..<end])
    }
    private var taskKey: String { revealKey + "\u{1F}" + text + "\u{1F}" + speed }
    private var totalChars: Int { full.characters.count }
    private func skipToEnd() {
        if shown < totalChars { shown = totalChars }
    }
    @ViewBuilder
    var body: some View {
        let f = full
        if speed == "instant" {
            // Streaming / instant beats show the full text directly: one Text layout, no hidden
            // reserve copy and no per-update task restart (much lighter while the AI is typing).
            Text(f)
                .onAppear { Task { @MainActor in typingHub.finish(revealKey) } }
        } else {
            ZStack(alignment: .topLeading) {
                Text(f).opacity(0).accessibilityHidden(true)
                Text(visible(f, shown))
            }
            .task(id: taskKey) { await runTypewriter(f) }
            .onChange(of: typingHub.skipTick) { _, _ in skipToEnd() }
        }
    }
    @MainActor
    private func runTypewriter(_ f: AttributedString) async {
        let chars = Array(f.characters)
        let total = chars.count
        shown = 0
        guard total > 0 else { return }
        typingHub.begin()
        defer { typingHub.end() }
        let cps = charsPerSecond
        var acc = 0.0
        var last = Date()
        while shown < total {
            try? await Task.sleep(nanoseconds: 16_666_667)
            if Task.isCancelled { return }
            if shown >= total { break }
            let now = Date()
            let dt = min(0.1, max(0.0, now.timeIntervalSince(last)))
            last = now
            acc += dt * cps
            while acc >= 1, shown < total {
                let ch = chars[shown]
                shown += 1
                acc -= 1
                if ".!?".contains(ch) { acc -= 8 }
                else if ",;:-".contains(ch) { acc -= 3 }
                else if ch == " " { acc -= 0.35 }
            }
        }
        if Task.isCancelled { return }
        typingHub.finish(revealKey)
    }
}

/// Collapses paragraph breaks / whitespace runs to single spaces (matches the PC bubble, which
/// keeps prose flowing without blank-line gaps that waste lines and trigger truncation).
func normalizedProse(_ raw: String) -> String {
    raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

/// Zeta-style single paragraph: dim italic narration/action flows straight into the white bold
/// spoken dialogue with only a space between them -- one attributed string, no line break, no quotes.
func beatSpeechAttributed(narration: String?, dialogue: String?) -> AttributedString {
    var out = AttributedString()
    if let n = narration, !n.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        out += narrationAttributed(n)
    }
    if let d = dialogue, !d.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        if !out.characters.isEmpty { out += AttributedString("\u{00A0}\u{00A0}\u{00A0}") }
        out += speechAttributed(d)
    }
    return out
}

/// Narration/action text: unquoted prose is dim italic; any quoted speech inside it is shown as
/// spoken white text (quote marks hidden) so the narrator never appears to talk in quotes.
func narrationAttributed(_ raw: String) -> AttributedString {
    let raw = normalizedProse(raw)
    let sayColor = Color.white
    let actColor = Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.62)
    let segs = StoryLogic.speechSegments(raw)
    var out = AttributedString()
    for (i, seg) in segs.enumerated() {
        if i > 0 { out += AttributedString(" ") }
        var piece = richInline(seg.text)
        for run in Array(piece.runs) {
            piece[run.range].foregroundColor = seg.spoken ? sayColor : actColor
            var intent = run.inlinePresentationIntent ?? []
            if seg.spoken {
                intent.insert(.stronglyEmphasized)
                intent.remove(.emphasized)
            } else {
                intent.remove(.stronglyEmphasized)
                intent.insert(.emphasized)
            }
            piece[run.range].inlinePresentationIntent = intent
        }
        out += piece
    }
    return out
}

/// PC `.dlg-say` / `.dlg-narr` in one bubble: quoted speech is white + bold, surrounding action is
/// dimmed italic text, and inline `*italic*` / `**bold**` markup works in both.
func speechAttributed(_ raw: String) -> AttributedString {
    let sayColor = Color.white
    let actColor = Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.62)
    var out = AttributedString()
    // PC parity: a dialogue field is only split into quoted speech + dim action when it actually
    // contains double quotes (mixed: /["\u{201C}\u{201D}\u{00AB}\u{00BB}]/ in app.js). Single
    // quotes inside spoken text ('good enough', 'don't'-style quotes) must not flip the rest of
    // the line to dim narration.
    let hasDoubleQuotes = raw.rangeOfCharacter(from: CharacterSet(charactersIn: "\"\u{201C}\u{201D}\u{00AB}\u{00BB}")) != nil
    let segs = hasDoubleQuotes ? StoryLogic.speechSegments(raw) : []
    // No double quotes: treat the whole line as spoken (white bold), like the default dialogue look.
    if segs.isEmpty || !segs.contains(where: { $0.spoken }) {
        var piece = richInline(raw)
        for run in Array(piece.runs) {
            piece[run.range].foregroundColor = sayColor
            var intent = run.inlinePresentationIntent ?? []
            intent.insert(.stronglyEmphasized)
            piece[run.range].inlinePresentationIntent = intent
        }
        return piece
    }
    for (i, seg) in segs.enumerated() {
        if i > 0 { out += AttributedString(" ") }
        var piece = richInline(seg.text)
        for run in Array(piece.runs) {
            piece[run.range].foregroundColor = seg.spoken ? sayColor : actColor
            var intent = run.inlinePresentationIntent ?? []
            if seg.spoken {
                intent.insert(.stronglyEmphasized)
                intent.remove(.emphasized)
            } else {
                intent.remove(.stronglyEmphasized)
                intent.insert(.emphasized)
            }
            piece[run.range].inlinePresentationIntent = intent
        }
        out += piece
    }
    return out
}

/// Typewriter for an `AttributedString` (quote-styled dialogue): invisible full copy reserves the
/// final layout so the bubble never jumps while the revealed prefix grows.
struct RevealAttributedText: View {
    let text: AttributedString
    let speed: String
    var revealKey: String = ""
    @ObservedObject private var typingHub = StoryTypingHub.shared
    @State private var shown = 0

    private var charsPerSecond: Double {
        switch speed {
        case "slow": return 18
        case "normal": return 26
        case "fast": return 38
        default: return 0
        }
    }
    private func visible(_ a: AttributedString, _ count: Int) -> AttributedString {
        if speed == "instant" || count >= a.characters.count { return a }
        let n = max(0, min(count, a.characters.count))
        let end = a.characters.index(a.startIndex, offsetBy: n)
        return AttributedString(a[..<end])
    }
    private var taskKey: String {
        revealKey + "\u{1F}" + speed + "\u{1F}" + String(text.characters.count) + "|" + String(text.runs.count)
    }
    private var totalChars: Int { text.characters.count }
    private func skipToEnd() {
        if shown < totalChars { shown = totalChars }
    }
    @ViewBuilder
    var body: some View {
        let f = text
        if speed == "instant" {
            Text(f)
                .frame(maxWidth: .infinity, alignment: .leading)
                .onAppear { Task { @MainActor in typingHub.finish(revealKey) } }
        } else {
            ZStack(alignment: .topLeading) {
                Text(f).opacity(0).accessibilityHidden(true)
                Text(visible(f, shown))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .task(id: taskKey) { await runTypewriter(f) }
            .onChange(of: typingHub.skipTick) { _, _ in skipToEnd() }
        }
    }
    @MainActor
    private func runTypewriter(_ f: AttributedString) async {
        let chars = Array(f.characters)
        let total = chars.count
        shown = 0
        guard total > 0 else { return }
        typingHub.begin()
        defer { typingHub.end() }
        let cps = charsPerSecond
        var acc = 0.0
        var last = Date()
        while shown < total {
            try? await Task.sleep(nanoseconds: 16_666_667)
            if Task.isCancelled { return }
            if shown >= total { break }
            let now = Date()
            let dt = min(0.1, max(0.0, now.timeIntervalSince(last)))
            last = now
            acc += dt * cps
            while acc >= 1, shown < total {
                let ch = chars[shown]
                shown += 1
                acc -= 1
                if ".!?".contains(ch) { acc -= 8 }
                else if ",;:-".contains(ch) { acc -= 3 }
                else if ch == " " { acc -= 0.35 }
            }
        }
        if Task.isCancelled { return }
        typingHub.finish(revealKey)
    }
}

// MARK: - Backlog

struct BacklogView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(Array(player.turns.enumerated()), id: \.offset) { item in
                                turnBlock(index: item.offset + 1, turn: item.element)
                            }
                            Color.clear.frame(height: 1).id("log-bottom")
                        }
                        .padding(16)
                    }
                    .onAppear {
                        DispatchQueue.main.async { proxy.scrollTo("log-bottom", anchor: .bottom) }
                    }
                }
            }
            .navigationTitle("Story log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func turnBlock(index: Int, turn: [String: Any]) -> some View {
        let scene = storyString(turn["scene_name"])
        let cal = StoryLogic.calendarPhrase(turn["calendar"] as? [String: Any])
        let say = storyString(turn["player_say"])
        let narr = storyString(turn["narration"])
        let speaker = storyString(turn["speaker"])
        let dlg = storyString(turn["dialogue"])
        let res = StoryLogic.resolvedCheck(turn)
        let action = storyString(turn["player_action"])
        let playerName = storyString(player.story["player_name"])
        let arriveName = storyString((turn["arrive"] as? [String: Any])?["name"])
        let arriveRole = storyString((turn["arrive"] as? [String: Any])?["role"])
        return VStack(alignment: .leading, spacing: 6) {
            Text("#\(index) \u{00B7} \(scene)\(cal.isEmpty ? "" : " \u{00B7} \(cal)")")
                .font(.caption2.weight(.semibold)).foregroundStyle(lanternAccent.opacity(0.8))
            if !action.isEmpty && action != say && action != StoryLogic.continueInstruction {
                Text("\(playerName.isEmpty ? "You" : playerName): \(action)")
                    .font(.caption).foregroundStyle(lanternAccent.opacity(0.9))
            }
            if !arriveName.isEmpty {
                Text("\(arriveName) enters the scene\(arriveRole.isEmpty ? "" : " \u{2014} \(arriveRole)")")
                    .font(.caption).foregroundStyle(lanternAccent.opacity(0.9))
            }
            if !say.isEmpty {
                Text(richInline(say)).font(.subheadline).foregroundStyle(.white.opacity(0.9))
            }
            if !narr.isEmpty {
                Text(richInline(narr)).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineSpacing(3)
            }
            if !dlg.isEmpty {
                Text(richInline("\(speaker.isEmpty ? "" : speaker + ": ")\(dlg)"))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
            if let res {
                Text("Dice \(res["roll"] ?? 0) \u{00B7} \(storyString(res["trait"])) \(res["target"] ?? 0)+ \u{00B7} \(storyString(res["verdict"]))")
                    .font(.caption).foregroundStyle(lanternAccent.opacity(0.85))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 12)
    }
}

// MARK: - Phone

struct PhoneView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    private var messages: [[String: Any]] { player.phoneMessages }
    private var charName: String { storyString(player.story["character_name"]) }

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 8) {
                                if messages.isEmpty {
                                    Text("No messages yet. \(charName) may text you as the story goes on.")
                                        .font(.footnote).foregroundStyle(.white.opacity(0.5))
                                        .padding(.top, 30)
                                }
                                ForEach(Array(messages.enumerated()), id: \.offset) { item in
                                    bubble(item.element).id(item.offset)
                                }
                                if player.phoneBusy {
                                    HStack {
                                        ProgressView()
                                        Text("\(charName) is typing…").font(.caption).foregroundStyle(.white.opacity(0.5))
                                        Spacer()
                                    }.padding(.horizontal, 4)
                                }
                            }
                            .padding(14)
                            .dismissKeyboardOnTap()
                        }
                        .scrollDismissesKeyboard(.immediately)
                        .onChange(of: messages.count) { _, newValue in
                            if newValue > 0 {
                                withAnimation { proxy.scrollTo(newValue - 1, anchor: .bottom) }
                            }
                        }
                    }
                    Divider().background(.white.opacity(0.1))
                    if let err = player.error {
                        Text(err).font(.caption).foregroundStyle(lanternRed)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 14).padding(.top, 6)
                    }
                    HStack(spacing: 8) {
                        TextField("Text \(charName)…", text: $draft)
                            .lineLimit(1)
                            .submitLabel(.send)
                            .onSubmit { sendText() }
                            .padding(10)
                            .glassField(radius: 14)
                            .foregroundStyle(.white)
                        Button {
                            sendText()
                        } label: {
                            Text("Send").font(.caption.weight(.bold))
                                .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                                .padding(.horizontal, 14).padding(.vertical, 9)
                                .background(Capsule().fill(lanternAccent))
                        }
                        .buttonStyle(PressableButtonStyle())
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || player.phoneBusy || runner.generating || runner.loading)
                        .opacity((draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || player.phoneBusy || runner.generating || runner.loading) ? 0.45 : 1)
                    }
                    .padding(12)
                }
            }
            .dismissKeyboardOnTap()
            .navigationTitle(charName.isEmpty ? "Phone" : charName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func sendText() {
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !player.phoneBusy, !runner.generating, !runner.loading else { return }
        draft = ""
        player.sendPhone(t, using: runner)
    }

    private func bubble(_ m: [String: Any]) -> some View {
        let mine = storyString(m["from"]) == "me"
        return HStack {
            if mine { Spacer(minLength: 40) }
            Text(storyString(m["text"]))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(mine ? 0.95 : 0.88))
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(mine ? lanternAccent.opacity(0.22) : Color.white.opacity(0.08)))
            if !mine { Spacer(minLength: 40) }
        }
    }
}

// MARK: - Saves

struct SavesView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var pendingDelete: String?
    @State private var confirmDeleteAll = false

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            TextField("Save label (optional)", text: $label)
                                .padding(10)
                                .glassField(radius: 12)
                                .foregroundStyle(.white)
                            Button {
                                player.createSave(label: label)
                                label = ""
                            } label: {
                                Text("Save").font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(Capsule().fill(lanternAccent.opacity(0.25)))
                                    .foregroundStyle(lanternAccent)
                            }
                            .buttonStyle(.plain)
                            .disabled(player.busy)
                        }
                        Text("\(player.saves.count) / \(StoryLogic.saveLimit) save points \u{00B7} autosave is always on")
                            .font(.caption).foregroundStyle(.white.opacity(0.45))
                        if !player.saves.isEmpty {
                            Button {
                                confirmDeleteAll = true
                            } label: {
                                Text("Delete all save points").font(.caption.weight(.semibold))
                                    .foregroundStyle(lanternRed.opacity(0.9))
                                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                                    .background(Capsule().fill(Color.red.opacity(0.1)))
                                    .overlay(Capsule().strokeBorder(lanternRed.opacity(0.25), lineWidth: 1))
                            }
                            .buttonStyle(PressableButtonStyle())
                            .accessibilityIdentifier("saves-delete-all")
                        }
                        if let err = player.error {
                            Text(err).font(.caption).foregroundStyle(lanternRed)
                        }
                        if player.saves.isEmpty {
                            Text("No save points yet. Use the field above to bookmark this moment; your progress is saved automatically too.")
                                .font(.footnote).foregroundStyle(.white.opacity(0.55))
                                .padding(.vertical, 8)
                        }
                        ForEach(Array(player.saves.reversed().enumerated()), id: \.offset) { item in
                            saveRow(item.element)
                        }
                    }
                    .padding(16)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Save points")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
        }
        .preferredColorScheme(.dark)
        .confirmationDialog("Delete all save points for this story?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { player.deleteAllSaves() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This story's save points are removed; the story itself and its autosave stay.")
        }
    }

    private func saveRow(_ s: [String: Any]) -> some View {
        let id = storyString(s["id"])
        let created = StoryLogic.intVal(s["created"]) ?? 0
        let date = Date(timeIntervalSince1970: TimeInterval(created))
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        let confirming = pendingDelete == id
        let bgRef = storyString(s["background_image"])
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                if !bgRef.isEmpty, let img = ImageStore.uiImage(ref: bgRef, maxPixel: 160) {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(storyString(s["label"])).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text("\(storyString(s["scene_name"])) \u{00B7} beat \(s["turn_count"] ?? 0) \u{00B7} \(df.string(from: date))")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                }
            }
            HStack(spacing: 10) {
                Button {
                    player.loadSave(id)
                    dismiss()
                } label: {
                    Text("Load").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(lanternAccent.opacity(0.22)))
                        .foregroundStyle(lanternAccent)
                }
                .buttonStyle(.plain).disabled(player.busy)
                Button {
                    if confirming {
                        player.deleteSave(id)
                        pendingDelete = nil
                    } else {
                        pendingDelete = id
                    }
                } label: {
                    Text(confirming ? "Sure? Delete" : "Delete").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(confirming ? 0.3 : 0.12)))
                        .foregroundStyle(lanternRed)
                }
                .buttonStyle(.plain).disabled(player.busy)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .innerCard(radius: 12)
    }
}

// MARK: - Story settings (meta + features + input assist)

struct StorySettingsView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @Binding var inStory: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var desc = ""
    @State private var dice = true
    @State private var phone = false
    @State private var status = false
    @State private var assist = false
    @State private var loaded = false
    @State private var exportBusy = ""
    @State private var exportNote = ""
    @State private var exportError = ""
    @State private var exportURL: URL?

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        section("STORY") {
                            field("Title") {
                                TextField("Title", text: $title)
                            }
                            field("Description") {
                                TextField("Short description", text: $desc, axis: .vertical).lineLimit(1...3)
                            }
                        }
                        section("FEATURES") {
                            toggleRow("Dice luck checks", isOn: $dice)
                            toggleRow("Phone messages", isOn: $phone)
                            toggleRow("Status HUD (location, weather, money, condition)", isOn: $status)
                        }
                        section("STORY DIRECTION") {
                            NavigationLink {
                                StoryDirectionView(player: player)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: "sliders.horizontal.3").font(.footnote.weight(.semibold)).foregroundStyle(lanternAccent)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Roleplay style, lorebook, sudden event & event cuts")
                                            .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                                            .multilineTextAlignment(.leading)
                                        Text("Shape how the narrator tells this story and what the model remembers")
                                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                                            .multilineTextAlignment(.leading)
                                    }
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.4))
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("story-direction-link")
                        }
                        section("INPUT") {
                            toggleRow("AI input assist (model rephrases your typed line)", isOn: $assist)
                        }
                        section("EXPORT") {
                            exportButton("Export reading copy (.html)", icon: "doc.richtext", fmt: "html")
                            exportButton("Export story pack (.zip)", icon: "shippingbox", fmt: "pack")
                            if let exportURL {
                                ShareLink(item: exportURL) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "square.and.arrow.up").font(.footnote.weight(.semibold))
                                        Text("Share \(exportURL.lastPathComponent)").font(.footnote.weight(.semibold)).lineLimit(1)
                                    }
                                    .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                                    .frame(maxWidth: .infinity).padding(.vertical, 10)
                                    .background(Capsule().fill(lanternAccent))
                                }
                                .buttonStyle(PressableButtonStyle())
                                .accessibilityIdentifier("export-share")
                            }
                            if !exportNote.isEmpty {
                                Text(exportNote).font(.caption).foregroundStyle(.white.opacity(0.7))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if !exportError.isEmpty {
                                Text(exportError).font(.caption).foregroundStyle(lanternRed)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Text("Exports are built on your PC (story, images and gallery) and saved with the share sheet.")
                                .font(.caption2).foregroundStyle(.white.opacity(0.45))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            player.setInputAssist(assist)
                            player.updateMeta(title: title, description: desc, features: ["dice": dice, "phone": phone, "status": status])
                            // Keep the sheet open when the title was rejected (e.g. empty) so edits aren't lost.
                            if player.error == nil { dismiss() }
                        } label: {
                            Text("Save changes").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 11)
                        }
                        .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.white)

                        if let err = player.error {
                            Text(err).font(.caption).foregroundStyle(lanternRed)
                        }
                    }
                    .padding(16)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Story settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                title = storyString(player.story["title"])
                desc = storyString(player.story["description"])
                let f = player.features
                dice = f["dice"] ?? true
                phone = f["phone"] ?? false
                status = f["status"] ?? false
                assist = player.inputAssist
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.05)))
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            content()
                .padding(9)
                .glassField(radius: 10)
                .foregroundStyle(.white)
        }
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(label).font(.footnote).foregroundStyle(.white.opacity(0.85))
        }
        .tint(lanternAccent)
    }

    private func exportButton(_ label: String, icon: String, fmt: String) -> some View {
        Button {
            exportStory(fmt)
        } label: {
            HStack(spacing: 6) {
                if exportBusy == fmt {
                    ProgressView().controlSize(.mini).tint(lanternAccent)
                } else {
                    Image(systemName: icon).font(.footnote)
                }
                Text(exportBusy == fmt ? "Preparing\u{2026}" : label).font(.footnote.weight(.semibold))
            }
            .foregroundStyle(lanternAccent)
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(Capsule().fill(lanternAccent.opacity(0.14)))
            .overlay(Capsule().strokeBorder(lanternAccent.opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(!exportBusy.isEmpty || player.busy)
        .opacity((!exportBusy.isEmpty || player.busy) ? 0.55 : 1)
        .accessibilityIdentifier("export-\(fmt)")
    }

    /// Download /api/story/export from the PC with the session cookie and offer it via ShareLink.
    private func exportStory(_ fmt: String) {
        guard exportBusy.isEmpty else { return }
        exportError = ""
        exportNote = ""
        guard ImageStore.shared.canPaint else {
            exportError = "Connect to your PC first (Sync from PC on the start screen) so Lantern can export."
            return
        }
        let sid = player.storyID
        guard !sid.isEmpty else { exportError = "Open a story first."; return }
        exportURL = nil
        exportBusy = fmt
        let enc = sid.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sid
        let path = "api/story/export?id=\(enc)&format=\(fmt)"
        Task {
            let url = await ImageStore.shared.pcDownload(path: path)
            exportBusy = ""
            if let url {
                exportURL = url
                exportNote = fmt == "html" ? "Reading copy ready \u{2014} tap Share to keep or send it." : "Story pack ready \u{2014} tap Share to keep or send it."
            } else {
                exportError = "The PC couldn't export this story. Phone-only stories need to sync to your PC first."
            }
        }
    }
}

// MARK: - Scene, style & character (PC #modal-scene)

struct SceneSettingsView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @State private var styleID = ""
    @State private var bgPrompt = ""
    @State private var busy = ""
    @State private var note = ""
    @State private var loaded = false

    private var styles: [[String: Any]] { library.artStyles }
    private var accent: Color {
        let s = storyString(player.story["accent"])
        return s.hasPrefix("#") ? Color(hex: s) : lanternAccent
    }
    private var styleLabel: String {
        if let hit = styles.first(where: { storyString($0["id"]) == styleID }), !storyString(hit["label"]).isEmpty {
            return storyString(hit["label"])
        }
        return styleID.isEmpty ? "Story's own art style" : styleID
    }
    private var currentOutfit: String {
        let live = player.currentOutfit.trimmingCharacters(in: .whitespacesAndNewlines)
        return live.isEmpty ? storyString(player.story["current_outfit"]).trimmingCharacters(in: .whitespacesAndNewlines) : live
    }
    private func outfitImages(_ outfit: String) -> [String: Any]? {
        let key = outfit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, let slots = player.story["character_outfits"] as? [String: Any] else { return nil }
        var slot = slots[key] as? [String: Any]
        if slot == nil, let hit = slots.keys.first(where: { $0.lowercased() == key.lowercased() }) {
            slot = slots[hit] as? [String: Any]
        }
        guard let imgs = slot?["images"] as? [String: Any], !imgs.isEmpty else { return nil }
        return imgs
    }
    /// Whether this mood already has a painted sprite (in the current outfit when it has a slot).
    private func moodPainted(_ mood: String) -> Bool {
        let imgs = outfitImages(currentOutfit) ?? ((player.story["character_images"] as? [String: Any]) ?? [:])
        return !storyString(imgs[mood]).isEmpty
    }
    /// Repaint one expression for the lead character (in the current outfit, when one is set).
    private func repaintMood(_ mood: String) {
        guard busy.isEmpty else { return }
        guard ImageStore.shared.canPaint else {
            note = "Connect to your PC first (Sync from PC on the start screen) so Lantern can paint."
            return
        }
        autoCharacters = true
        let outfit = currentOutfit
        busy = outfit.isEmpty ? "Painting the \(mood) expression\u{2026} (~60 s)" : "Painting the \(mood) expression in \u{201C}\(outfit)\u{201D}\u{2026} (~60 s)"
        note = ""
        let sid = player.storyID
        Task {
            // The PC paints onto its own copy of the story: flush the debounced push first.
            guard await library.pushStoryNow(player.story) else {
                if player.storyID == sid { note = "Sync with PC first, then try painting again." }
                busy = ""
                return
            }
            guard player.storyID == sid else { busy = ""; return }
            let res = await ImageStore.shared.paintCharacter(
                storyID: sid, mood: mood, guestID: nil, force: true,
                draftName: storyString(player.story["character_name"]), draftRole: storyString(player.story["character_role"]),
                draftLook: storyString(player.story["character_look"]), draftStyleID: storyString(player.story["art_style_id"]),
                allowDraft: outfit.isEmpty, outfit: outfit)
            guard player.storyID == sid else { busy = ""; return }
            if let res {
                if !outfit.isEmpty {
                    applyPaintedOutfit(player, url: res.url, mood: mood, outfit: outfit, serverStory: res.story)
                    note = "The \(mood) expression is ready in \u{201C}\(outfit)\u{201D}."
                } else if let serverStory = res.story {
                    player.applyCharacterImage(res.url, mood: mood, guestID: nil, serverStory: serverStory)
                    note = "The \(mood) expression is ready."
                } else {
                    player.replaceCharacterArt(res.url)
                    note = "Character updated."
                }
            } else {
                note = "The PC couldn't paint that expression \u{2014} check that ComfyUI is running."
            }
            busy = ""
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ART STYLE").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                            Menu {
                                Button("Story's own art style (Auto)") { styleID = "" }
                                ForEach(Array(styles.enumerated()), id: \.offset) { item in
                                    Button(storyString(item.element["label"])) { styleID = storyString(item.element["id"]) }
                                }
                            } label: {
                                HStack {
                                    Text(styleLabel).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.7))
                                }
                                .padding(.horizontal, 12).padding(.vertical, 11)
                                .glassField(radius: 12)
                            }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 4) {
                                Text("Background prompt").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                                Text("edit to guide the next repaint").font(.caption2).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
                            }
                            TextField("Describe the scene backdrop.", text: $bgPrompt, axis: .vertical)
                                .lineLimit(3...6)
                                .font(.footnote)
                                .padding(11)
                                .glassField(radius: 12)
                                .foregroundStyle(.white)
                                .textInputAutocapitalization(.sentences)
                        }
                        if !busy.isEmpty {
                            HStack(spacing: 8) {
                                ProgressView().tint(.white)
                                Text(busy).font(.caption).foregroundStyle(.white.opacity(0.8))
                            }
                        }
                        if !note.isEmpty {
                            Text(note).font(.caption).foregroundStyle(.white.opacity(0.65))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 8) {
                            actionBtn("\u{21BB} Redo background", primary: true, disabled: !busy.isEmpty) {
                                redoBg(tier: "auto", applyStyle: false, thenChar: false)
                            }
                            actionBtn("\u{2726} High-detail render", primary: false, disabled: !busy.isEmpty) {
                                redoBg(tier: "advanced", applyStyle: false, thenChar: false)
                            }
                        }
                        HStack(spacing: 8) {
                            actionBtn("\u{2728} Paint / redo character", primary: false, disabled: !busy.isEmpty) {
                                redoChar()
                            }
                            actionBtn(autoCharacters ? "Hide character" : "Show character", primary: false, disabled: false) {
                                autoCharacters.toggle()
                            }
                        }
                        // Zeta-style expressions + outfits: repaint any mood in the current outfit.
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 4) {
                                Text("EXPRESSIONS").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                                if !currentOutfit.isEmpty {
                                    Text("\u{00B7} outfit: \(currentOutfit)")
                                        .font(.caption2.weight(.semibold)).foregroundStyle(accent.opacity(0.9))
                                        .lineLimit(1)
                                        .accessibilityIdentifier("s-outfit-note")
                                }
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(StoryLogic.moodValues, id: \.self) { m in
                                        Button {
                                            repaintMood(m)
                                        } label: {
                                            Text(m)
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(moodPainted(m) ? accent : .white.opacity(0.82))
                                                .padding(.horizontal, 11).padding(.vertical, 7)
                                                .background(Capsule().fill(moodPainted(m) ? accent.opacity(0.2) : Color.white.opacity(0.07)))
                                                .overlay(Capsule().strokeBorder(moodPainted(m) ? accent.opacity(0.45) : Color.white.opacity(0.10), lineWidth: 1))
                                        }
                                        .buttonStyle(PressableButtonStyle())
                                        .disabled(!busy.isEmpty || !autoCharacters)
                                        .opacity(autoCharacters ? 1 : 0.45)
                                        .accessibilityIdentifier("mood-chip-\(m)")
                                        .accessibilityLabel(moodPainted(m) ? "Repaint the \(m) expression" : "Paint the \(m) expression")
                                    }
                                }
                            }
                            Text(currentOutfit.isEmpty ? "Tap an expression to paint it with your PC's ComfyUI." : "Tap an expression to repaint it in \u{201C}\(currentOutfit)\u{201D}.")
                                .font(.caption2).foregroundStyle(.white.opacity(0.45))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        actionBtn("Apply style & redo both", primary: false, disabled: !busy.isEmpty) {
                            redoBg(tier: "auto", applyStyle: true, thenChar: true)
                        }
                        Text("Manual renders run on your PC's ComfyUI over Wi-Fi. Redo background paints the current scene again; High-detail adds the 1.5\u{00D7} refine pass.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.45))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(16)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Scene, style & character")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.accessibilityIdentifier("sheet-done") }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                let sid = storyString(player.story["art_style_id"])
                styleID = styles.contains(where: { storyString($0["id"]) == sid }) ? sid : ""
                let b = player.beat ?? [:]
                bgPrompt = storyString(b["bg_prompt"]).isEmpty ? storyString(player.story["background_prompt"]) : storyString(b["bg_prompt"])
            }
        }
        .preferredColorScheme(.dark)
    }

    private func actionBtn(_ label: String, primary: Bool, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote.weight(.semibold))
                .foregroundStyle(primary ? Color(red: 0.09, green: 0.07, blue: 0.04) : .white.opacity(disabled ? 0.4 : 0.9))
                .frame(maxWidth: .infinity).padding(.vertical, 11)
                .background(Capsule().fill(primary ? accent : Color.white.opacity(0.075)))
                .overlay(Capsule().strokeBorder(primary ? Color.clear : Color.white.opacity(0.10), lineWidth: 1))
                .shadow(color: primary ? accent.opacity(0.28) : .clear, radius: 10, x: 0, y: 5)
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
    }

    private func redoBg(tier: String, applyStyle: Bool, thenChar: Bool) {
        guard busy.isEmpty else { return }
        guard ImageStore.shared.canPaint else {
            note = "Connect to your PC first (Sync from PC on the start screen) so Lantern can paint."
            return
        }
        guard let beat = player.beat else {
            note = "There's no scene yet \u{2014} write the opening beat first."
            return
        }
        let ts = StoryLogic.intVal(beat["ts"]) ?? 0
        let typed = bgPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = typed.isEmpty ? storyString(beat["bg_prompt"]) : typed
        guard !prompt.isEmpty else {
            note = "No background prompt yet \u{2014} write one above."
            return
        }
        busy = tier == "advanced" ? "Rendering high-detail background\u{2026} (~60\u{2013}100 s)" : "Redrawing the background\u{2026}"
        note = ""
        let sid = player.storyID
        // Keep the pre-change story so a failed repaint (or ComfyUI offline) can roll the style back.
        let beforeStyle = (applyStyle && !styleID.isEmpty) ? player.story : nil
        Task {
            if applyStyle, !styleID.isEmpty {
                var updated = player.story
                if let st = styles.first(where: { storyString($0["id"]) == styleID }) {
                    updated["art_style"] = storyString(st["prompt"])
                    updated["art_style_id"] = styleID
                    let acc = storyString(st["accent"])
                    if !acc.isEmpty { updated["accent"] = acc }
                    if let pal = st["palette"] as? [String], !pal.isEmpty { updated["palette"] = pal }
                }
                // Existing sprites are kept (never removed): the repaint replaces them with the
                // new-style art when it lands. Matches PC handle_style_change.
                StoryLogic.rebuildStoryPrompt(&updated)
                player.applyStoryEdit(updated)
                // Keep the PC copy in step when it has this story (phone-only stories just 404).
                if player.storyID == sid {
                    _ = try? await ImageStore.shared.pcPost("api/game/style",
                                                            ["story_id": sid, "art_style": styleID], timeout: 20)
                }
            }
            let override = applyStyle ? styleID : storyString(player.story["art_style_id"])
            if let res = await ImageStore.shared.repaintBackground(storyID: sid, turnTS: ts, bgPrompt: prompt,
                                                                   sceneTag: storyString(beat["scene_tag"]), tier: tier, styleID: override) {
                // The sheet may have been dismissed and another story opened while the paint ran:
                // never apply story A's result to story B.
                guard player.storyID == sid else { busy = ""; return }
                player.setBackgroundImage(res.url, turnTS: ts, renderTier: res.tier)
                player.setBackgroundPrompt(prompt, turnTS: ts)
                if tier == "advanced" && res.tier != "advanced" {
                    note = "High-detail pass failed \u{2014} painted the standard background instead."
                } else if tier == "advanced" {
                    note = "High-detail background ready."
                } else {
                    note = "Background updated."
                }
            } else {
                guard player.storyID == sid else { busy = ""; return }
                note = "The PC couldn't paint that \u{2014} check that ComfyUI is running."
                if let beforeStyle {
                    var restored = player.story
                    for k in ["art_style", "art_style_id", "accent", "palette", "system_prompt"] {
                        if let v = beforeStyle[k] { restored[k] = v } else { restored.removeValue(forKey: k) }
                    }
                    player.applyStoryEdit(restored)
                }
            }
            if thenChar {
                await paintCharacterNow(sid: sid)
            }
            busy = ""
        }
    }

    private func redoChar() {
        guard busy.isEmpty else { return }
        guard ImageStore.shared.canPaint else {
            note = "Connect to your PC first (Sync from PC on the start screen) so Lantern can paint."
            return
        }
        autoCharacters = true
        busy = "Painting the character\u{2026} (~60 s)"
        note = ""
        let sid = player.storyID
        Task {
            await paintCharacterNow(sid: sid)
            busy = ""
        }
    }

    private func paintCharacterNow(sid: String) async {
        guard player.storyID == sid else { return }
        let st = player.story
        let outfit = currentOutfit
        // PC storyBaseMood(): calm when painted, else the first painted mood.
        let imgs = (st["character_images"] as? [String: Any]) ?? [:]
        let baseMood: String
        if imgs["calm"] != nil { baseMood = "calm" }
        else { baseMood = imgs.keys.sorted().first ?? "calm" }
        // The PC paints onto its own copy of the story: flush the debounced push first.
        guard await library.pushStoryNow(player.story) else {
            if player.storyID == sid { note = "Sync with PC first, then try painting again." }
            return
        }
        guard player.storyID == sid else { return }
        let res = await ImageStore.shared.paintCharacter(
            storyID: sid, mood: baseMood, guestID: nil, force: true,
            draftName: storyString(st["character_name"]), draftRole: storyString(st["character_role"]),
            draftLook: storyString(st["character_look"]), draftStyleID: storyString(st["art_style_id"]),
            allowDraft: outfit.isEmpty, outfit: outfit)
        guard player.storyID == sid else { return }
        if let res {
            if !outfit.isEmpty {
                // The stage shows character_outfits over character_images when the lead wears an
                // outfit, so apply the repaint to that slot instead of the hidden base sprites.
                applyPaintedOutfit(player, url: res.url, mood: baseMood, outfit: outfit, serverStory: res.story)
            } else if let serverStory = res.story {
                player.applyCharacterImage(res.url, mood: baseMood, guestID: nil, serverStory: serverStory)
            } else {
                player.replaceCharacterArt(res.url)
            }
            note = "Character updated."
        } else {
            note = "The PC couldn't paint the character \u{2014} check that ComfyUI is running."
        }
    }
}

// MARK: - Composer text field (UIKit for caret / selection parity with the exe "*" button)

/// Holds the live UITextField so `toggleItalic()` can read and set the caret / selection offsets.
final class ComposerFieldHandle: ObservableObject {
    weak var field: UITextField?
}

/// The exe's `#free-italic` SVG icon: a 6-spoke asterisk (viewBox 24: vertical line 12,4-12,20 and
/// the two diagonals 5.07,8-18.93,16 / 18.93,8-5.07,16), stroked with round caps, centred.
struct AsteriskGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let ox = rect.midX - side / 2
        let oy = rect.midY - side / 2
        let k = side / 24.0
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: ox + x * k, y: oy + y * k) }
        var p = Path()
        p.move(to: pt(12, 4)); p.addLine(to: pt(12, 20))
        p.move(to: pt(5.07, 8)); p.addLine(to: pt(18.93, 16))
        p.move(to: pt(18.93, 8)); p.addLine(to: pt(5.07, 16))
        return p
    }
}

/// Single-line composer field backed by UITextField, replacing SwiftUI's TextField so the "*"
/// button can drop the caret between `**`, keep it on the same word after wrapping, and wrap /
/// unwrap a selected phrase — the same behaviour as `toggleFreeItalic` in the exe.
struct ComposerTextField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focused: Bool
    let handle: ComposerFieldHandle
    let onSubmit: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextField {
        let tf = UITextField()
        tf.delegate = context.coordinator
        tf.accessibilityIdentifier = "story-input"
        tf.attributedPlaceholder = NSAttributedString(
            string: "Say a dialog or action\u{2026}",
            attributes: [.foregroundColor: UIColor(white: 1.0, alpha: 0.42)])
        tf.textColor = .white
        tf.tintColor = .white
        tf.font = UIFont.preferredFont(forTextStyle: .subheadline)
        tf.returnKeyType = .send
        tf.autocapitalizationType = .sentences
        tf.autocorrectionType = .default
        tf.borderStyle = .none
        tf.backgroundColor = .clear
        tf.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tf.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tf.addTarget(context.coordinator, action: #selector(Coordinator.editingChanged(_:)), for: .editingChanged)
        handle.field = tf
        return tf
    }

    func updateUIView(_ tf: UITextField, context: Context) {
        context.coordinator.parent = self
        handle.field = tf
        if tf.text != text { tf.text = text }
        if focused {
            if !tf.isFirstResponder, tf.window != nil {
                DispatchQueue.main.async { [weak tf] in
                    guard let tf, tf.window != nil, !tf.isFirstResponder else { return }
                    tf.becomeFirstResponder()
                }
            }
        } else if tf.isFirstResponder {
            tf.resignFirstResponder()
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        let intrinsic = uiView.intrinsicContentSize
        let h = max(22, intrinsic.height)
        if let w = proposal.width, w.isFinite, w > 0 { return CGSize(width: w, height: h) }
        return CGSize(width: max(44, intrinsic.width), height: h)
    }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ComposerTextField
        init(_ parent: ComposerTextField) { self.parent = parent }

        @objc func editingChanged(_ tf: UITextField) {
            var v = tf.text ?? ""
            if v.contains("\n") {
                v = v.replacingOccurrences(of: "\n", with: " ")
                tf.text = v
            }
            if v.count > 300 {
                v = String(v.prefix(300))
                tf.text = v
            }
            if parent.text != v { parent.text = v }
        }

        func textFieldDidBeginEditing(_ textField: UITextField) {
            if !parent.focused { parent.focused = true }
        }

        func textFieldDidEndEditing(_ textField: UITextField) {
            if parent.focused { parent.focused = false }
        }

        func textFieldShouldReturn(_ textField: UITextField) -> Bool {
            parent.onSubmit()
            return false
        }
    }
}
