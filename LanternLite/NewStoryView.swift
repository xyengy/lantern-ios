import SwiftUI
import PhotosUI
import UIKit

/// "Create your own story" — visual port of the PC creator form (index.html #custom-form):
/// Story block + cover art, "You play / You talk to" cards, Opening scene,
/// Story features and the sticky "Begin story →" footer.
struct NewStoryView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject private var images = ImageStore.shared
    /// Closes the creator (ContentView animates the overlay out).
    let onClose: () -> Void
    let onCreated: ([String: Any]) -> Void
    /// True when shown inline as the Create tab page instead of a full-screen sheet.
    var embedded: Bool = false

    @AppStorage("lantern.playerName") private var profilePlayerName = "Traveler"
    @AppStorage("lantern.pronouns") private var profilePronouns = ""
    @AppStorage("lantern.draft.playerName") private var playerName = ""
    @AppStorage("lantern.draft.playerPronouns") private var playerPronouns = ""
    @AppStorage("lantern.draft.playerSeeded") private var playerSeeded = false
    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.textEngine") private var textEngine = "phone"

    // Draft is remembered on the device for next time (like the PC creator).
    @AppStorage("lantern.draft.title") private var title = ""
    @AppStorage("lantern.draft.desc") private var summary = ""
    @AppStorage("lantern.draft.tone") private var tone = ""
    @AppStorage("lantern.draft.style") private var styleID = ""
    @AppStorage("lantern.draft.playerRole") private var playerRole = ""
    @AppStorage("lantern.draft.charName") private var charName = ""
    @AppStorage("lantern.draft.charRole") private var charRole = ""
    @AppStorage("lantern.draft.charLook") private var charLook = ""
    @AppStorage("lantern.draft.setting") private var setting = ""
    @AppStorage("lantern.draft.opening") private var openingBrief = ""
    @AppStorage("lantern.draft.dice") private var dice = true
    @AppStorage("lantern.draft.phone") private var phone = false
    @AppStorage("lantern.draft.status") private var statusHUD = false
    @AppStorage("lantern.draft.cover") private var coverRef = ""
    @AppStorage("lantern.draft.bg") private var bgRef = ""
    @AppStorage("lantern.draft.char") private var charRef = ""
    // Roleplay style (same fields/defaults as the PC creator).
    @AppStorage("lantern.draft.rpPov") private var rpPov = "second"
    @AppStorage("lantern.draft.rpTense") private var rpTense = "present"
    @AppStorage("lantern.draft.rpLength") private var rpLength = "auto"
    @AppStorage("lantern.draft.rpEmphasis") private var rpEmphasis = "balanced"
    @AppStorage("lantern.draft.rpPacing") private var rpPacing = "normal"
    @AppStorage("lantern.draft.rpDifficulty") private var rpDifficulty = "normal"
    @AppStorage("lantern.draft.rpGenre") private var rpGenre = ""
    @AppStorage("lantern.draft.rpVoice") private var rpVoice = ""

    @State private var coverItem: PhotosPickerItem?
    @State private var bgItem: PhotosPickerItem?
    @State private var charItem: PhotosPickerItem?
    @State private var busyKind = ""
    @State private var creating = false
    @State private var mediaMsg = ""
    @State private var warning = ""

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }
    private var youTint: Color { Color(red: 0.43, green: 0.66, blue: 1.0) }

    private let tones: [(v: String, label: String)] = [
        ("", "Auto \u{2014} fit the setting"),
        ("Whimsical and warm", "Whimsical & warm"),
        ("Dark, tense and dangerous", "Dark & tense"),
        ("Romantic and yearning", "Romantic & yearning"),
        ("Mysterious and uncanny", "Mysterious & uncanny"),
        ("Action-packed and fast", "Action-packed"),
        ("Cozy and comforting", "Cozy & comforting"),
        ("Melancholy and bittersweet", "Melancholy & bittersweet"),
    ]
    private let pronounOptions = ["", "she/her", "he/him", "they/them", "it/its"]
    private let rpPovOptions: [(v: String, label: String)] = [
        ("second", "Second person (you)"), ("first", "First person (I)"), ("third", "Third person (he/she/they)"),
    ]
    private let rpTenseOptions: [(v: String, label: String)] = [("present", "Present"), ("past", "Past")]
    private let rpLengthOptions: [(v: String, label: String)] = [
        ("auto", "Auto"), ("short", "Short"), ("medium", "Medium"), ("long", "Long"),
    ]
    private let rpEmphasisOptions: [(v: String, label: String)] = [
        ("balanced", "Balanced"), ("dialogue", "Dialogue"), ("action", "Action"),
    ]
    private let rpPacingOptions: [(v: String, label: String)] = [("normal", "Normal"), ("slow", "Slow"), ("fast", "Fast")]
    private let rpDifficultyOptions: [(v: String, label: String)] = [("normal", "Normal"), ("easy", "Easy"), ("hard", "Hard")]

    private var currentStyle: [String: Any] {
        if let hit = library.artStyles.first(where: { storyString($0["id"]) == styleID }) { return hit }
        return library.artStyles.first ?? [:]
    }

    var body: some View {
        Group {
            if embedded {
                formScroll
            } else {
                ZStack {
                    LanternBackdrop(blobs: true, blobAccent: accent)
                    formScroll
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            if !playerSeeded {
                playerName = profilePlayerName
                playerPronouns = profilePronouns
                playerSeeded = true
            }
        }
        .onChange(of: coverItem) { _, item in Task { await picked(item, kind: "cover"); coverItem = nil } }
        .onChange(of: bgItem) { _, item in Task { await picked(item, kind: "bg"); bgItem = nil } }
        .onChange(of: charItem) { _, item in Task { await picked(item, kind: "char"); charItem = nil } }
    }

    private var formScroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    topControls
                    storyBlock.id("newstory-top")
                    youCard
                    themCard
                    openingBlock
                    featuresBlock.id("newstory-features")
                    roleplayBlock
                    if !mediaMsg.isEmpty {
                        Text(mediaMsg).font(.caption2).foregroundStyle(.white.opacity(0.78))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Both characters, your images and these switches are remembered on this device for next time.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.57))
                        .fixedSize(horizontal: false, vertical: true)
                        .id("newstory-bottom")
                    footer
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .dismissKeyboardOnTap()
            }
            .scrollDismissesKeyboard(.immediately)
            .onAppear { uitestScrollNewStory(proxy) }
        }
    }

    private func uitestScrollNewStory(_ proxy: ScrollViewProxy) {
        let spec = uitestArg("lantern.uitest.newstory")
        guard !spec.isEmpty else { return }
        let id = spec == "bottom" ? "newstory-bottom" : "newstory-features"
        for delay in [0.4, 0.9, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withoutAnimation { proxy.scrollTo(id, anchor: spec == "bottom" ? .bottom : .top) }
            }
        }
    }

    private var topControls: some View {
        HStack(spacing: 10) {
            if embedded {
                Button { onClose() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.caption2.weight(.bold))
                        Text("Back").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.165)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.19), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("newstory-back")
            }
            Spacer(minLength: 8)
            if !embedded {
                Button { onClose() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(1))
                        .glassCircle(size: 32, tintOpacity: 0.36)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("newstory-close")
            }
        }
        .padding(.top, 4)
    }

    // MARK: Shared pieces

    private func blockCard<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) { content() }
            .padding(15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(radius: 20, tintOpacity: 0.36, border: Color.white.opacity(0.175),
                          shadowOpacity: 0.2, shadowRadius: 14, shadowY: 7, topHighlight: true)
    }

    private func blockHead(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
            Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.67))
        }
    }

    private func fieldLabel(_ label: String, hint: String = "") -> some View {
        HStack(spacing: 4) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.76))
            if !hint.isEmpty {
                Text(hint).font(.caption2).foregroundStyle(.white.opacity(0.54)).lineLimit(1)
            }
        }
    }

    private func textInput(_ placeholder: String, text: Binding<String>, lines: Int = 1) -> some View {
        TextField(placeholder, text: text, axis: lines > 1 ? Axis.vertical : Axis.horizontal)
            .lineLimit(lines > 1 ? 1...max(lines, 2) : 1...1)
            .font(.footnote)
            .padding(.horizontal, 11).padding(.vertical, 10)
            .glassField(radius: 11)
            .foregroundStyle(.white)
            .textInputAutocapitalization(lines > 1 ? .sentences : .words)
    }

    private func menuBox<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 4) {
            content()
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.78))
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .glassField(radius: 11)
    }

    // MARK: Media tiles

    private func wideTile(ref: String, kind: String, emptyTitle: String, emptySub: String) -> some View {
        Color.clear
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .overlay(tileContent(ref: ref, kind: kind, emptyTitle: emptyTitle, emptySub: emptySub))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
    }

    private func portraitTile(ref: String, kind: String) -> some View {
        ZStack {
            tileContent(ref: ref, kind: kind, emptyTitle: "Character art", emptySub: "Upload or paint")
        }
        .frame(width: 96, height: 128)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
    }

    @ViewBuilder
    private func tileContent(ref: String, kind: String, emptyTitle: String, emptySub: String) -> some View {
        if let img = ImageStore.uiImage(ref: ref, maxPixel: 480) {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            VStack(spacing: 3) {
                Text(emptyTitle).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                Text(emptySub).font(.caption2).foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
            }
            .padding(6)
        }
        if busyKind == kind {
            Color.black.opacity(0.6)
            VStack(spacing: 6) {
                ProgressView().tint(.white)
                Text("Painting\u{2026}").font(.caption2.weight(.semibold)).foregroundStyle(.white)
            }
        }
    }

    private func actionButton(_ label: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(disabled ? 0.4 : 0.92))
                .frame(maxWidth: .infinity).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.17)))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func mediaActions(kind: String, item: Binding<PhotosPickerItem?>, ref: Binding<String>, fill: String) -> some View {
        HStack(spacing: 6) {
            PhotosPicker(selection: item, matching: .images) {
                Text("Upload\u{2026}").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(1))
                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.17)))
            }
            .buttonStyle(.plain)
            .disabled(!busyKind.isEmpty)
            actionButton("Paint with AI", disabled: !busyKind.isEmpty) {
                Task { await paint(kind: kind, fill: fill) }
            }
            if !ref.wrappedValue.isEmpty {
                Button { ref.wrappedValue = "" } label: {
                    Text("Remove").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.78))
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.14)))
                }
                .buttonStyle(.plain)
                .disabled(!busyKind.isEmpty)
            }
        }
    }

    // MARK: Story block

    private var storyBlock: some View {
        blockCard {
            blockHead("Story", "Title, hook & cover art")
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Title", hint: "optional \u{2014} defaults to their name")
                    textInput("e.g. Fog on the Old Pier", text: $title)
                }
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Art style")
                    Menu {
                        ForEach(Array(library.artStyles.enumerated()), id: \.offset) { item in
                            Button(storyString(item.element["label"])) { styleID = storyString(item.element["id"]) }
                        }
                    } label: {
                        menuBox {
                            Text(storyString(currentStyle["label"]).isEmpty ? "Art style" : storyString(currentStyle["label"]))
                                .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                .minimumScaleFactor(0.72)
                        }
                    }
                }
                .frame(width: 140)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Short description", hint: "shown on the story card & details page")
                textInput("One or two lines that hook a reader\u{2026}", text: $summary, lines: 2)
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Tone", hint: "optional")
                    Menu {
                        ForEach(tones, id: \.v) { t in
                            Button(t.label) { tone = t.v }
                        }
                    } label: {
                        menuBox {
                            Text(tones.first(where: { $0.v == tone })?.label ?? tones[0].label)
                                .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Story model")
                    Menu {
                        Button("Auto \u{2014} this phone (on-device)") { textEngine = "phone" }
                        Button("PC over Wi-Fi") { textEngine = "pc" }
                    } label: {
                        menuBox {
                            Text(textEngine == "pc" ? "PC over Wi-Fi" : "Auto \u{2014} this phone")
                                .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                .minimumScaleFactor(0.72)
                        }
                    }
                }
                .frame(width: 134)
            }
            Text(textEngine == "pc" ? "Beats are written by your PC's model over Wi-Fi; falls back to the phone if the PC is off."
                                    : "Beats are written on this phone with the downloaded model. Pick PC over Wi-Fi for speed at home.")
                .font(.caption2).foregroundStyle(.white.opacity(0.62))
            wideTile(ref: coverRef, kind: "cover", emptyTitle: "Cover art", emptySub: "16:9 \u{00B7} shown in your library")
            mediaActions(kind: "cover", item: $coverItem, ref: $coverRef, fill: "a moody lantern-lit scene that hints at a story about to begin")
        }
    }

    // MARK: Character cards

    private var youCard: some View {
        blockCard {
            HStack(alignment: .center) {
                Text("Your character").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Text("YOU PLAY").font(.system(size: 9, weight: .bold)).tracking(1.1)
                    .foregroundStyle(youTint)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(youTint.opacity(0.12)))
                    .overlay(Capsule().stroke(youTint.opacity(0.4), lineWidth: 1))
            }
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Name")
                    textInput("e.g. Rowan Ashby", text: $playerName)
                }
                VStack(alignment: .leading, spacing: 4) {
                    fieldLabel("Pronouns")
                    Menu {
                        ForEach(pronounOptions, id: \.self) { p in
                            Button(p.isEmpty ? "unspecified" : p) { playerPronouns = p }
                        }
                    } label: {
                        menuBox {
                            Text(playerPronouns.isEmpty ? "unspecified" : playerPronouns)
                                .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        }
                    }
                }
                .frame(width: 116)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Who are you?")
                textInput("Background, personality, what you're carrying, what you want\u{2026}", text: $playerRole, lines: 3)
            }
        }
        .overlay(alignment: .topLeading) {
            LinearGradient(colors: [youTint.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 150, height: 2).clipShape(Capsule())
                .padding(.leading, 16).padding(.top, 1)
        }
    }

    private var themCard: some View {
        blockCard {
            HStack(alignment: .center) {
                Text("The character you meet").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Text("YOU TALK TO").font(.system(size: 9, weight: .bold)).tracking(1.1)
                    .foregroundStyle(accent)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(accent.opacity(0.14)))
                    .overlay(Capsule().stroke(accent.opacity(0.45), lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Name")
                textInput("e.g. Wren", text: $charName)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Who are they?")
                textInput("Personality, voice, quirks, secrets, how they treat you\u{2026}", text: $charRole, lines: 3)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Appearance", hint: "optional \u{2014} guides painted sprites")
                textInput("e.g. silver hair, patched coastguard coat, sharp grey eyes", text: $charLook, lines: 2)
            }
            HStack(alignment: .top, spacing: 10) {
                portraitTile(ref: charRef, kind: "char")
                VStack(spacing: 6) {
                    mediaActions(kind: "char", item: $charItem, ref: $charRef, fill: "a mysterious stranger")
                }
                .frame(maxWidth: .infinity)
            }
        }
        .overlay(alignment: .topLeading) {
            LinearGradient(colors: [accent.opacity(0.9), .clear], startPoint: .leading, endPoint: .trailing)
                .frame(width: 150, height: 2).clipShape(Capsule())
                .padding(.leading, 16).padding(.top, 1)
        }
    }

    // MARK: Opening scene

    private var openingBlock: some View {
        blockCard {
            blockHead("Opening scene", "The first beat the local model writes")
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Where and when does it begin? What\u{2019}s happening?")
                textInput("Where and when does the story begin? What's happening right now?", text: $setting, lines: 3)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Opening cue", hint: "optional \u{2014} a better intro")
                textInput("How should the first scene play out? e.g. Start mid-storm with a stranger pulling you out of the water.", text: $openingBrief, lines: 2)
            }
            wideTile(ref: bgRef, kind: "bg", emptyTitle: "Opening background", emptySub: "Painted from the scene text or upload your own")
            mediaActions(kind: "bg", item: $bgItem, ref: $bgRef, fill: "the opening scene of a visual novel")
        }
    }

    // MARK: Story features

    private var featuresBlock: some View {
        blockCard {
            blockHead("Story features", "Switch on the extras that appear while you play")
            featureRow("Luck checks", "Dice appear only at moments where luck decides the outcome \u{2014} never a button you can press yourself", isOn: $dice)
            featureRow("Phone messages", "A virtual phone: your character texts you between beats, and you can text back", isOn: $phone)
            featureRow("Status window", "A small HUD tracking location, time, weather, money & condition", isOn: $statusHUD)
        }
    }

    private func featureRow(_ title: String, _ sub: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(1))
                Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn).labelsHidden().tint(Color(red: 0.2, green: 0.78, blue: 0.35))
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .innerCard(radius: 14)
    }

    // MARK: Roleplay style

    private var roleplayBlock: some View {
        blockCard {
            blockHead("Roleplay style", "How the narrator tells your story")
            rpPick("Narration voice", $rpPov, rpPovOptions)
            rpPick("Tense", $rpTense, rpTenseOptions)
            rpPick("Beat length", $rpLength, rpLengthOptions)
            rpPick("Emphasis", $rpEmphasis, rpEmphasisOptions)
            rpPick("Pacing", $rpPacing, rpPacingOptions)
            rpPick("Difficulty", $rpDifficulty, rpDifficultyOptions)
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Genre / tone flavour", hint: "optional")
                textInput("e.g. gothic mystery, cosy fantasy", text: $rpGenre)
            }
            VStack(alignment: .leading, spacing: 4) {
                fieldLabel("Narrator voice", hint: "optional")
                textInput("e.g. wry, intimate, lyrical", text: $rpVoice)
            }
        }
    }

    private func rpPick(_ label: String, _ sel: Binding<String>, _ options: [(v: String, label: String)]) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.78))
            Spacer(minLength: 4)
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { item in
                    Button(item.element.label) { sel.wrappedValue = item.element.v }
                }
            } label: {
                menuBox {
                    Text(options.first(where: { $0.v == sel.wrappedValue })?.label ?? sel.wrappedValue)
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        .minimumScaleFactor(0.72)
                }
            }
            .frame(maxWidth: 210)
        }
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !warning.isEmpty {
                Text(warning).font(.caption2).foregroundStyle(lanternRed)
            }
            HStack(spacing: 10) {
                if !embedded {
                    Button { onClose() } label: {
                        Text("Cancel").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Capsule().fill(Color.white.opacity(0.165)))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.19), lineWidth: 1))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("newstory-cancel")
                }
                Spacer()
                Button { create() } label: {
                    Text("Begin story \u{2192}").font(.footnote.weight(.bold)).foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Capsule().fill(accent))
                        .shadow(color: accent.opacity(0.3), radius: 12, x: 0, y: 6)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("newstory-begin")
                .disabled(!busyKind.isEmpty || creating)
            }
        }
        .padding(.top, 2)
    }

    // MARK: Create

    private func create() {
        guard !creating else { return }
        warning = ""
        let pn = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cn = charName.trimmingCharacters(in: .whitespacesAndNewlines)
        var missing: [String] = []
        if pn.isEmpty { missing.append("your name") }
        if playerRole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("who you are") }
        if cn.isEmpty { missing.append("their name") }
        if charRole.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("who they are") }
        if setting.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { missing.append("the opening scene") }
        guard missing.isEmpty else {
            warning = "Fill in " + missing.joined(separator: ", ") + " first."
            return
        }
        let style = currentStyle
        let acc = storyString(style["accent"])
        let story = StoryLogic.makeCustomStory(
            title: title, premise: setting, charName: charName, charRole: charRole,
            playerName: pn, playerRole: playerRole,
            artStyleID: storyString(style["id"]), artStylePrompt: storyString(style["prompt"]),
            accent: acc.isEmpty ? "#e8b063" : acc,
            palette: (style["palette"] as? [String]) ?? [],
            description: summary, tone: tone, openingBrief: openingBrief, characterLook: charLook,
            features: ["dice": dice, "phone": phone, "status": statusHUD],
            playerPronouns: playerPronouns,
            coverImage: coverRef, backgroundImage: bgRef, characterImage: charRef,
            roleplayStyle: ["pov": rpPov, "tense": rpTense, "length": rpLength,
                            "emphasis": rpEmphasis, "pacing": rpPacing,
                            "difficulty": rpDifficulty, "genre": rpGenre, "voice": rpVoice])
        creating = true
        onCreated(story)
        clearNewStoryDraft()
        onClose()
    }

    // MARK: Media upload / AI draft painting

    private func picked(_ item: PhotosPickerItem?, kind: String) async {
        guard let item, busyKind.isEmpty else { return }
        busyKind = kind
        mediaMsg = ""
        defer { busyKind = "" }
        guard let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) else {
            mediaMsg = "Couldn't read that photo."
            return
        }
        let sized: UIImage
        switch kind {
        case "cover": sized = cropped(img, width: 768, height: 432)
        case "bg": sized = cropped(img, width: 1280, height: 720)
        default: sized = prepared(img, maxW: 576, maxH: 1024)
        }
        if let ref = await upload(sized, kind: kind) {
            setRef(kind, ref)
        } else {
            mediaMsg = "Couldn't save that image. Try a smaller one."
        }
    }

    /// Center-crop to the PC's media dimensions (cover 768×432, background 1280×720).
    private func cropped(_ img: UIImage, width: CGFloat, height: CGFloat) -> UIImage {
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

    /// Opaque (white-backed) downscale so PNG/HEIC photos and transparent sprites both upload cleanly.
    private func prepared(_ img: UIImage, maxW: CGFloat, maxH: CGFloat) -> UIImage {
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

    private func upload(_ img: UIImage, kind: String) async -> String? {
        guard let png = img.pngData() else { return nil }
        // Windows `/api/upload` knows "cover" / "background" / "character" (not "bg"/"char").
        let apiKind = kind == "bg" ? "background" : (kind == "char" ? "character" : kind)
        if images.canPaint {
            let dataURL = "data:image/png;base64," + png.base64EncodedString()
            if let r = try? await images.pcPost("api/upload", ["kind": apiKind, "data_url": dataURL], timeout: 90),
               StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty {
                _ = await images.downloadRef(url)
                return url
            }
        }
        // PC offline: keep the image on the phone (same /media/... scheme).
        let sub = kind == "cover" ? "covers" : (kind == "char" ? "characters" : "")
        return images.saveImageData(png, ext: "png", subdir: sub)
    }

    private func setRef(_ kind: String, _ ref: String) {
        switch kind {
        case "cover": coverRef = ref
        case "bg": bgRef = ref
        default: charRef = ref
        }
    }

    private func paint(kind: String, fill: String) async {
        guard busyKind.isEmpty else { return }
        guard images.canPaint else {
            mediaMsg = "Connect to your PC first (Sync from PC on the start screen) so Lantern can paint with AI."
            return
        }
        busyKind = kind
        mediaMsg = ""
        defer { busyKind = "" }
        let style = currentStyle
        var body: [String: Any] = ["style_id": storyString(style["id"])]
        var path = ""
        switch kind {
        case "cover":
            // PC: title · summary · setting joined with ". ", capped at 420 characters.
            let bits = [title, summary, setting].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            let raw = bits.isEmpty ? fill : bits.joined(separator: ". ")
            body["prompt"] = String(raw.prefix(420))
            path = "api/cover/draft"
        case "bg":
            // PC: the background draft prompt is just the opening scene setting.
            let st = setting.trimmingCharacters(in: .whitespacesAndNewlines)
            body["prompt"] = st.isEmpty ? fill : st
            path = "api/background/draft"
        default:
            let cn = charName.trimmingCharacters(in: .whitespacesAndNewlines)
            let cr = charRole.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cn.isEmpty, !cr.isEmpty else {
                busyKind = ""
                mediaMsg = "Fill in their name and who they are first, then paint the character."
                return
            }
            body["name"] = cn
            body["role"] = cr
            body["look"] = charLook
            path = "api/character/draft"
        }
        for (k, v) in images.selectedModels() { body[k] = v }
        do {
            let r = try await images.pcPost(path, body, timeout: 700)
            if StoryLogic.boolVal(r["ok"]), let url = r["url"] as? String, !url.isEmpty {
                _ = await images.downloadRef(url)
                setRef(kind, url)
            } else {
                let e = StoryLogic.str(r["error"])
                mediaMsg = e.isEmpty ? "Your PC couldn't paint that right now." : e
            }
        } catch {
            mediaMsg = "Couldn't reach your PC to paint."
        }
    }
}
