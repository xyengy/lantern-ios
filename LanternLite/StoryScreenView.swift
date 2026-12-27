import SwiftUI
import PhotosUI
import UIKit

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

    @AppStorage("lantern.theme") private var theme = "glass"
    @AppStorage("lantern.mood") private var backdropMood = "dusk"
    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.fontSize") private var fontSize = 16.0
    @AppStorage("lantern.boxOpacity") private var boxOpacity = 0.78
    @AppStorage("lantern.bgMotion") private var bgMotion = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("lantern.fontDesign") private var fontDesign = "bold"
    @AppStorage("lantern.textSpeed") private var textSpeed = "normal"
    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.showChoices") private var showChoices = false
    @AppStorage("lantern.storyColors") private var storyColors = true

    private var accent: Color {
        // "Stories recolour the interface": each story's accent wins while that option is on.
        if storyColors {
            let s = storyString(player.story["accent"])
            if s.hasPrefix("#"), s.count >= 7 { return Color(hex: s) }
        }
        return accentHex.isEmpty ? lanternAccent : Color(hex: accentHex)
    }
    private var busyNow: Bool { player.busy || runner.generating || runner.loading }
    private var hasPending: Bool { player.pendingCheck != nil }
    /// Beat on screen: the live beat, or the earlier turn picked with the ‹ › history arrows.
    private var viewedBeat: [String: Any]? {
        var b: [String: Any]?
        if let i = histIndex, i >= 0, i < player.turns.count { b = player.turns[i] }
        else { b = player.beat }
        guard var beat = b else { return nil }
        // Quoted speech inside narration is moved to dialogue (duplicates of dialogue dropped), so
        // even older saved turns show one seamless Zeta-style paragraph without narrator quotes.
        let rawNarr = storyString(beat["narration"])
        let rawDlg = storyString(beat["dialogue"])
        let pulled = StoryLogic.pullNarrationQuotes(rawNarr, rawDlg)
        if pulled.0 != rawNarr || pulled.1 != rawDlg {
            beat["narration"] = pulled.0
            beat["dialogue"] = pulled.1
            if storyString(beat["speaker"]).isEmpty && !pulled.1.isEmpty {
                beat["speaker"] = storyString(player.story["character_name"])
            }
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
    private var bodyPoint: CGFloat { CGFloat(fontSize) }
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

    private var bgRef: String {
        let b = player.beat
        let ref = storyString(b?["bg_image"])
        return ref.isEmpty ? storyString(player.story["background_image"]) : ref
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
    private var stageArt: StageArt {
        guard autoCharacters, let beat = player.beat else { return StageArt() }
        _ = images.version
        let mood = storyString(beat["mood"]).isEmpty ? "calm" : storyString(beat["mood"])
        let leadImgs = (player.story["character_images"] as? [String: Any]) ?? [:]
        let leadRef = stageRef(leadImgs, base: storyString(player.story["character_image"]), mood: mood)
        let lead = ImageStore.uiImage(ref: leadRef, maxPixel: 900)
        // PC `syncGuestStage`: the guest speaking, or whoever just walked in on this beat.
        let speaker = storyString(beat["speaker"]).lowercased()
        let leadName = storyString(player.story["character_name"]).lowercased()
        var guest: [String: Any]?
        if !speaker.isEmpty && speaker != leadName {
            guest = player.guests.first(where: { storyString($0["name"]).lowercased() == speaker })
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
        return "\(StoryLogic.intVal(b?["ts"]) ?? 0)|\(images.version)|\(StoryLogic.str(b?["speaker"]))|\(StoryLogic.str(b?["mood"]))|\(autoBackgrounds)|\(autoCharacters)"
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
        withoutAnimation { sceneCardVisible = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            if sceneCardSeq == seq { withoutAnimation { sceneCardVisible = false } }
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
        if onPC { return "Writing on your PC over Wi-Fi \u{00B7} usually 8\u{2013}25 s" }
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
    private var sceneName: String { sceneLabel(for: player.beat) }
    private var avatarText: String {
        let a = UserDefaults.standard.string(forKey: "lantern.avatar") ?? ""
        if a.isEmpty { return "\u{1F98A}" }
        if a == "photo" {
            // Same as the start screen: a photo avatar shows the player's initial in pills.
            let n = (UserDefaults.standard.string(forKey: "lantern.playerName") ?? "D").trimmingCharacters(in: .whitespaces)
            return n.isEmpty ? "D" : String(n.prefix(1)).uppercased()
        }
        return a
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                backdrop(geo)
                characterStage
                VStack(alignment: .leading, spacing: 0) {
                    topBar
                    // Windows keeps the calendar/status HUD visible while the player types.
                    calendarAndStatus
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
            }
            .dismissKeyboardOnTap()
        }
        .task(id: refreshKey) {
            director.refresh(player: player, beat: player.beat,
                             allowBackground: autoBackgrounds, allowCharacter: autoCharacters)
        }
        .onAppear {
            playStageIn()
            loadPhoneSeen()
            announceScene(beatStamp)
        }
        .onChange(of: refreshKey) { _, _ in playStageIn() }
        .onChange(of: beatStamp) { _, stamp in
            announceScene(stamp)
            // A new/undone live beat always returns the reader to "Latest" in normal mode.
            if histIndex != nil { histIndex = nil }
            bubblePage = 0
        }
        .onChange(of: showPhone) { _, open in
            if open { markPhoneSeen() }
        }
        .sheet(isPresented: $showBacklog) { BacklogView(player: player).noImplicitAnimations().glassSheet() }
        .sheet(isPresented: $showPhone) { PhoneView(player: player, runner: runner).noImplicitAnimations().glassSheet() }
        .sheet(isPresented: $showSaves) { SavesView(player: player).noImplicitAnimations().glassSheet() }
        .sheet(isPresented: $showSettings) { StorySettingsView(player: player, runner: runner, inStory: $inStory).noImplicitAnimations().glassSheet() }
        .sheet(isPresented: $showScene) { SceneSettingsView(player: player, library: library).noImplicitAnimations().glassSheet() }
        .sheet(isPresented: $showMenu) { gameMenu.noImplicitAnimations().glassSheet() }
    }

    // MARK: Backdrop

    private func backdrop(_ geo: GeometryProxy) -> some View {
        ZStack {
            LanternBackdrop(mood: theme == "gray" ? "gray" : (theme == "black" ? "black" : backdropMood),
                            palette: storyColors ? ((player.story["palette"] as? [String]) ?? []) : [])
            if let ui = bgImage {
                GeometryReader { g in
                    DriftingImage(image: ui, width: g.size.width, height: g.size.height,
                                  enabled: bgMotion && !reduceMotion)
                }
                .ignoresSafeArea()
                LinearGradient(colors: [Color.black.opacity(0.42), Color.black.opacity(0.05), Color.black.opacity(0.12), Color.black.opacity(0.62)],
                               startPoint: .top, endPoint: .bottom)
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
            HStack(spacing: 4) {
                Text(avatarText).font(.caption2)
                Text("Profile").font(.caption2.weight(.semibold)).foregroundStyle(.white)
            }
            .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 6)
            .glassCapsule(tintOpacity: 0.44, border: Color.white.opacity(0.10), shadowOpacity: 0.2, shadowRadius: 10, shadowY: 4)
            .onTapGesture { onOpenProfile() }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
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
        let cal = player.calendar
        let chipDate = calendarCard(cal)
        let st = player.status
        let chips = player.features["status"] == true ? StoryLogic.statusKeys.compactMap { k -> (String, String)? in
            let v = st[k] ?? ""
            return v.isEmpty ? nil : (k, v)
        } : []
        return Group {
            if chipDate || !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if chipDate { calendarCardView(cal) }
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
        let phase = StoryLogic.partOfDay(h24).replacingOccurrences(of: "early ", with: "").uppercased()
        return ("\(mo) \(c.day ?? 1)", time, phase)
    }

    private func iconFor(_ key: String) -> String {
        switch key {
        case "location": return "mappin.and.ellipse"
        case "weather": return "cloud.sun"
        case "money": return "banknote"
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
                choicesView(choices)
            }
            boxView(beat, instant: !live)
            if live && hasPending && !player.busy {
                dicePanel
                .padding(.top, 2)
            }
        } else {
            openingButton
        }
    }

    // MARK: History paging (the bubble arrows handle both bubble pages and earlier beats)

    private func stepHistory(_ delta: Int, landingLastPage: Bool = false) {
        let n = player.turns.count
        guard n > 1 else { return }
        let liveIdx = n - 1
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

    private func boxView(_ beat: [String: Any], instant: Bool = false) -> some View {
        let speed = instant ? "instant" : textSpeed
        let sayChunks = chunkText(beat["player_say"] as? String, lines: 2, charsPerLine: 32)
        let narrChunks = chunkText(beat["narration"] as? String, lines: 3, charsPerLine: 42)
        let dialogChunks = chunkText(beat["dialogue"] as? String, lines: 3, charsPerLine: 36)
        let narrExtra = max(0, narrChunks.count - 1)
        let dialogExtra = max(0, dialogChunks.count - 1)
        let sayExtra = max(0, sayChunks.count - 1)
        let pageCount = 1 + narrExtra + dialogExtra + sayExtra
        let page = min(max(0, bubblePage), pageCount - 1)
        let liveIdx = max(0, player.turns.count - 1)
        let curBeat = min(liveIdx, max(0, histIndex ?? liveIdx))
        let canPrev = page > 0 || curBeat > 0
        let canNext = page < pageCount - 1 || curBeat < liveIdx
        return VStack(alignment: .leading, spacing: 0) {
            // One clamped bubble at a time. Tapping the bubble moves forward only; the small
            // arrows in its bottom-right corner go back / forward through the rest of the text.
            bubblePageView(page, beat: beat, speed: speed, sayChunks: sayChunks,
                           narrChunks: narrChunks, dialogChunks: dialogChunks)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .highPriorityGesture(TapGesture().onEnded {
                    // Tap = forward only (never backwards); the bubble arrows handle both ways.
                    if page < pageCount - 1 { withoutAnimation { bubblePage = page + 1 } }
                    else if viewingHistory { stepHistory(1) }
                })
            if pageCount > 1 || player.turns.count > 1 {
                // Compact 38x32 capsule arrows with a visible pill fill: bigger/easier to hit than
                // the old bare 28x26 caption2 chevrons, but not the oversized 48x42 pills. Pressing
                // only brightens the button instantly (no scale/fade animation) and the page swap
                // itself runs withoutAnimation so nothing glides between positions.
                HStack(spacing: 0) {
                    Button {
                        if page > 0 { withoutAnimation { bubblePage = page - 1 } }
                        else { stepHistory(-1, landingLastPage: true) }
                    } label: {
                        Image(systemName: "chevron.left").font(.footnote.weight(.bold))
                            .foregroundStyle(.white.opacity(canPrev ? 0.95 : 0.28))
                            .frame(width: 38, height: 32)
                            .background(Capsule().fill(Color.white.opacity(canPrev ? 0.11 : 0.035)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(canPrev ? 0.14 : 0.05), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(BrightPressButtonStyle())
                    .disabled(!canPrev)
                    .accessibilityLabel(page > 0 ? "Previous bubble" : "Previous beat")
                    .accessibilityIdentifier("bubble-prev")
                    Spacer(minLength: 0)
                    Button {
                        if page < pageCount - 1 { withoutAnimation { bubblePage = page + 1 } }
                        else { stepHistory(1) }
                    } label: {
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold))
                            .foregroundStyle(.white.opacity(canNext ? 0.95 : 0.28))
                            .frame(width: 38, height: 32)
                            .background(Capsule().fill(Color.white.opacity(canNext ? 0.11 : 0.035)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(canNext ? 0.14 : 0.05), lineWidth: 1))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(BrightPressButtonStyle())
                    .disabled(!canNext)
                    .accessibilityLabel("Next bubble")
                    .accessibilityIdentifier("bubble-next")
                }
                .padding(.top, 6)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(maxHeight: bubbleMaxHeight, alignment: .bottom)
        .clipped()
        .background(DialogueGlassBackground(boxOpacity: boxOpacity))
    }

    @ViewBuilder
    private func bubblePageView(_ page: Int, beat: [String: Any], speed: String,
                                sayChunks: [String], narrChunks: [String], dialogChunks: [String]) -> some View {
        if page <= 0 {
            mainBoxContent(beat: beat, speed: speed, say: Array(sayChunks.prefix(1)),
                           narration: narrChunks.first, dialogue: dialogChunks.first)
        } else {
            let narrExtra = max(0, narrChunks.count - 1)
            let dialogExtra = max(0, dialogChunks.count - 1)
            let i = page - 1
            if i < narrExtra {
                let sp = beat["speaker"] as? String ?? ""
                narrationPage(narrChunks[i + 1], speaker: sp, beat: beat, speed: speed)
            } else if i < narrExtra + dialogExtra {
                let sp = beat["speaker"] as? String ?? ""
                dialogueContent(dialogChunks[i - narrExtra + 1], speaker: sp, beat: beat, speed: speed)
            } else {
                let si = i - narrExtra - dialogExtra + 1
                if si < sayChunks.count {
                    playerSayBubble(sayChunks[si], speed: speed)
                }
            }
        }
    }

    private func mainBoxContent(beat: [String: Any], speed: String, say: [String],
                                narration: String?, dialogue: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let arr = beat["arrive"] as? [String: Any], !storyString(arr["name"]).isEmpty {
                let extra = storyString(arr["role"]).isEmpty ? "" : " \u{2014} \(storyString(arr["role"]))"
                Text("\(storyString(arr["name"])) enters the scene\(extra)")
                    .font(.caption).foregroundStyle(accent.opacity(0.95))
            }
            ForEach(say.indices, id: \.self) { i in
                playerSayBubble(say[i], speed: speed)
            }
            let sp = beat["speaker"] as? String ?? ""
            let hasNarration = !(narration ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            let hasDialogue = !(dialogue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            // Zeta-style bubble: speaker tag on top, then ONE flowing text block where the dim italic
            // action/narration and the bold white spoken dialogue live together.
            if !sp.isEmpty, hasNarration || hasDialogue {
                speakerHeader(sp, beat: beat)
            }
            if hasNarration || hasDialogue {
                RevealAttributedText(text: beatSpeechAttributed(narration: narration, dialogue: dialogue), speed: speed)
                    .font(dialogueFont)
                    .lineSpacing(4)
                    .lineLimit(6)
                    .truncationMode(.tail)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("story-dialogue")
            }
            if let res = StoryLogic.resolvedCheck(beat) {
                HStack(spacing: 6) {
                    Text("DICE \(res["roll"] ?? 0)").font(.caption2.weight(.bold)).monospacedDigit()
                    Text("\u{00B7} \(storyString(res["trait"])) \(res["target"] ?? 0)+ \u{00B7} \(storyString(res["verdict"]))").font(.caption)
                }
                .foregroundStyle(accent)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .glassCapsule(tint: accent, tintOpacity: 0.12, border: accent.opacity(0.35),
                              shadowOpacity: 0.0, shadowRadius: 0, shadowY: 0)
            }
            if let texts = beat["texts"] as? [String], !texts.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "message.fill").font(.caption2)
                    Text(texts.count == 1 ? "New text message" : "\(texts.count) new text messages").font(.caption)
                }
                .foregroundStyle(accent)
            }
        }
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

    /// A narration-only continuation page keeps the speaker tag at the top of the bubble and uses
    /// the same dim italic text style as the narration that shares a bubble with dialogue.
    private func narrationPage(_ text: String, speaker sp: String, beat: [String: Any], speed: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !sp.isEmpty { speakerHeader(sp, beat: beat) }
            RevealAttributedText(text: narrationAttributed(text), speed: speed)
                .font(dialogueFont)
                .lineSpacing(4)
                .lineLimit(3)
                .truncationMode(.tail)
                .textSelection(.enabled)
                .accessibilityIdentifier("story-dialogue")
        }
    }

    /// Spoken/action dialogue with speaker chip (6-line clamp).
    private func dialogueContent(_ text: String, speaker sp: String, beat: [String: Any], speed: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !sp.isEmpty { speakerHeader(sp, beat: beat) }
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

    /// Hard ceiling for the whole text bubble (including its arrows): scales with the reader font
    /// so the bubble can never climb higher than about this many points on screen.
    private var bubbleMaxHeight: CGFloat { 150 + bodyPoint * 6.5 }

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

    /// Player's own line: right-aligned accent glass bubble with the avatar + "YOU" chip (PC `player_say`).
    private func playerSayBubble(_ say: String, speed: String) -> some View {
        VStack(alignment: .trailing, spacing: 5) {
            HStack(spacing: 4) {
                Text(avatarText).font(.caption2)
                Text("YOU").font(.caption2.weight(.bold)).tracking(0.6)
            }
            .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .background(Capsule().fill(LinearGradient(colors: [accent, accent.opacity(0.8)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing)))
            .shadow(color: .black.opacity(0.25), radius: 6, x: 0, y: 3)
            .accessibilityIdentifier("player-chip")
            RevealText(text: say, speed: speed, markdown: true)
                .font(readerFont)
                .foregroundStyle(.white.opacity(0.95))
                .lineSpacing(4)
                .lineLimit(4)
                .truncationMode(.tail)
                .padding(11)
                .glassSurface(radius: 12, tint: accent, tintOpacity: 0.22,
                              border: accent.opacity(0.32), shadowOpacity: 0.14,
                              shadowRadius: 8, shadowY: 4)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 36)
    }

    /// Speaker name chip with the character's (or guest's) face avatar when art exists.
    @ViewBuilder
    private func speakerHeader(_ sp: String, beat: [String: Any]) -> some View {
        HStack(spacing: 8) {
            if let face = speakerFace(sp, beat: beat) {
                Image(uiImage: face)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 30, height: 30)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(accent, lineWidth: 1.5))
                    .shadow(color: .black.opacity(0.3), radius: 4, x: 0, y: 2)
                    .accessibilityIdentifier("speaker-face")
            }
            Text(sp.uppercased()).font(.caption.weight(.bold)).tracking(0.5)
                .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(
                    LinearGradient(colors: [accent, accent.opacity(0.8)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 4)
        }
    }

    /// Round face for the speaking character: lead sprite when the speaker is the lead, guest sprite
    /// for a guest speaker; nil when no art is painted yet (chip shows text only).
    private func speakerFace(_ speaker: String, beat: [String: Any]) -> UIImage? {
        let sp = speaker.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !sp.isEmpty else { return nil }
        _ = images.version
        let mood = storyString(beat["mood"]).isEmpty ? "calm" : storyString(beat["mood"])
        let leadName = storyString(player.story["character_name"]).lowercased()
        if sp == leadName {
            let imgs = (player.story["character_images"] as? [String: Any]) ?? [:]
            let ref = stageRef(imgs, base: storyString(player.story["character_image"]), mood: mood)
            return ImageStore.uiImage(ref: ref, maxPixel: 140)
        }
        if let g = player.guests.first(where: { storyString($0["name"]).lowercased() == sp }) {
            let imgs = (g["images"] as? [String: Any]) ?? [:]
            let ref = stageRef(imgs, base: storyString(g["image"]), mood: mood)
            return ImageStore.uiImage(ref: ref, maxPixel: 140)
        }
        return nil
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
        let say = chunkText(beat["player_say"] as? String, lines: 2, charsPerLine: 32).count
        let narr = chunkText(beat["narration"] as? String, lines: 3, charsPerLine: 42).count
        let dlg = chunkText(beat["dialogue"] as? String, lines: 3, charsPerLine: 36).count
        return max(1, 1 + max(0, say - 1) + max(0, narr - 1) + max(0, dlg - 1))
    }

    private var bottomBar: some View {
        let choices = (player.beat?["choices"] as? [String]) ?? []
        let liveBeat = player.beat ?? [:]
        let atLatestPage = histIndex == nil && bubblePage >= bubblePageCount(for: liveBeat) - 1
        let barHidden = viewingHistory || !atLatestPage
        return VStack(spacing: 8) {
            if barHidden {
                // While reading earlier beats or earlier bubble pages of the latest beat the text
                // bar is gone, but its layout space is kept so the chat bubble and text area stay
                // exactly where they are. It reappears on the final bubble page of the latest beat.
                if showChoices, !hasPending, !busyNow, !choices.isEmpty, player.beat?["choices"] is [String] {
                    ideasRow(choices).hidden().accessibilityHidden(true).allowsHitTesting(false)
                }
                Color.clear
                    .frame(height: 52)
                    .padding(.horizontal, 10)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            } else {
                if showChoices, !hasPending, !busyNow, !choices.isEmpty, let beat = player.beat,
                   beat["choices"] is [String] {
                    ideasRow(choices)
                }
                composerRow
            }
        }
        .padding(.bottom, 4)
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
                if trimmedInput.isEmpty {
                    Button {
                        inputFocused = false
                        player.sendAction("", using: runner, isContinue: true)
                    } label: {
                        Text("Continue").font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                            .padding(.horizontal, 16).padding(.vertical, 9)
                            .background(Capsule().fill(accent))
                            .shadow(color: accent.opacity(0.3), radius: 10, x: 0, y: 5)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(busyNow || player.beat == nil || hasPending)
                    .opacity((busyNow || player.beat == nil || hasPending) ? 0.45 : 1)
                    .accessibilityIdentifier("story-continue")
                } else {
                    Button {
                        sendTyped()
                    } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.title2).foregroundStyle(accent)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(busyNow || hasPending)
                    .opacity((busyNow || hasPending) ? 0.4 : 1)
                    .accessibilityIdentifier("story-send")
                }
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
        actionText = ""
        inputFocused = false
        player.sendAction(a, using: runner)
    }

    /// PC "ideas": tappable suggestions from the beat's choices that fill the input for editing.
    private func ideasRow(_ choices: [String]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Image(systemName: "lightbulb").font(.caption2).foregroundStyle(accent.opacity(0.9))
                ForEach(Array(choices.prefix(4).enumerated()), id: \.offset) { item in
                    Button {
                        actionText = String(item.element.prefix(300))
                        inputFocused = true
                    } label: {
                        Text(item.element).font(.caption.weight(.medium))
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
            if let err = player.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
                    .padding(.horizontal, 4)
            }
        }
    }

    // MARK: Game menu (hamburger)

    private var gameMenu: some View {
        ZStack {
            GlassSheetBackdrop()
            // Scrollable: with 10 rows the old plain VStack was taller than the medium detent and
            // SwiftUI centred it, so the title/header and the first row were clipped off the top.
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        // Story title stays out of the in-story menu too.
                        Spacer()
                        Button { showMenu = false } label: {
                            Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                                .glassCircle(size: 32, tintOpacity: 0.36)
                        }
                        .buttonStyle(PressableButtonStyle())
                    }
                    .padding(.bottom, 2)
                menuRow("play.fill", "Resume", "Back to the story", id: "menu-resume") { showMenu = false }
                menuRow("chevron.left", "Library", "Back to your stories", id: "menu-library") {
                    showMenu = false; closeStory()
                }
                menuRow("text.alignleft", "Story log", "Everything that happened so far", id: "menu-log") { showMenu = false; showBacklog = true }
                if player.features["phone"] == true {
                    menuRow("message.fill", "Phone", "Texts with \(storyString(player.story["character_name"]))", id: "menu-phone") { showMenu = false; showPhone = true }
                }
                menuRow("arrow.uturn.backward", "Undo last beat", "Remove the newest beat", id: "menu-undo") {
                    guard !busyNow, player.turns.count > 1 else { return }
                    showMenu = false; player.undo()
                }
                menuRow("arrow.clockwise", "Regenerate", "Rewrite the last beat", id: "menu-regen") {
                    guard !busyNow, player.turns.count >= 2 else { return }
                    showMenu = false; player.regenerate(using: runner)
                }
                menuRow("bookmark.fill", "Save points", "\(player.saves.count) of \(StoryLogic.saveLimit) used", id: "menu-saves") { showMenu = false; showSaves = true }
                menuRow("slider.horizontal.3", "Story settings", "Title, features, input assist, start over", id: "menu-settings") { showMenu = false; showSettings = true }
                menuRow("photo.on.rectangle.angled", "Scene, style & character", "Redo background, high-detail, repaint character", id: "menu-scene") { showMenu = false; showScene = true }
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 28)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }

    private func menuRow(_ icon: String, _ title: String, _ sub: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.footnote).foregroundStyle(accent).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text(sub).font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.white.opacity(0.4))
            }
            .padding(12)
            .innerCard(radius: 14)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier(id)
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

/// Typewriter text that honours the "Text speed" setting (slow / normal / fast / instant).
/// `instant` renders the full text right away; the others reveal characters over time.
struct RevealText: View {
    let text: String
    let speed: String
    var markdown: Bool = false
    var italic: Bool = false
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
        case "slow": return 26
        case "normal": return 55
        case "fast": return 120
        default: return 0
        }
    }
    private func visible(_ a: AttributedString, _ count: Int) -> AttributedString {
        if speed == "instant" || count >= a.characters.count { return a }
        let n = max(0, min(count, a.characters.count))
        let end = a.characters.index(a.startIndex, offsetBy: n)
        return AttributedString(a[..<end])
    }
    var body: some View {
        let f = full
        let instant = speed == "instant"
        // The invisible full text reserves the final layout so the bubble never grows / jumps while typing.
        ZStack(alignment: .topLeading) {
            Text(f).opacity(0).accessibilityHidden(true)
            Text(visible(f, instant ? Int.max : shown))
        }
        .task(id: text + "\u{1F}" + speed) {
            if instant {
                shown = Int.max
                return
            }
            shown = 0
            let total = f.characters.count
            let step = max(1, Int((charsPerSecond / 20.0).rounded()))
            while shown < total {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if Task.isCancelled { break }
                shown = min(total, shown + step)
            }
        }
    }
}

/// Split a `dialogue` string into spoken (inside quotes) and action/narration (outside) pieces,
/// mirroring the PC `speechSegments`: straight `"..."` and curly quotes are recognised; the quote
/// marks themselves are dropped. Whitespace-only pieces are skipped.
func speechSegments(_ raw: String) -> [(spoken: Bool, text: String)] {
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
    let sayColor = Color.white
    let actColor = Color(red: 0.92, green: 0.92, blue: 0.95).opacity(0.62)
    let segs = speechSegments(raw)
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
    let segs = speechSegments(raw)
    // No quotes at all: treat the whole line as spoken (white bold), like the default dialogue look.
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
    @State private var shown = 0

    private var charsPerSecond: Double {
        switch speed {
        case "slow": return 26
        case "normal": return 55
        case "fast": return 120
        default: return 0
        }
    }
    private func visible(_ a: AttributedString, _ count: Int) -> AttributedString {
        if speed == "instant" || count >= a.characters.count { return a }
        let n = max(0, min(count, a.characters.count))
        let end = a.characters.index(a.startIndex, offsetBy: n)
        return AttributedString(a[..<end])
    }
    var body: some View {
        let f = text
        let instant = speed == "instant"
        ZStack(alignment: .topLeading) {
            Text(f).opacity(0).accessibilityHidden(true)
            Text(visible(f, instant ? Int.max : shown))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: f) {
            if instant {
                shown = Int.max
                return
            }
            shown = 0
            let total = f.characters.count
            let step = max(1, Int((charsPerSecond / 20.0).rounded()))
            while shown < total {
                try? await Task.sleep(nanoseconds: 50_000_000)
                if Task.isCancelled { break }
                shown = min(total, shown + step)
            }
        }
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
                .background(RoundedRectangle(cornerRadius: 14).fill(mine ? lanternAccent.opacity(0.22) : Color.white.opacity(0.08)))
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
                        .frame(width: 64, height: 40).clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.12), lineWidth: 1))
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
                .buttonStyle(.plain)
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
                        section("INPUT") {
                            toggleRow("AI input assist (model rephrases your typed line)", isOn: $assist)
                                .onChange(of: assist) { _, v in player.setInputAssist(v) }
                        }
                        Button {
                            player.updateMeta(title: title, description: desc, features: ["dice": dice, "phone": phone, "status": status])
                            dismiss()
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
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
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
                _ = try? await ImageStore.shared.pcPost("api/game/style",
                                                        ["story_id": player.storyID, "art_style": styleID], timeout: 20)
            }
            let override = applyStyle ? styleID : storyString(player.story["art_style_id"])
            if let res = await ImageStore.shared.repaintBackground(storyID: player.storyID, turnTS: ts, bgPrompt: prompt,
                                                                   sceneTag: storyString(beat["scene_tag"]), tier: tier, styleID: override) {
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
                await paintCharacterNow()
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
        Task {
            await paintCharacterNow()
            busy = ""
        }
    }

    private func paintCharacterNow() async {
        let st = player.story
        // PC storyBaseMood(): calm when painted, else the first painted mood.
        let imgs = (st["character_images"] as? [String: Any]) ?? [:]
        let baseMood: String
        if imgs["calm"] != nil { baseMood = "calm" }
        else { baseMood = imgs.keys.sorted().first ?? "calm" }
        let res = await ImageStore.shared.paintCharacter(
            storyID: player.storyID, mood: baseMood, guestID: nil, force: true,
            draftName: storyString(st["character_name"]), draftRole: storyString(st["character_role"]),
            draftLook: storyString(st["character_look"]), draftStyleID: storyString(st["art_style_id"]),
            allowDraft: true)
        if let res {
            if let serverStory = res.story {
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
