import SwiftUI
import UIKit

extension Color {
    init(hex: String, fallback: Color = Color(red: 0.50, green: 0.36, blue: 0.95)) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else {
            self = fallback
            return
        }
        self = Color(red: Double((v >> 16) & 0xFF) / 255.0, green: Double((v >> 8) & 0xFF) / 255.0, blue: Double(v & 0xFF) / 255.0)
    }
}

/// Simulator screenshot loop (`-lantern.uitest 1`): XCUITest waits for the app to idle before every
/// event, and forever-running ambient animations (TimelineView blobs/drift) or UIKit animations
/// would make every tap/swipe time out. Gate them off only for that launch argument.
let lanternUITestMode = ProcessInfo.processInfo.arguments.contains("-lantern.uitest")

/// Launch-argument driven scroll/section hooks for the screenshot loop (empty outside `-lantern.uitest`).
func uitestArg(_ key: String) -> String {
    guard lanternUITestMode else { return "" }
    return UserDefaults.standard.string(forKey: key) ?? ""
}

let lanternBg = Color(red: 0.06, green: 0.05, blue: 0.13)
let lanternAccent = Color(red: 0.50, green: 0.36, blue: 0.95)
let lanternRed = Color(red: 0.95, green: 0.5, blue: 0.5)

/// Run a state change with every implicit animation switched off.
/// iOS wraps button-triggered layout changes in an animation transaction even without
/// `withAnimation`, which made tiles cross-fade / glide and panels drift when switching.
@inline(__always) func withoutAnimation(_ body: () -> Void) {
    var t = Transaction()
    t.disablesAnimations = true
    withTransaction(t) {
        body()
    }
}

/// View-tree safety net: no implicit animations anywhere below this modifier.
extension View {
    func noImplicitAnimations() -> some View {
        transaction { t in
            t.animation = nil
            t.disablesAnimations = true
        }
    }

    /// Tap anywhere that isn't a control (buttons, fields, sliders still win) to put the keyboard away.
    func dismissKeyboardOnTap() -> some View {
        contentShape(Rectangle())
            .onTapGesture { dismissKeyboard() }
    }
}

/// Close the software keyboard (resign the current first responder).
func dismissKeyboard() {
    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
}

func storyString(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let v, !(v is NSNull) { return "\(v)" }
    return ""
}

/// Dusk backdrop like the site: deep navy with purple + warm coral glows.
/// `mood` matches the PC backdrop chips: dusk / ember / forest / ocean / ink / gray / black.
struct LanternBackdrop: View {
    var mood: String = "dusk"
    /// Story palette ([base, glow] hex) — used when "Stories recolour the interface" is on.
    var palette: [String] = []
    /// PC `.bg-blobs`: floating blurred glows on the start screen (hidden in-game).
    var blobs: Bool = false
    var blobAccent: Color? = nil
    /// Pause ambient blob motion while a sheet/modal is over the start page so blur + scrolling stay smooth.
    var motion: Bool = true
    @AppStorage("lantern.bgMotion") private var bgMotion = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var colors: (base: Color, a: Color, b: Color, c: Color) {
        switch mood {
        case "ember":
            return (Color(red: 0.11, green: 0.05, blue: 0.05),
                    Color(red: 0.75, green: 0.30, blue: 0.15).opacity(0.42),
                    Color(red: 0.55, green: 0.12, blue: 0.12).opacity(0.35),
                    Color(red: 0.90, green: 0.55, blue: 0.20).opacity(0.16))
        case "forest":
            return (Color(red: 0.04, green: 0.09, blue: 0.07),
                    Color(red: 0.16, green: 0.50, blue: 0.30).opacity(0.40),
                    Color(red: 0.30, green: 0.55, blue: 0.20).opacity(0.20),
                    Color(red: 0.12, green: 0.40, blue: 0.38).opacity(0.30))
        case "ocean":
            return (Color(red: 0.03, green: 0.07, blue: 0.13),
                    Color(red: 0.14, green: 0.42, blue: 0.75).opacity(0.45),
                    Color(red: 0.20, green: 0.65, blue: 0.72).opacity(0.18),
                    Color(red: 0.20, green: 0.25, blue: 0.65).opacity(0.32))
        case "ink":
            return (Color(red: 0.03, green: 0.04, blue: 0.09),
                    Color(red: 0.15, green: 0.20, blue: 0.50).opacity(0.45),
                    Color(red: 0.30, green: 0.25, blue: 0.55).opacity(0.20),
                    Color(red: 0.12, green: 0.20, blue: 0.45).opacity(0.30))
        case "gray":
            return (Color(white: 0.12),
                    Color(white: 0.32).opacity(0.35),
                    Color(white: 0.22).opacity(0.28),
                    Color(white: 0.28).opacity(0.22))
        case "black":
            return (Color.black,
                    Color(white: 0.10).opacity(0.35),
                    Color.clear,
                    Color(white: 0.08).opacity(0.25))
        default: // dusk
            return (Color(red: 0.06, green: 0.05, blue: 0.13),
                    Color(red: 0.32, green: 0.20, blue: 0.64).opacity(0.55),
                    Color(red: 0.82, green: 0.36, blue: 0.28).opacity(0.30),
                    Color(red: 0.34, green: 0.20, blue: 0.68).opacity(0.32))
        }
    }

    var body: some View {
        let p = colors
        let storyPal: (Color, Color)? = (mood != "gray" && mood != "black" && palette.count >= 2
                                          && palette[0].hasPrefix("#") && palette[1].hasPrefix("#"))
            ? (Color(hex: palette[0]), Color(hex: palette[1])) : nil
        ZStack {
            if let sp = storyPal {
                sp.0
                RadialGradient(colors: [sp.1.opacity(0.8), .clear], center: .topLeading, startRadius: 10, endRadius: 600)
                RadialGradient(colors: [sp.1.opacity(0.4), .clear], center: .bottomTrailing, startRadius: 10, endRadius: 560)
            } else {
                p.base
                RadialGradient(colors: [p.a, .clear], center: .topLeading, startRadius: 10, endRadius: 560)
                RadialGradient(colors: [p.b, .clear], center: .bottomLeading, startRadius: 20, endRadius: 520)
                RadialGradient(colors: [p.c, .clear], center: .topTrailing, startRadius: 10, endRadius: 480)
            }
            if blobs, mood != "gray", mood != "black" {
                FloatingBlobs(enabled: bgMotion && motion && !reduceMotion,
                              accent: blobAccent ?? (storyPal?.0 ?? p.b))
            }
        }
        .ignoresSafeArea()
    }
}

struct ContentView: View {
    @StateObject private var store = ModelStore()
    @StateObject private var runner = LlamaRunner()
    @StateObject private var player = StoryPlayer()
    @StateObject private var library = LibraryStore()

    @AppStorage("lantern.serverURL") private var serverURL = "http://192.168.1.186:7777"
    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.mood") private var backdropMood = "dusk"
    @AppStorage("lantern.textEngine") private var textEngine = "phone"
    @State private var passcode = ""
    @State private var inStory = false
    @State private var showNewStory = false
    @State private var showProfile = false
    @State private var detailTarget: StoryDetailTarget?
    @State private var pendingOpeningID: String?
    @State private var busyNotice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }
    private var storyActive: Bool {
        engineReady && inStory && player.hasStory
    }
    /// PC text engine needs no local GGUF; phone engine needs the downloaded model loaded in memory.
    private var engineReady: Bool {
        textEngine == "pc" || (store.modelURL != nil && runner.loaded)
    }
    private var needsModelFile: Bool {
        textEngine != "pc" && store.modelURL == nil
    }

    var body: some View {
        ZStack {
            if storyActive {
                // Native push/pop: the in-game screen slides in from the right and back out
                // (it is full of live blur materials, so it must stay opaque the whole time -
                // no opacity group, no scale that lets the page behind show through). The start
                // screen shifts 120 pt left underneath like iOS navigation.
                StoryScreenView(player: player, runner: runner, library: library, store: store,
                                inStory: $inStory, onOpenProfile: presentProfile)
                    .transition(.asymmetric(insertion: .move(edge: .trailing),
                                            removal: .move(edge: .trailing)))
                    .zIndex(1)
            } else {
                startScreen
                    .transition(.asymmetric(insertion: .offset(x: -120, y: 0),
                                            removal: .offset(x: -120, y: 0)))
                    .zIndex(0)
            }
            // Story details page: pushed in from the right (opaque slide, no fade) over a black
            // scrim that dims the start page; slides back out on Back. Plain-colour scrim may
            // fade; the page itself must not (a fading page shows the start page through its
            // backdrop and card -> colour shift + bright rim, and materials lose their backdrop).
            if let target = detailTarget {
                Color.black.opacity(0.34)
                    .ignoresSafeArea()
                    .zIndex(9)
                    .transition(.opacity)
                StoryDetailView(library: library, target: target, onStart: { story in
                    if player.busy, storyString(story["id"]) != player.storyID {
                        showNotice("A beat is still being written \u{2014} finish it, then open this story.")
                        return
                    }
                    detailTarget = nil
                    openStory(story)
                }, onClose: { closeDetail() })
                .id(target.id)
                .zIndex(10)
                .transition(.asymmetric(insertion: .move(edge: .trailing),
                                        removal: .move(edge: .trailing)))
            }
            // Creator: slides up from the bottom like a modal sheet, back down on close.
            if showNewStory {
                Color.black.opacity(0.30)
                    .ignoresSafeArea()
                    .zIndex(14)
                    .transition(.opacity)
                NewStoryView(library: library, onClose: { closeNewStory() }) { story in
                    library.storeStory(story)
                    if player.busy, storyString(story["id"]) != player.storyID {
                        closeNewStory()
                        showNotice("Story saved \u{2014} finish the current beat, then open it from Saved stories.")
                        return
                    }
                    closeNewStory(then: { openStory(story) })
                }
                .zIndex(15)
                .transition(.asymmetric(insertion: .move(edge: .bottom),
                                        removal: .move(edge: .bottom)))
            }
            if showProfile {
                // No whole-view transition: the blur, dim and card animate themselves inside
                // ProfileView (backdropOn + cardIn) so the blur can fade via UIKit.
                ProfileView(library: library, store: store, runner: runner, onClose: { closeProfile() })
                    .zIndex(20)
            }
            if let msg = busyNotice {
                Text(msg)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(Color.black.opacity(0.84)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    .padding(.horizontal, 24)
                    .padding(.top, 8)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .zIndex(30)
                    .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .task {
            player.library = library
            library.ensureCovers()
            if !library.savedToken.isEmpty { await library.fetchProfile() }
            // Opening the app: sync automatically from the last PC using the remembered passcode.
            await library.autoSyncOnLaunch(serverURL: serverURL)
        }
        .task {
            // Background sync every 20 s while the app is open on the start screen: picks up stories
            // and settings saved on the PC without any manual Sync button.
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                if Task.isCancelled { break }
                if scenePhase == .active, !inStory, !player.busy {
                    await library.autoSyncOnLaunch(serverURL: serverURL)
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in
            // Back on screen (or back from the background): resume any unfinished thumbnail backfill
            // and quietly refresh from the PC if we already have a remembered passcode.
            if phase == .active {
                if !inStory, !player.busy {
                    library.ensureCovers()
                    Task { await library.autoSyncOnLaunch(serverURL: serverURL) }
                }
            }
        }
        .onChange(of: inStory) { _, active in
            // Refresh the start screen's saved list / turn counts after a story session.
            if !active { library.reload() }
        }
        .onChange(of: player.busy) { _, busy in
            // Home can be tapped while the next beat is being written; refresh the start screen
            // when that background write lands.
            if !busy, !inStory { library.reload() }
        }
        .onChange(of: runner.loaded) { _, ok in
            // An opening was requested while the on-device model was still waking up.
            guard let sid = pendingOpeningID else { return }
            if ok {
                pendingOpeningID = nil
                if inStory, (player.story["id"] as? String) == sid, player.turns.isEmpty {
                    player.writeOpening(using: runner)
                }
            } else if !runner.loading {
                pendingOpeningID = nil
            }
        }
    }

    /// Start page: backdrop + scroll content. Kept as its own view so the root ZStack can
    /// cross-fade / zoom it against the in-game screen.
    private var startScreen: some View {
        ZStack {
            LanternBackdrop(mood: backdropMood, blobs: true, blobAccent: accent,
                            motion: !(showProfile || showNewStory || detailTarget != nil))
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        topBar
                        if needsModelFile {
                            setupView
                        } else {
                            modelView
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.top, 10)
                    .padding(.bottom, 44)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
                .onAppear { uitestScrollStart(proxy) }
            }
        }
    }

    // MARK: Overlay presentation (profile dialog, story creator)

    private func presentProfile() {
        showProfile = true
    }

    /// Small top notice for actions that cannot run while a beat is still being written.
    private func showNotice(_ text: String) {
        withAnimation(.easeOut(duration: 0.18)) { busyNotice = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.8) {
            if busyNotice == text {
                withAnimation(.easeOut(duration: 0.2)) { busyNotice = nil }
            }
        }
    }

    private func closeDetail() {
        withAnimation(.easeInOut(duration: 0.26)) { detailTarget = nil }
    }

    private func closeProfile() {
        // ProfileView already animated its card + dim out before calling this.
        showProfile = false
    }

    /// Creator overlay: animate it out, then run `after` (e.g. open the story just created).
    private func closeNewStory(then after: (() -> Void)? = nil) {
        withAnimation(.easeInOut(duration: 0.28)) { showNewStory = false }
        guard let after else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) { after() }
    }

    /// Screenshot loop only: scroll the start page to a section without synthesizing gestures
    /// (`-lantern.uitest.anchor saved|sync|import|starters`). XCUITest swipes crawl on CI.
    private func uitestScrollStart(_ proxy: ScrollViewProxy) {
        let anchor = uitestArg("lantern.uitest.anchor")
        guard !anchor.isEmpty else { return }
        let id: String
        switch anchor {
        case "saved": id = "sec-saved"
        case "sync": id = "sec-sync"
        case "import": id = "sec-import"
        default: id = "sec-starters"
        }
        let point: UnitPoint = (anchor == "import" || anchor == "sync") ? .bottom : .top
        for delay in [0.4, 0.9, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withoutAnimation { proxy.scrollTo(id, anchor: point) }
            }
        }
    }

    /// Open a story on the in-game screen and kick off its opening beat when it has none yet.
    private func openStory(_ story: [String: Any]) {
        // A beat may still be writing after Home was tapped mid-generation: go straight back into
        // that same live story; other stories wait until the write lands.
        if player.busy {
            let sid = storyString(story["id"])
            if !sid.isEmpty, sid == player.storyID {
                withAnimation(.easeInOut(duration: 0.42)) { inStory = true }
            } else {
                showNotice("A beat is still being written \u{2014} finish it, then open this story.")
            }
            return
        }
        guard player.open(story) else { return }
        library.storeStory(story)
        withAnimation(.easeInOut(duration: 0.42)) { inStory = true }
        let sid = storyString(story["id"])
        if !sid.isEmpty { UserDefaults.standard.set(sid, forKey: "lantern.lastStoryID") }
        let pid = storyString(story["preset_id"])
        let hasCharArt = !(((story["character_images"] as? [String: Any]) ?? [:]).isEmpty)
        if !pid.isEmpty, pid != "custom", !hasCharArt {
            // Starter story with no sprite yet: paint it through the PC's preset-character cache
            // (same as the PC's ensurePresetCharacter) and attach it once it's ready.
            Task {
                guard let url = await ImageStore.shared.paintPresetCharacter(presetID: pid) else { return }
                if (player.story["id"] as? String) == sid {
                    player.applyCharacterImage(url, mood: "calm", guestID: nil, serverStory: nil)
                }
                if var saved = library.storyDict(id: sid) {
                    var imgs = (saved["character_images"] as? [String: Any]) ?? [:]
                    imgs["calm"] = url
                    saved["character_images"] = imgs
                    if storyString(saved["character_image"]).isEmpty { saved["character_image"] = url }
                    if storyString(saved["character_mood"]).isEmpty { saved["character_mood"] = "calm" }
                    library.storeStory(saved)
                }
            }
        }
        guard (story["turns"] as? [Any])?.isEmpty ?? true else { return }
        if textEngine != "pc" && runner.loading {
            // Phone engine still loading the GGUF: write the opening as soon as it is ready.
            pendingOpeningID = story["id"] as? String
        } else {
            player.writeOpening(using: runner)
        }
    }

    // MARK: Top bar (profile pill like the site)

    private var topBar: some View {
        HStack {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").font(.title3.weight(.semibold)).foregroundStyle(accent)
                Text("Lantern Lite").font(.headline.weight(.bold)).foregroundStyle(.white)
            }
            Spacer()
            Button {
                presentProfile()
            } label: {
                HStack(spacing: 6) {
                    Text(avatarEmoji)
                        .font(.footnote)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(LinearGradient(colors: [accent, accent.opacity(0.72)],
                                                                 startPoint: .topLeading, endPoint: .bottomTrailing)))
                    Text("Profile").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                }
                .padding(.leading, 5).padding(.trailing, 12).padding(.vertical, 5)
                .staticGlassCapsule(tintOpacity: 0.44, border: Color.white.opacity(0.10), shadowOpacity: 0.2, shadowRadius: 12, shadowY: 5)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("open-profile")
        }
        .padding(.top, 6)
    }

    private var avatarEmoji: String {
        // Initial only (photos are shown on the profile/start cards, not in the compact pill).
        let n = (UserDefaults.standard.string(forKey: "lantern.playerName") ?? "Traveler").trimmingCharacters(in: .whitespaces)
        return n.isEmpty ? "T" : String(n.prefix(1)).uppercased()
    }

    // MARK: Step 1: get the model from the PC

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                Text("LOCAL \u{00B7} VISUAL NOVEL").font(.caption2.weight(.bold)).tracking(1.6).foregroundStyle(accent)
                Text("Stories painted on your own machine.").font(.system(size: 34, weight: .heavy)).foregroundStyle(.white)
                Text("First, bring the model over from your PC. Lantern Lite needs the same qwen35rp:q4 GGUF (about 5.4 GB) once over Wi-Fi; after that it runs fully offline.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.65))
            }
            setupForm
            Button {
                textEngine = "pc"
            } label: {
                Text("Skip the download \u{2014} write on my PC over Wi-Fi instead")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity).padding(.vertical, 11)
                    .background(Capsule().fill(Color.white.opacity(0.075)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("setup-skip-pc")
        }
    }

    private var setupForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            field("Lantern server on your Wi-Fi") {
                TextField("http://192.168.1.186:7777", text: $serverURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            field("Passcode") {
                SecureField("Your Lantern passcode", text: $passcode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button {
                Task { await store.download(baseURL: serverURL, passcode: passcode) }
            } label: {
                HStack {
                    if store.busy { ProgressView().tint(.white) }
                    Text(store.busy ? "Working…" : "Download qwen35rp:q4 (5.4 GB)").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 13)
            }
            .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
            .disabled(store.busy || passcode.isEmpty)
            .accessibilityIdentifier("setup-download")
            if let p = store.progress {
                ProgressView(value: p).tint(accent)
                HStack {
                    Text(String(format: "%.0f%%", p * 100)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text(String(format: "%.1f / 5.4 GB", p * 5.4)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                }
            }
            if !store.status.isEmpty { Text(store.status).font(.caption).foregroundStyle(.white.opacity(0.6)) }
            if let err = store.error { Text(err).font(.caption).foregroundStyle(lanternRed) }
        }
        .padding(16)
        .glassSurface(radius: 22, tintOpacity: 0.44, border: Color.white.opacity(0.09),
                      shadowOpacity: 0.24, shadowRadius: 18, shadowY: 8, topHighlight: true)
        .appearRise()
    }

    // MARK: Step 2: model controls + library

    private var modelView: some View {
        VStack(alignment: .leading, spacing: 10) {
            // The start screen is always shown straight away. When the phone engine is selected the
            // downloaded GGUF is loaded in the background (no "Load model" gate on every launch);
            // PC-over-Wi-Fi needs no local model at all.
            if textEngine != "pc" {
                if runner.loading {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(.white)
                        Text("Waking the on-device model\u{2026}")
                            .font(.caption).foregroundStyle(.white.opacity(0.72))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .glassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.09), shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
                } else if !runner.loaded, let err = runner.error {
                    HStack(spacing: 8) {
                        Text(err).font(.caption2).foregroundStyle(lanternRed).lineLimit(2)
                        Spacer(minLength: 4)
                        Button {
                            if let url = store.modelURL { runner.load(path: url.path) }
                        } label: {
                            Text("Retry").font(.caption.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Capsule().fill(accent.opacity(0.7)))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .innerCard(radius: 14)
                }
            }
            LibraryView(library: library, showProfile: $showProfile, showNewStory: $showNewStory,
                        detailTarget: $detailTarget) { story in
                openStory(story)
            }
        }
        .task(id: textEngine + "|" + (store.modelURL?.path ?? "")) {
            if textEngine != "pc", let url = store.modelURL, !runner.loaded, !runner.loading {
                runner.load(path: url.path)
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
                .padding(11)
                .glassField(radius: 14)
                .foregroundStyle(.white)
        }
    }
}

#Preview {
    ContentView()
}
