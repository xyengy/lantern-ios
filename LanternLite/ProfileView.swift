import SwiftUI
import PhotosUI
import UIKit

/// Visual port of the PC "Your profile" dialog (screenshots 1-6): identity card + accordion tiles.
struct ProfileView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var store: ModelStore
    @ObservedObject var runner: LlamaRunner
    /// Closes the dialog (set by ContentView, which animates the overlay out).
    let onClose: () -> Void
    /// True when shown inline as the Profile tab page instead of the floating modal.
    var embedded: Bool = false
    @ObservedObject private var images = ImageStore.shared
    @StateObject private var onDevice = OnDeviceImageEngine.shared
    @State private var backdropOn = false
    @State private var cardIn = false

    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.fontSize") private var fontSize = 16.0
    @AppStorage("lantern.boxOpacity") private var boxOpacity = 0.78
    @AppStorage("lantern.fontDesign") private var fontDesign = "bold"
    @AppStorage("lantern.textSize") private var textSize = "medium"
    @AppStorage("lantern.textSpeed") private var textSpeed = "normal"
    @AppStorage("lantern.mood") private var mood = "dusk"
    @AppStorage("lantern.theme") private var theme = "glass"
    @AppStorage("lantern.inputAssist") private var inputAssist = false
    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoAdvancedBg") private var autoAdvancedBg = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.showChoices") private var showChoices = false
    @AppStorage("lantern.quickChoices") private var quickChoices = false
    @AppStorage("lantern.weatherFx") private var weatherFx = true
    @AppStorage("lantern.ambientAudio") private var ambientAudio = false
    @AppStorage("lantern.storyColors") private var storyColors = true
    @AppStorage("lantern.bgMotion") private var bgMotion = true
    @AppStorage("lantern.statusFields") private var statusFieldsRaw = "location,weather,money,condition"
    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @AppStorage("lantern.pronouns") private var pronouns = ""
    @AppStorage("lantern.avatar") private var avatar = ""
    @AppStorage("lantern.avatarFile") private var avatarFile = ""
    @AppStorage("lantern.textEngine") private var textEngine = "phone"
    @AppStorage("lantern.selectedEngine") private var selEngine = "anima"
    @AppStorage("lantern.selectedUnet") private var selUnet = ""
    @AppStorage("lantern.selectedClip") private var selClip = ""
    @AppStorage("lantern.selectedVae") private var selVae = ""

    @State private var openTile = ""
    @State private var showResetConfirm = false
    @State private var engineMsg = ""
    @State private var showClearConfirm = false
    @State private var showModelList = false
    @State private var pullName = ""
    @State private var pullMsg = ""
    @State private var comfyOn = false
    @State private var aboutInfo: [String: Any] = [:]
    @State private var updateMsg = ""
    @State private var passCurrent = ""
    @State private var passNew = ""
    @State private var passMsg = ""
    @State private var copiedMsg = ""
    @State private var mediaBg = 0
    @State private var mediaSprites = 0
    @State private var mediaOrphanBytes: Int64 = 0
    @State private var exportURL: URL?
    @State private var ioLoaded = false
    @State private var baselineSnapshot = ""

    // My character
    @State private var personas: [[String: String]] = []
    @State private var activeID = ""
    @State private var charName = ""
    @State private var charPronouns = ""
    @State private var charDesc = ""
    @State private var portraitItem: PhotosPickerItem?
    @State private var profilePhotoItem: PhotosPickerItem?
    @State private var loadedPersonas = false

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }

    /// All editable profile values in one string, so the in-page Confirm button can tell
    /// whether anything has actually changed since the page opened / last confirm.
    private var profileSnapshot: String {
        let personaText = personas.map { p in
            [p["id"] ?? "", p["name"] ?? "", p["pronouns"] ?? "", p["desc"] ?? "", p["image"] ?? ""].joined(separator: "|")
        }.joined(separator: ";")
        return [
            playerName, pronouns, avatar, avatarFile,
            accentHex, mood, theme, fontDesign, textSize, textSpeed,
            String(fontSize), String(boxOpacity), String(inputAssist), String(autoBackgrounds), String(autoAdvancedBg),
            String(autoCharacters), String(showChoices), String(quickChoices), String(weatherFx),
            String(ambientAudio), String(storyColors), String(bgMotion), statusFieldsRaw, textEngine,
            selEngine, selUnet, selClip, selVae,
            personaText, activeID, charName, charPronouns, charDesc,
        ].joined(separator: "\u{1F}")
    }
    private var profileDirty: Bool { !baselineSnapshot.isEmpty && profileSnapshot != baselineSnapshot }
    private var selectedStatusFields: [String] { StoryLogic.normalizeStatusFields(statusFieldsRaw) }
    private func toggleStatusField(_ k: String) {
        var cur = selectedStatusFields
        if let i = cur.firstIndex(of: k) { cur.remove(at: i) }
        else if cur.count < 4 { cur.append(k) }
        else { return }
        statusFieldsRaw = cur.joined(separator: ",")
    }
    private let swatches = ["#ff7a9c", "#f0a75a", "#9fd67a", "#5fd4c4", "#6ea8ff", "#a99bff"]
    private let pronounOptions = ["", "she/her", "he/him", "they/them", "it/its"]
    private let personaPronounOptions = ["", "she/her", "he/him", "they/them", "it/its"]
    private let moods: [(id: String, label: String, color: Color)] = [
        ("dusk", "Dusk", Color(red: 0.42, green: 0.3, blue: 0.75)),
        ("ember", "Ember", Color(red: 0.62, green: 0.28, blue: 0.2)),
        ("forest", "Forest", Color(red: 0.16, green: 0.38, blue: 0.28)),
        ("ocean", "Ocean", Color(red: 0.12, green: 0.3, blue: 0.45)),
        ("ink", "Ink", Color(red: 0.08, green: 0.1, blue: 0.2)),
        ("gray", "Gray", Color(white: 0.28)),
        ("black", "Black", Color.black),
    ]
    private let tiles: [(id: String, title: String, sub: String)] = [
        ("character", "My character", "Your personal roster \u{2014} save several characters, each with a portrait"),
        ("ai", "AI Settings", "Model, speed, scenes & characters"),
        ("interface", "Interface", "Colours, mood, fonts, box opacity & live preview"),
        ("image", "Image engine", "Anima Turbo or NoobAI-XL, models & reference art"),
        ("data", "Data & stats", "Saved stories, cached images & export"),
        ("about", "About & updates", "Version, components & check for updates"),
    ]
    private var visibleTiles: [(id: String, title: String, sub: String)] {
        tiles.filter { $0.id != openTile }
    }

    private static var profileDir: URL {
        let d = ImageStore.docs.appendingPathComponent("profile", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    var body: some View {
        Group {
            if embedded {
                embeddedBody
            } else {
                modalBody
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            withAnimation(.easeOut(duration: 0.22)) { backdropOn = true }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { cardIn = true }
            // Ambient sound belongs to the story screen only; the profile never starts playback.
            loadPersonas()
            if baselineSnapshot.isEmpty { baselineSnapshot = profileSnapshot }
            if !ioLoaded {
                ioLoaded = true
                Task {
                    await images.fetchImageOptions()
                    await fetchAbout()
                    refreshMediaStats()
                }
            }
        }
        .onChange(of: portraitItem) { _, item in loadPortrait(item) }
        .onChange(of: profilePhotoItem) { _, item in loadProfilePhoto(item) }
        .confirmationDialog("Reset all profile settings to defaults?", isPresented: $showResetConfirm, titleVisibility: .visible) {
            Button("Reset to defaults", role: .destructive) { withoutAnimation { resetDefaults() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name, pronouns, accent, fonts, mood, toggles and image options go back to the PC defaults.")
        }
    }

    /// Windows profile dialog: the page behind stays visible, blurred + dimmed, with the dark
    /// glass card floating on top.
    private var modalBody: some View {
        GeometryReader { geo in
            ZStack {
                ProfileDialogBackdrop(shown: backdropOn)
                    .ignoresSafeArea()
                dialogCard(maxScrollHeight: max(240, geo.size.height * 0.64))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 26)
                    .scaleEffect(cardIn ? 1 : 0.94)
                    .opacity(cardIn ? 1 : 0)
            }
        }
    }

    /// Inline Profile tab page: same identity card, settings tiles and footer, scrolled like a normal page.
    private var embeddedBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    LanternTopBar(accent: accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("PROFILE").font(.caption2.weight(.bold)).tracking(1.8).foregroundStyle(accent.opacity(0.9))
                        Text("Your profile").font(.system(size: 28, weight: .heavy)).foregroundStyle(.white)
                    }
                    .padding(.bottom, 2)
                    identityCard.id("profile-top")
                    if !openTile.isEmpty { expandedCard.id("profile-expanded-" + openTile) }
                    tileGrid
                    footer
                }
                .padding(.horizontal, 18)
                .padding(.top, 4)
                .padding(.bottom, 24)
                .dismissKeyboardOnTap()
                .onAppear { uitestOpenProfileTile(proxy) }
            }
            .scrollDismissesKeyboard(.immediately)
        }
    }

    /// Close the dialog: card scales/fades out while the blur + dim fade away, then ContentView
    /// removes the overlay.
    private func dismissDialog() {
        guard cardIn else { return }
        withAnimation(.easeIn(duration: 0.16)) { cardIn = false }
        withAnimation(.easeIn(duration: 0.20)) { backdropOn = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { onClose() }
    }

    // MARK: Dialog card (PC `.modal-card`: dark glass, rounded, hairline border, deep shadow)

    private func dialogCard(maxScrollHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text("Your profile").font(.title3.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Button {
                    dismissDialog()
                } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(1))
                        .staticGlassCircle(size: 32, tintOpacity: 0.36)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("profile-close")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        identityCard.id("profile-top")
                        if !openTile.isEmpty { expandedCard.id("profile-expanded-" + openTile) }
                        tileGrid
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                    .dismissKeyboardOnTap()
                }
                .frame(height: openTile.isEmpty ? 380 : maxScrollHeight)
                .scrollDismissesKeyboard(.immediately)
                .onAppear { uitestOpenProfileTile(proxy) }
            }

            footer
        }
        .background(
            ZStack {
                // Solid-ish dark panel: one blur layer (the backdrop) is enough, a second live
                // material behind the scrolling settings list would re-blur every frame.
                Color(red: 24.0 / 255.0, green: 24.0 / 255.0, blue: 30.0 / 255.0).opacity(0.90)
                LinearGradient(colors: [Color.white.opacity(0.145), Color.clear],
                               startPoint: .top, endPoint: .center)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(Color.white.opacity(0.19), lineWidth: 1)
        )
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(Color.black.opacity(0.02))
                .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 16)
        )
        .dismissKeyboardOnTap()
    }

    /// Screenshot loop: `-lantern.uitest.profile <tile>[:bottom]` opens that tile and brings the
    /// expanded card (top or bottom half) into view without synthesized swipes.
    private func uitestOpenProfileTile(_ proxy: ScrollViewProxy) {
        let spec = uitestArg("lantern.uitest.profile")
        guard !spec.isEmpty else { return }
        let parts = spec.split(separator: ":").map(String.init)
        let tile = parts.first ?? ""
        let bottom = parts.contains("bottom")
        guard tiles.contains(where: { $0.id == tile }) else { return }
        DispatchQueue.main.async {
            withoutAnimation { openTile = tile }
            for delay in [0.4, 0.9, 1.5] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    withoutAnimation { proxy.scrollTo("profile-expanded-" + tile, anchor: bottom ? .bottom : .top) }
                }
            }
        }
    }

    private var panelBg: some View {
        // PC `.p-acc`: inner frosted card (white .045 fill, hairline border); blur carries the
        // backdrop through each tile so the profile reads like the PC's glass sheet.
        // Static glass (no live material): the card scales/fades in as a group, and a material
        // inside a fading group loses its backdrop and changes color when the animation ends.
        StaticGlassSurface(radius: 16, tintOpacity: 0.34, border: Color.white.opacity(0.165),
                           shadowOpacity: 0.14, shadowRadius: 10, shadowY: 5)
    }

    // MARK: Identity card

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                avatarCircle(size: 52, fontSize: 26)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Name stories call you by default").font(.caption2).foregroundStyle(.white.opacity(0.68))
                    TextField("Your name", text: $playerName)
                        .textInputAutocapitalization(.words)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .glassField(radius: 10)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.8), lineWidth: 1.2))
                        .foregroundStyle(.white)
                        .onChange(of: playerName) { _, _ in syncActivePersona() }
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Your pronouns").font(.caption2).foregroundStyle(.white.opacity(0.68))
                    Menu {
                        ForEach(pronounOptions, id: \.self) { p in
                            Button(p.isEmpty ? "None" : p) { pronouns = p; syncActivePersona() }
                        }
                    } label: {
                        HStack {
                            Text(pronouns.isEmpty ? "Pronouns" : pronouns).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.78))
                        }
                        .padding(.horizontal, 9).padding(.vertical, 9)
                        .glassField(radius: 10)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
                    }
                }
                .frame(width: 104)
            }
            Rectangle().fill(.white.opacity(0.17)).frame(height: 1)
            HStack(spacing: 8) {
                PhotosPicker(selection: $profilePhotoItem, matching: .images) {
                    Text("Upload photo\u{2026}").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
                Button {
                    avatar = ""
                } label: {
                    Text("Use initial").font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(avatar == "photo" ? 1 : 0.35))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(.white.opacity(avatar == "photo" ? 0.09 : 0.04)))
                }
                .buttonStyle(.plain)
                .disabled(avatar != "photo")
            }
        }
        .padding(12)
        .background(panelBg)
    }

    @ViewBuilder
    private func avatarCircle(size: CGFloat, fontSize: CGFloat) -> some View {
        if avatar == "photo", let img = profilePhoto() {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size, height: size).clipShape(Circle())
        } else {
            Text(displayAvatar)
                .font(.system(size: fontSize, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(
                    LinearGradient(colors: [accent, accent.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
    }

    private var displayAvatar: String {
        let n = playerName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "T" : String(n.prefix(1)).uppercased()
    }

    /// Unique stored filename per upload so ImageStore's path-keyed decode cache never serves the
    /// previous photo after a replacement (avatar and persona portraits).
    private static func uniquePhotoName(_ prefix: String) -> String {
        let tag = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))
        return prefix + "-" + tag + ".jpg"
    }

    private func profilePhoto() -> UIImage? {
        let f = avatarFile.isEmpty ? "avatar.jpg" : avatarFile
        return ImageStore.decodedImage(path: Self.profileDir.appendingPathComponent(f).path, maxPixel: 72)
    }

    private func loadProfilePhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            defer { profilePhotoItem = nil }
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let small = ImageStore.downsample(img, maxW: 320, maxH: 320)
                let fname = Self.uniquePhotoName("avatar")
                if let d = small.jpegData(compressionQuality: 0.85) {
                    try? d.write(to: Self.profileDir.appendingPathComponent(fname), options: .atomic)
                    avatarFile = fname
                    avatar = "photo"
                }
            }
        }
    }

    // MARK: Tile grid

    private var tileGrid: some View {
        // Keyed by the tile's own id (not its position) so SwiftUI never reuses one tile's view
        // for a different tile when the open card is removed from the grid.
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
            ForEach(visibleTiles, id: \.id) { t in
                tileButton(t)
            }
        }
        .noImplicitAnimations()
    }

    private func toggleTile(_ id: String) {
        let opening = openTile != id
        // Accordion spring: the expanded panel slides open and the card height eases with it.
        withAnimation(.spring(response: 0.40, dampingFraction: 0.86)) {
            openTile = opening ? id : ""
        }
    }

    private func tileButton(_ t: (id: String, title: String, sub: String)) -> some View {
        Button {
            toggleTile(t.id)
        } label: {
            HStack(alignment: .center, spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(t.title).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text(t.sub).font(.caption2).foregroundStyle(.white.opacity(0.67)).lineLimit(1)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.62))
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: 62, alignment: .leading)
            .background(panelBg)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tile-" + t.id)
    }

    @ViewBuilder
    private var expandedCard: some View {
        let meta = tiles.first { $0.id == openTile } ?? tiles[0]
        VStack(alignment: .leading, spacing: 0) {
            Button {
                toggleTile(openTile)
            } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(meta.title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                        Text(meta.sub).font(.caption).foregroundStyle(.white.opacity(0.67))
                    }
                    Spacer()
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold)).foregroundStyle(accent)
                        .padding(.top, 2)
                }
                .padding(12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("tile-collapse")
            Rectangle().fill(Color.white.opacity(0.17)).frame(height: 1)
            VStack(alignment: .leading, spacing: 11) {
                switch openTile {
                case "character": characterPanel
                case "ai": aiPanel
                case "interface": interfacePanel
                case "image": imagePanel
                case "data": dataPanel
                default: aboutPanel
                }
            }
            .padding(12)
        }
        .background(panelBg)
        .transition(.asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.04))
                .combined(with: .scale(scale: 0.97, anchor: .top)),
            removal: .opacity.animation(.easeIn(duration: 0.12))))
    }

    // MARK: My character (screenshot 1)

    private func loadPersonas() {
        guard !loadedPersonas else { return }
        loadedPersonas = true
        var stored: [[String: String]] = []
        if let data = UserDefaults.standard.data(forKey: "lantern.personas"),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            stored = arr
        } else if let s = UserDefaults.standard.string(forKey: "lantern.personas") {
            // Older sync builds stored the roster as a JSON string - migrate it to Data.
            if let data = s.data(using: .utf8),
               let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
                stored = arr
                UserDefaults.standard.set(data, forKey: "lantern.personas")
            }
        } else if let arr = UserDefaults.standard.array(forKey: "lantern.personas") as? [[String: String]] {
            stored = arr
        }
        if !stored.isEmpty {
            personas = stored
            activeID = UserDefaults.standard.string(forKey: "lantern.activePersona") ?? stored[0]["id"] ?? ""
        }
        if personas.isEmpty {
            let id = "p" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10))
            personas = [["id": id, "name": playerName, "pronouns": pronouns, "desc": "", "image": ""]]
            activeID = id
        }
        if !personas.contains(where: { $0["id"] == activeID }) { activeID = personas[0]["id"] ?? "" }
        loadActivePersona()
    }

    private func loadActivePersona() {
        guard let p = personas.first(where: { $0["id"] == activeID }) else { return }
        charName = p["name"] ?? ""
        charPronouns = p["pronouns"] ?? ""
        charDesc = p["desc"] ?? ""
    }

    private func savePersonas() {
        if let data = try? JSONSerialization.data(withJSONObject: personas) {
            UserDefaults.standard.set(data, forKey: "lantern.personas")
        }
        UserDefaults.standard.set(activeID, forKey: "lantern.activePersona")
    }

    private func syncActivePersona() {
        guard let i = personas.firstIndex(where: { $0["id"] == activeID }) else { return }
        personas[i]["name"] = playerName
        personas[i]["pronouns"] = pronouns
        savePersonas()
    }

    private func updateActivePersona() {
        guard let i = personas.firstIndex(where: { $0["id"] == activeID }) else { return }
        personas[i]["name"] = charName
        personas[i]["pronouns"] = charPronouns
        personas[i]["desc"] = charDesc
        playerName = charName
        pronouns = charPronouns
        savePersonas()
    }

    private func selectPersona(_ id: String) {
        withoutAnimation {
            // PC guard: a persona must keep a name; switching away from an empty name keeps it.
            if let cur = personas.first(where: { $0["id"] == activeID }),
               cur["name"]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true,
               !charName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let i = personas.firstIndex(where: { $0["id"] == activeID }) {
                personas[i]["name"] = charName
            }
            activeID = id
            loadActivePersona()
            playerName = charName
            pronouns = charPronouns
            savePersonas()
        }
    }

    private func addPersona() {
        // PC roster caps at 12 characters.
        guard personas.count < 12 else { return }
        withoutAnimation {
            let id = "p" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10))
            personas.append(["id": id, "name": "New character", "pronouns": "", "desc": "", "image": ""])
            selectPersona(id)
        }
    }

    private func deletePersona(_ id: String) {
        guard personas.count > 1 else { return }
        withoutAnimation {
            personas.removeAll { $0["id"] == id }
            if activeID == id { activeID = personas[0]["id"] ?? "" }
            loadActivePersona()
            playerName = charName
            pronouns = charPronouns
            savePersonas()
        }
    }

    private func personaImage(_ p: [String: String]) -> UIImage? {
        guard let f = p["image"], !f.isEmpty else { return nil }
        return ImageStore.decodedImage(path: Self.profileDir.appendingPathComponent(f).path, maxPixel: 160)
    }

    private func loadPortrait(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            defer { portraitItem = nil }
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let small = ImageStore.downsample(img, maxW: 320, maxH: 320)
                let fname = Self.uniquePhotoName(activeID)
                if let d = small.jpegData(compressionQuality: 0.85) {
                    try? d.write(to: Self.profileDir.appendingPathComponent(fname), options: .atomic)
                    if let i = personas.firstIndex(where: { $0["id"] == activeID }) {
                        personas[i]["image"] = fname
                        savePersonas()
                    }
                }
            }
        }
    }

    private var characterPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(personas, id: \.self) { p in
                            let pid = p["id"] ?? ""
                            let active = pid == activeID
                            // Two sibling buttons (select + delete) — never nest a Button inside
                            // another Button's label or SwiftUI swallows/misroutes the delete tap.
                            HStack(spacing: 5) {
                                Button {
                                    selectPersona(pid)
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(String((p["name"] ?? "?").prefix(1)).uppercased())
                                            .font(.caption2.weight(.bold)).foregroundStyle(.white)
                                            .frame(width: 20, height: 20)
                                            .background(Circle().fill(active ? accent : .white.opacity(0.32)))
                                        Text(p["name"] ?? "").font(.caption.weight(.semibold))
                                            .foregroundStyle(active ? accent : .white.opacity(0.93)).lineLimit(1)
                                    }
                                    .padding(.leading, 9).padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if active && personas.count > 1 {
                                    Button {
                                        deletePersona(pid)
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(accent)
                                            .padding(.horizontal, 6).padding(.vertical, 6)
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.trailing, active && personas.count > 1 ? 4 : 9)
                            .background(Capsule().fill(active ? accent.opacity(0.18) : .white.opacity(0.15)))
                            .overlay(Capsule().strokeBorder(active ? accent.opacity(0.85) : .white.opacity(0.21), lineWidth: 1))
                            .clipShape(Capsule())
                        }
                    }
                }
                Button {
                    addPersona()
                } label: {
                    Text("+ New character").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(.white.opacity(0.18)))
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(colors: [accent.opacity(0.35), Color(red: 0.19, green: 0.15, blue: 0.3)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        if let p = personas.first(where: { $0["id"] == activeID }), let img = personaImage(p) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: 96, height: 128).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        } else {
                            Text(charName.isEmpty ? "?" : String(charName.prefix(1)).uppercased())
                                .font(.system(size: 40, weight: .bold)).foregroundStyle(accent)
                        }
                    }
                    .frame(width: 96, height: 128)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.23), lineWidth: 1))
                    PhotosPicker(selection: $portraitItem, matching: .images) {
                        Text("Upload image\u{2026}").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Capsule().fill(.white.opacity(0.18)))
                    }
                    .buttonStyle(.plain)
                    if let active = personas.first(where: { $0["id"] == activeID }), !(active["image"] ?? "").isEmpty {
                        Button {
                            withoutAnimation {
                                if let i = personas.firstIndex(where: { $0["id"] == activeID }) {
                                    if let f = personas[i]["image"], !f.isEmpty {
                                        try? FileManager.default.removeItem(at: Self.profileDir.appendingPathComponent(f))
                                    }
                                    personas[i]["image"] = ""
                                    savePersonas()
                                }
                            }
                        } label: {
                            Text("Remove image").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.68))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text("Character name").font(.caption2).foregroundStyle(.white.opacity(0.67))
                                Spacer()
                                Text("\(charName.count)/100").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.52))
                            }
                            TextField("Character name", text: $charName)
                                .font(.footnote.weight(.semibold))
                                .textInputAutocapitalization(.words)
                                .padding(.horizontal, 9).padding(.vertical, 9)
                                .glassField(radius: 9)
                                .foregroundStyle(.white)
                                .onChange(of: charName) { _, v in
                                    if v.count > 100 { charName = String(v.prefix(100)) }
                                    updateActivePersona()
                                }
                        }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Pronouns").font(.caption2).foregroundStyle(.white.opacity(0.67))
                            Menu {
                                ForEach(pronounOptions, id: \.self) { p in
                                    Button(p.isEmpty ? "None" : p) { charPronouns = p; updateActivePersona() }
                                }
                            } label: {
                                HStack {
                                    Text(charPronouns.isEmpty ? "Pronouns" : charPronouns).font(.footnote).foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.78))
                                }
                                .padding(.horizontal, 8).padding(.vertical, 9)
                                .glassField(radius: 9)
                                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
                            }
                        }
                        .frame(width: 92)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Character description").font(.caption2).foregroundStyle(.white.opacity(0.67))
                            Spacer()
                            Text("\(charDesc.count)/2000").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.52))
                        }
                        TextField("Who are you? Background, personality, appearance, what you're carrying, what you want\u{2026}",
                                  text: $charDesc, axis: .vertical)
                            .font(.footnote)
                            .lineLimit(4...6)
                            .padding(9)
                            .glassField(radius: 9)
                            .foregroundStyle(.white)
                            .onChange(of: charDesc) { _, v in
                                if v.count > 2000 { charDesc = String(v.prefix(2000)) }
                                updateActivePersona()
                            }
                    }
                }
            }
            Text("The selected character is used for \u{201C}You play\u{201D} when you create your own story.")
                .font(.caption2).foregroundStyle(.white.opacity(0.67))
                .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    // MARK: AI Settings (screenshot 2)

    private func toggleRow(_ title: String, _ sub: String, isOn: Binding<Bool>, disabled: Bool = false) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(disabled ? 0.45 : 0.92))
                Text(sub).font(.caption2).foregroundStyle(.white.opacity(disabled ? 0.3 : 0.5)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn).labelsHidden().tint(Color(red: 0.2, green: 0.78, blue: 0.35)).disabled(disabled)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .innerCard(radius: 11)
    }

    private func selectBox<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.67))
            content()
                .padding(.horizontal, 10).padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassField(radius: 10)
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
                .foregroundStyle(.white)
        }
    }

    private var chatModelLabel: String {
        switch textEngine {
        case "pc": return "PC over Wi-Fi \u{2014} your PC's cloud pool"
        case "phone": return "Auto \u{2014} this phone (\(store.currentFile ?? "model"))"
        default: return "Auto \u{2014} default model, strongest for complex beats"
        }
    }

    private var aiPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            selectBox("Chat model Auto = default model, upgraded to your strongest model for complex beats") {
                HStack {
                    Menu {
                        Button("Auto \u{2014} this phone (downloaded model)") { textEngine = "phone" }
                        Button("PC over Wi-Fi \u{2014} your PC's cloud pool") { textEngine = "pc" }
                    } label: {
                        HStack {
                            Text(chatModelLabel).font(.footnote.weight(.semibold)).lineLimit(1)
                            Spacer()
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.78))
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                Button {
                    Task { await store.fetchModels() }
                } label: {
                    Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(.white.opacity(0.17)))
                }
                .buttonStyle(.plain)
                Text(textEngine == "pc" ? "PC mode: beats follow your PC's text engine (cloud pool: Groq, Gemini, NVIDIA, Cohere); falls back to the phone if the PC is off." : "Phone mode: beats run on this phone. Pick PC over Wi-Fi for speed while at home.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.62))
            }
            modelManager
            toggleRow("Multiple-choice buttons", "Show 2-4 suggested actions after each beat. Off = simply type what you do (default)", isOn: $showChoices)
            toggleRow("Quick! two-button choices", "Show just two big choices per beat, with the rest one tap away (needs multiple-choice buttons)", isOn: $quickChoices)
            toggleRow("AI input assist", "Let the AI turn what you type into a natural spoken line. Off = your words are used exactly as you wrote them (default)", isOn: $inputAssist)
            toggleRow("Paint scene backgrounds", "ComfyUI paints a backdrop whenever the scene changes", isOn: $autoBackgrounds)
            toggleRow("Auto high-detail backgrounds", "Complex scenes get an extra 1.5\u{00D7} hi-res refine pass (slower, sharper)", isOn: $autoAdvancedBg)
            toggleRow("Show full-body character", "Generate and display the character sprite over the scene", isOn: $autoCharacters)
            toggleRow("Weather & time-of-day look", "Scene light shifts with the story clock; rain, snow, fog and fireflies drift over the backdrop", isOn: $weatherFx)
            toggleRow("Subtle background motion", "Slowly drift the painted scene behind the dialogue", isOn: $bgMotion)
            Text("Text speed").font(.caption2).foregroundStyle(.white.opacity(0.67))
            Picker("Text speed", selection: $textSpeed) {
                Text("Slow").tag("slow")
                Text("Normal").tag("normal")
                Text("Fast").tag("fast")
                Text("Instant").tag("instant")
            }
            .pickerStyle(.segmented)
            toggleRow("Ambient soundscape", "Auto-matches the scene \u{2014} train, plane, car, ocean, creek, campfire, tavern, forest, city, rain, snow, wind\u{2026} Synthesised live on your phone, no audio files", isOn: $ambientAudio)
                .onChange(of: ambientAudio) { _, on in
                    // Never start ambient playback from the profile/start screen; turning it off
                    // always silences any lingering sound. StoryScreen starts it with story context.
                    if !on {
                        AmbientSoundscape.shared.setStoryAmbient(false, weather: "", scene: "", location: "")
                    }
                }
        }
    }

    private var modelManager: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Model manager").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(1))
                Spacer()
                Circle().fill(comfyOn ? Color.green : Color.gray).frame(width: 7, height: 7)
                Text("ComfyUI \(comfyOn ? "on" : "off")").font(.caption2).foregroundStyle(.white.opacity(0.67))
                Button {
                    Task { await startComfy() }
                } label: {
                    Text("Start").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(.white.opacity(0.19)))
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(store.downloadedModels().enumerated()), id: \.offset) { item in
                modelRow(name: item.element.name, size: item.element.size)
            }
            if let err = store.error {
                Text(err).font(.caption2).foregroundStyle(lanternRed)
            }
            if store.busy, let p = store.progress { ProgressView(value: p).tint(accent) }
            if !store.status.isEmpty {
                Text(store.status).font(.caption2).foregroundStyle(.white.opacity(0.67))
            }
            HStack(spacing: 8) {
                TextField("Model name \u{2014} e.g. qwen3:8b", text: $pullName)
                    .font(.footnote)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassField(radius: 10)
                    .foregroundStyle(.white)
                Button {
                    let n = pullName.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !n.isEmpty else { return }
                    Task {
                        pullMsg = await store.pullModel(n)
                        pullName = ""
                        showModelList = true
                        await store.fetchModels()
                    }
                } label: {
                    Text("Pull").font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(0.21)))
                }
                .buttonStyle(.plain)
                .disabled(store.busy)
            }
            if !pullMsg.isEmpty {
                Text(pullMsg).font(.caption2).foregroundStyle(.white.opacity(0.68))
            }
            Button {
                showModelList.toggle()
                if showModelList { Task { await store.fetchModels() } }
            } label: {
                Text(showModelList ? "Hide PC models" : "Download models from PC\u{2026}")
                    .font(.caption.weight(.semibold)).foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            if showModelList {
                ForEach(Array(store.models.enumerated()), id: \.offset) { item in
                    remoteRow(item.element)
                }
            }
            Text("Browse the Ollama library or GGUF models on Hugging Face, copy a name and pull. Pulling happens on your PC's Ollama; the phone downloads the GGUF once over Wi-Fi.")
                .font(.caption2).foregroundStyle(.white.opacity(0.57))
        }
    }

    private func prettyModelName(_ n: String) -> String {
        let low = n.lowercased()
        if low.contains("qwen3.5-uncensored-aggressive-4b") { return "tripolskypetr/qwen3.5-uncensored-aggressive:4b" }
        if low.contains("qwen35rp-q4") { return "qwen35rp:q4" }
        if low.contains("aetherweave") { return "aetherweave:q4" }
        return n.replacingOccurrences(of: ".gguf", with: "")
    }

    private func isDefaultModel(_ name: String) -> Bool {
        name.lowercased().contains("qwen35rp-q4") || name.lowercased().contains("qwen35rp:q4")
    }

    private func modelRow(name: String, size: Int64) -> some View {
        let active = store.currentFile == name
        let isDefault = isDefaultModel(name)
        return HStack(spacing: 6) {
            if active { Circle().fill(.white).frame(width: 5, height: 5) }
            Text(prettyModelName(name)).font(.caption.weight(isDefault ? .bold : .semibold)).foregroundStyle(.white.opacity(1)).lineLimit(1)
            Spacer(minLength: 4)
            Text(String(format: "%.1f GB", Double(size) / 1_000_000_000.0)).font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.67))
            if isDefault && active {
                Text("Default").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.16)))
            } else {
                Button {
                    if active {
                        store.deleteModel()
                        runner.loaded = false
                    } else {
                        store.useModel(file: name)
                        runner.loaded = false
                        if let url = store.modelURL { runner.load(path: url.path) }
                    }
                } label: {
                    Text(active ? "Delete" : "Use").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.93))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.19)))
                }
                .buttonStyle(.plain)
                .disabled(store.busy)
            }
        }
        .padding(.vertical, 2)
    }

    private func remoteRow(_ m: [String: Any]) -> some View {
        let model = storyString(m["model"])
        let size = Int64(StoryLogic.intVal(m["size"]) ?? 0)
        let defaultOne = StoryLogic.boolVal(m["default"])
        let guess: String = defaultOne ? "qwen35rp-q4.gguf"
            : (model.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".gguf")
        let downloaded = store.downloadedModels().contains { $0.name == guess }
        return HStack(spacing: 6) {
            Text(prettyModelName(guess)).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.93)).lineLimit(1)
            Spacer(minLength: 4)
            Text(size > 0 ? String(format: "%.1f GB", Double(size) / 1_000_000_000.0) : "").font(.caption2).foregroundStyle(.white.opacity(0.62))
            Button {
                Task {
                    await store.downloadModel(model)
                    // Only reload the on-device model if the download actually succeeded; otherwise
                    // modelURL still points at the old model and reloading it wastes 10-30 s.
                    if store.error == nil, let url = store.modelURL {
                        runner.loaded = false
                        runner.load(path: url.path)
                    }
                }
            } label: {
                Text(downloaded ? "Re-download" : "Download").font(.caption2.weight(.semibold)).foregroundStyle(accent)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(accent.opacity(0.2)))
            }
            .buttonStyle(.plain)
            .disabled(store.busy)
        }
    }

    private func startComfy() async {
        do {
            let r = try await images.pcPost("api/comfy/start", [:], timeout: 30)
            comfyOn = true
            engineMsg = StoryLogic.boolVal(r["already"]) ? "ComfyUI is already running." : "Starting ComfyUI on your PC\u{2026}"
        } catch {
            engineMsg = "Couldn't reach your PC to start ComfyUI."
        }
    }

    private func fetchAbout() async {
        do {
            let a = try await images.pcGet("api/about", timeout: 25)
            aboutInfo = a
        } catch { /* PC offline */ }
        await images.fetchImageOptions()
        comfyOn = StoryLogic.boolVal(images.imageOptions["ok"])
    }

    // MARK: Interface (screenshot 3)

    private var interfacePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            previewCard
            Text("Accent colour").font(.caption2).foregroundStyle(.white.opacity(0.67))
            HStack(spacing: 10) {
                ForEach(swatches, id: \.self) { hex in
                    Button {
                        accentHex = hex
                    } label: {
                        Circle().fill(Color(hex: hex))
                            .frame(width: 26, height: 26)
                            .overlay(Circle().stroke(.white.opacity(accentHex.lowercased() == hex ? 0.95 : 0.25), lineWidth: accentHex.lowercased() == hex ? 2 : 1.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Text("Custom colour").font(.caption2).foregroundStyle(.white.opacity(0.67))
                Spacer()
                Circle().fill(accent).frame(width: 11, height: 11)
                Text(accentHex.lowercased()).font(.caption2.monospaced()).foregroundStyle(.white.opacity(0.68))
            }
            RainbowSlider(hex: $accentHex)
            Text("Backdrop mood").font(.caption2).foregroundStyle(.white.opacity(0.67))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    ForEach(Array(moods.enumerated()), id: \.offset) { item in
                        let m = item.element
                        let active = mood == m.id
                        Button {
                            mood = m.id
                            theme = (m.id == "gray" || m.id == "black") ? m.id : "glass"
                        } label: {
                            Text(m.label).font(.caption.weight(.semibold)).foregroundStyle(active ? .white : .white.opacity(0.83))
                                .padding(.horizontal, 11).padding(.vertical, 6)
                                .background(Capsule().fill(active ? m.color.opacity(0.85) : m.color.opacity(0.35)))
                                .overlay(Capsule().strokeBorder(active ? .white.opacity(0.44) : .white.opacity(0.19), lineWidth: 1))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            toggleRow("Stories recolour the interface", "Each story sets its own accent & mood. Off = keep your theme", isOn: $storyColors)
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Text size").font(.caption2).foregroundStyle(.white.opacity(0.67))
                    Picker("Text size", selection: Binding(get: { textSize }, set: { v in
                        textSize = v
                        fontSize = v == "small" ? 14 : (v == "large" ? 19 : 16)
                    })) {
                        Text("Small").tag("small")
                        Text("Medium").tag("medium")
                        Text("Large").tag("large")
                    }
                    .pickerStyle(.segmented)
                    .font(.footnote.weight(.semibold))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Reading font").font(.caption2).foregroundStyle(.white.opacity(0.67))
                    Picker("Reading font", selection: $fontDesign) {
                        Text("Bold").tag("bold")
                        Text("Sans").tag("sans")
                        Text("Serif").tag("serif")
                        Text("Mono").tag("mono")
                    }
                    .pickerStyle(.segmented)
                    .font(.footnote.weight(.semibold))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Dialogue box opacity").font(.caption2).foregroundStyle(.white.opacity(0.67))
                    Spacer()
                    Text("\(Int(boxOpacity * 100))%").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.67))
                }
                Slider(value: $boxOpacity, in: 0.35...0.96).tint(accent)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Status HUD details").font(.caption2).foregroundStyle(.white.opacity(0.67))
                Text("Choose up to 4 details to show in the compact in-game status row").font(.caption2).foregroundStyle(.white.opacity(0.55))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(StoryLogic.statusKeys, id: \.self) { k in
                        let on = selectedStatusFields.contains(k)
                        let maxed = !on && selectedStatusFields.count >= 4
                        Button { toggleStatusField(k) } label: {
                            Text(StoryLogic.statusLabels[k] ?? k)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(on ? .white : .white.opacity(maxed ? 0.3 : 0.7))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(on ? accent.opacity(0.28) : Color.white.opacity(0.06)))
                                .overlay(Capsule().strokeBorder(on ? accent.opacity(0.6) : Color.white.opacity(0.12), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(maxed)
                        .accessibilityIdentifier("status-field-\(k)")
                    }
                }
                Text("Four max. Unselected details still live in the full sheet.").font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            toggleRow("Keep running when the window closes", "Desktop app only: closing the Lantern window hides it to the tray and the server keeps running (phone stays connected). Off = closing quits Lantern", isOn: .constant(true), disabled: true)
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\u{25CF} Moonlit Courtyard").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.93))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.17)))
                Spacer()
                Text("\u{201C}Tell me what happened.\u{201D}").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(1))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.17)))
                    .overlay(Capsule().stroke(.white.opacity(0.27), lineWidth: 1))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(playerName.uppercased()).font(.caption2.weight(.bold)).tracking(0.5).foregroundStyle(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(accent.opacity(0.75)))
                Text("Rain softly taps the lantern glass.").font(previewFont).foregroundStyle(.white.opacity(0.93))
                Text("\u{201C}Looks like our story is just beginning.\u{201D}").font(previewFont.weight(.bold)).foregroundStyle(.white)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color(red: 0.1, green: 0.06, blue: 0.24).opacity(0.9)))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accent.opacity(0.4), lineWidth: 1))
        }
    }

    private var previewFont: Font {
        let size = CGFloat(fontSize)
        switch fontDesign {
        case "serif": return .system(size: size, design: .serif)
        case "mono": return .system(size: size - 1, design: .monospaced)
        case "sans": return .system(size: size, weight: .regular)
        default: return .system(size: size, weight: .semibold)
        }
    }

    // MARK: Image engine (screenshot 4)

    private var imagePanel: some View {
        let o = images.imageOptions
        let unets = (o["unets"] as? [String]) ?? []
        let clips = (o["clips"] as? [String]) ?? []
        let vaes = (o["vaes"] as? [String]) ?? []
        let def = (o["defaults"] as? [String: String]) ?? [:]
        let adv = (o["advanced"] as? [String: Any]) ?? [:]
        let advW = StoryLogic.intVal(adv["width"]) ?? 2880
        let advH = StoryLogic.intVal(adv["height"]) ?? 1620
        let nb = (o["noobai"] as? [String: Any]) ?? [:]
        let nbReady = StoryLogic.boolVal(nb["available"])
        let nbCkpt = storyString(nb["checkpoint"])
        let nbSteps = StoryLogic.intVal(nb["steps"]) ?? 28
        let noobaiOn = selEngine == "noobai"
        return VStack(alignment: .leading, spacing: 10) {
            Text("Image model").font(.caption2).foregroundStyle(.white.opacity(0.67))
            HStack(spacing: 6) {
                imageEngineButton("anima", "Anima Turbo")
                imageEngineButton("noobai", "NoobAI-XL")
            }
            Text(noobaiOn
                 ? "NoobAI-XL: Danbooru-tag anime model with broad copyright-character knowledge for backgrounds, covers and event cuts (28 steps + 1.5\u{00D7} hires refine to 2016\u{00D7}1152). Character sprites use Anima Turbo for better description/style accuracy."
                 : "Anima Turbo: fast local anime model (8 steps, 1920\u{00D7}1080). Best for painterly backgrounds and original characters.")
                .font(.caption2).foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top) {
                Text(noobaiOn
                     ? (nbReady ? "Selected: \(nbCkpt) \u{00B7} \(nbSteps) steps \u{00B7} CFG 5. Backgrounds 1344\u{00D7}768 + 1.5\u{00D7} hires refine (2016\u{00D7}1152); covers and event cuts refined too."
                                : "NoobAI-XL checkpoint not installed. Put NoobAI-XL-v1.1.safetensors in ComfyUI/models/checkpoints, then Refresh.")
                     : (o.isEmpty ? "Connect to your PC to list its ComfyUI models."
                                  : "Found \(unets.count) diffusion model(s), \(clips.count) text encoder(s), \(vaes.count) VAE(s). High-detail pass: \(advW)\u{00D7}\(advH)."))
                    .font(.caption2).foregroundStyle(.white.opacity(0.67))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button {
                    Task { await images.fetchImageOptions() }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise").font(.caption2.weight(.bold))
                        Text("Refresh").font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(.white.opacity(0.19)))
                }
                .buttonStyle(.plain)
            }
            if !noobaiOn {
                HStack(alignment: .top, spacing: 8) {
                    optionMenu("Diffusion model (UNET)", selection: $selUnet, options: unets, autoName: def["unet"] ?? "")
                    optionMenu("Text encoder (CLIP)", selection: $selClip, options: clips, autoName: def["clip"] ?? "")
                    optionMenu("VAE", selection: $selVae, options: vaes, autoName: def["vae"] ?? "")
                }
            }
            HStack(spacing: 8) {
                Circle().fill(images.canPaint ? Color.green : Color.gray).frame(width: 7, height: 7)
                Text(images.canPaint ? "PC painting ready \u{2014} \(images.base)" : "PC painting: sync from your PC first")
                    .font(.caption2).foregroundStyle(.white.opacity(0.68))
            }
            HStack(spacing: 8) {
                Circle().fill(onDevice.isInstalled ? Color.green : Color.gray).frame(width: 7, height: 7)
                Text(onDevice.isInstalled ? "On-device Core ML fallback installed" : "On-device Core ML fallback: not installed")
                    .font(.caption2).foregroundStyle(.white.opacity(0.68))
                Spacer()
                Button {
                    Task { engineMsg = await onDevice.downloadFromPC() }
                } label: {
                    Text("Download").font(.caption2.weight(.semibold)).foregroundStyle(accent)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Capsule().fill(accent.opacity(0.2)))
                }
                .buttonStyle(.plain)
                .disabled(onDevice.busy || !images.canPaint)
            }
            if onDevice.busy { ProgressView(value: onDevice.progress).tint(accent) }
            if !onDevice.status.isEmpty { Text(onDevice.status).font(.caption2).foregroundStyle(.white.opacity(0.67)) }
            if !engineMsg.isEmpty { Text(engineMsg).font(.caption2).foregroundStyle(.white.opacity(0.67)) }
        }
    }

    private func imageEngineButton(_ id: String, _ title: String) -> some View {
        let on = selEngine == id
        return Button { selEngine = id } label: {
            Text(title).font(.caption.weight(.semibold))
                .foregroundStyle(on ? Color.white : Color.white.opacity(0.73))
                .frame(maxWidth: .infinity).padding(.vertical, 9)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(on ? accent.opacity(0.28) : Color.white.opacity(0.14)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(on ? accent.opacity(0.55) : Color.white.opacity(0.17), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("image-engine-\(id)")
    }

    private func optionMenu(_ label: String, selection: Binding<String>, options: [String], autoName: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.67)).lineLimit(1)
            Menu {
                Button("Auto (\(autoName.isEmpty ? "default" : autoName))") { selection.wrappedValue = "" }
                ForEach(options, id: \.self) { name in
                    Button(name) { selection.wrappedValue = name }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(selection.wrappedValue.isEmpty ? "Auto (\(autoName.isEmpty ? "default" : autoName))" : selection.wrappedValue)
                        .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.78))
                }
                .padding(.horizontal, 8).padding(.vertical, 9)
                .glassField(radius: 9)
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(.white.opacity(0.19), lineWidth: 1))
            }
        }
    }

    // MARK: Data & stats (screenshot 5)

    /// Counts cached media and finds orphan files (same keep-set as clearMediaCache), so the
    /// "Clean up unused images" figure matches what cleanup will actually free.
    private func scanMedia() -> (bg: Int, sprites: Int, orphanBytes: Int64, orphans: [URL]) {
        let fm = FileManager.default
        let rootURL = ImageStore.mediaDir
        let rootPath = rootURL.standardizedFileURL.path
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        var keep = Set<String>()
        func protect(_ obj: Any) {
            for ref in LibraryStore.allMediaRefs(in: obj) {
                guard let url = LibraryStore.localMediaURL(ref) else { continue }
                let path = url.standardizedFileURL.path
                if path.hasPrefix(prefix) { keep.insert(String(path.dropFirst(prefix.count))) }
            }
        }
        if let files = try? fm.contentsOfDirectory(at: LibraryStore.storiesDir, includingPropertiesForKeys: nil) {
            for u in files where u.pathExtension.lowercased() == "json" {
                if let d = try? Data(contentsOf: u),
                   let obj = try? JSONSerialization.jsonObject(with: d) { protect(obj) }
            }
        }
        var localRaw: Any = [String: Any]()
        if let d = try? Data(contentsOf: LibraryStore.localIntrosURL),
           let j = try? JSONSerialization.jsonObject(with: d) { localRaw = j }
        protect(library.introsRaw as Any)
        protect(localRaw)
        var bg = 0, sprites = 0
        var orphanBytes: Int64 = 0
        var orphans: [URL] = []
        if let en = fm.enumerator(at: rootURL, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]) {
            for case let u as URL in en {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let path = u.standardizedFileURL.path
                guard path.hasPrefix(prefix) else { continue }
                let rel = String(path.dropFirst(prefix.count))
                let isCover = rel.hasPrefix("covers/")
                let isChar = rel.hasPrefix("characters/")
                let isJSON = u.pathExtension.lowercased() == "json"
                if isChar { sprites += 1 } else if !isCover && !isJSON { bg += 1 }
                if isCover || isChar || keep.contains(rel) { continue }
                orphanBytes += Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
                orphans.append(u)
            }
        }
        return (bg, sprites, orphanBytes, orphans)
    }

    private func refreshMediaStats() {
        let s = scanMedia()
        mediaBg = s.bg
        mediaSprites = s.sprites
        mediaOrphanBytes = s.orphanBytes
    }

    private var dataPanel: some View {
        let beats = library.stories.reduce(0) { $0 + ($1.turns ?? 0) }
        let urlStr = images.base.isEmpty ? "Not connected \u{2014} sync with your PC" : images.base
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                statTile("\(library.stories.count)", "STORIES")
                statTile("\(beats)", "BEATS PLAYED")
                statTile("\(mediaBg)", "BACKGROUNDS")
                statTile("\(mediaSprites)", "SPRITES")
            }
            HStack(spacing: 8) {
                Button {
                    showClearConfirm = true
                } label: {
                    Text(String(format: "Clean up unused images (%.1f MB)", Double(mediaOrphanBytes) / 1_048_576.0))
                        .font(.caption.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Capsule().fill(.white.opacity(0.19)))
                }
                .buttonStyle(.plain)
                .confirmationDialog("Remove unused cached images from the phone?", isPresented: $showClearConfirm) {
                    Button("Clean up", role: .destructive) { clearMediaCache() }
                    Button("Cancel", role: .cancel) {}
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Open Lantern on your PC").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(1))
                Text("Same Wi-Fi as this phone. Start Lantern on your PC to paint art and write beats over Wi-Fi.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.67))
                HStack(spacing: 8) {
                    Text(urlStr).font(.caption.monospaced()).foregroundStyle(.white).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassField(radius: 9)
                    Button {
                        UIPasteboard.general.string = urlStr
                        copiedMsg = "Copied"
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            if copiedMsg == "Copied" { copiedMsg = "" }
                        }
                    } label: {
                        Text("Copy").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(.white.opacity(0.19)))
                    }
                    .buttonStyle(.plain)
                }
                if !copiedMsg.isEmpty { Text(copiedMsg).font(.caption2).foregroundStyle(.white.opacity(0.68)) }
            }
            .padding(10)
            .innerCard(radius: 12)
            VStack(alignment: .leading, spacing: 6) {
                Text("Sign-in passcode").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(1))
                Text("Passcode protects your PC's Lantern on Wi-Fi. Change it here (saved on the PC).")
                    .font(.caption2).foregroundStyle(.white.opacity(0.67))
                SecureField("Current passcode", text: $passCurrent)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassField(radius: 9)
                    .foregroundStyle(.white)
                SecureField("New passcode (4+ characters)", text: $passNew)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .glassField(radius: 9)
                    .foregroundStyle(.white)
                HStack(spacing: 8) {
                    Button {
                        Task {
                            do {
                                _ = try await images.pcPost("api/auth/password", ["action": "change", "current": passCurrent, "new_password": passNew], timeout: 20)
                                passMsg = "Passcode changed on your PC."
                                passCurrent = ""; passNew = ""
                            } catch {
                                passMsg = "Couldn't change passcode: check the current one."
                            }
                        }
                    } label: {
                        Text("Change passcode").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.19)))
                    }
                    .buttonStyle(.plain)
                    Button {
                        Task {
                            do {
                                _ = try await images.pcPost("api/auth/password", ["action": "disable", "current": passCurrent], timeout: 20)
                                passMsg = "Passcode turned off on your PC."
                                passCurrent = ""
                            } catch {
                                passMsg = "Couldn't turn off the passcode: check the current one."
                            }
                        }
                    } label: {
                        Text("Turn off").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.19)))
                    }
                    .buttonStyle(.plain)
                    Button {
                        library.signOut()
                        passMsg = "Signed out on this phone. Sync again to reconnect."
                    } label: {
                        Text("Sign out this device").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(.white.opacity(0.19)))
                    }
                    .buttonStyle(.plain)
                }
                if !passMsg.isEmpty { Text(passMsg).font(.caption2).foregroundStyle(.white.opacity(0.68)) }
            }
            .padding(10)
            .innerCard(radius: 12)
        }
    }

    private func statTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.title3.weight(.bold)).foregroundStyle(accent)
            Text(label).font(.system(size: 9, weight: .semibold)).tracking(0.5).foregroundStyle(.white.opacity(0.62))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .innerCard(radius: 11)
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(.white.opacity(0.17), lineWidth: 1))
    }

    private func exportAll() {
        var arr: [[String: Any]] = []
        for s in library.stories {
            if let d = library.storyDict(id: s.id) { arr.append(d) }
        }
        let doc: [String: Any] = ["exported_at": Int(Date().timeIntervalSince1970), "stories": arr]
        guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted]) else { return }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lantern-stories.json")
        if (try? data.write(to: url, options: .atomic)) != nil { exportURL = url }
    }

    /// Orphan-only cleanup: removes cached media files no story / cached starter intro points at.
    /// Every referenced `/media/...` file is protected by its relative path under Documents/media,
    /// including event-cuts and on-device art. Covers, character sprites and all directories stay.
    private func clearMediaCache() {
        let fm = FileManager.default
        // Only remove orphan regular files; never remove directories (eventcuts/ondevice stay)
        // and never touch covers or character sprites.
        for u in scanMedia().orphans { try? fm.removeItem(at: u) }
        refreshMediaStats()
        images.version += 1
    }

    // MARK: About (screenshot 6)

    private var aboutPanel: some View {
        let a = aboutInfo
        let exe = (a["exe"] as? [String: Any]) ?? [:]
        let df = DateFormatter()
        df.dateFormat = "MMM d, h:mm a"
        let exeMtime = StoryLogic.intVal(exe["mtime"]).map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
        let srvMtime = StoryLogic.intVal(a["server_mtime"]).map { Date(timeIntervalSince1970: Double($0) / 1000.0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Lantern").font(.headline.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Text(a.isEmpty ? "Lite 5.19" : "v\(storyString(a["version"]))")
                    .font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(Capsule().fill(.white.opacity(0.21)))
            }
            if a.isEmpty {
                Text("Your PC isn't reachable right now. Phone app: Lantern Lite 5.19 \u{00B7} on-device qwen35rp:q4 GGUF / PC text over Wi-Fi.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.67))
            } else {
                infoRow("Phone app", "LanternLite.ipa \u{00B7} v5.19")
                if let exeMtime {
                    infoRow("Desktop app", "Lantern.exe \u{00B7} \(String(format: "%.1f", Double(StoryLogic.intVal(exe["size"]) ?? 0) / 1_048_576.0)) MB \u{00B7} \(df.string(from: exeMtime))")
                }
                if let srvMtime { infoRow("Server", "server.py \u{00B7} \(df.string(from: srvMtime))") }
                infoRow("Python", "\(storyString(a["python"])) (\(storyString(a["platform"])))")
            }
            Button {
                Task {
                    do {
                        let u = try await images.pcGet("api/update/check", timeout: 30)
                        let latest = StoryLogic.str(u["latest"])
                        let notes = StoryLogic.str(u["notes"])
                        if StoryLogic.boolVal(u["available"]) {
                            updateMsg = "Update available on your PC: \(latest).\(notes.isEmpty ? "" : " " + notes)"
                        } else if !notes.isEmpty {
                            updateMsg = notes
                        } else {
                            updateMsg = "Everything is up to date" + (latest.isEmpty ? "." : " (\(latest)).")
                        }
                    } catch {
                        updateMsg = "Couldn't check updates: PC not reachable."
                    }
                }
            } label: {
                Text("Check for updates").font(.caption.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 11).padding(.vertical, 6)
                    .background(Capsule().fill(.white.opacity(0.19)))
            }
            .buttonStyle(.plain)
            Text(updateMsg.isEmpty ? "Press \u{201C}Check for updates\u{201D}." : updateMsg)
                .font(.caption2).foregroundStyle(.white.opacity(0.67))
            Text("Stories, settings and models stay on your devices. Phone updates are installed by sideloading the new LanternLite.ipa (stories stay).")
                .font(.caption2).foregroundStyle(.white.opacity(0.57))
        }
    }

    private func infoRow(_ k: String, _ v: String) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.caption2).foregroundStyle(.white.opacity(0.67))
            Spacer()
            Text(v).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(1)).multilineTextAlignment(.trailing)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                showResetConfirm = true
            } label: {
                Text("Reset to defaults").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.78))
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(Capsule().fill(Color.white.opacity(0.165)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.19), lineWidth: 1))
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("profile-reset")
            Spacer()
            let confirmDisabled = embedded && !profileDirty
            Button {
                if embedded { baselineSnapshot = profileSnapshot }
                // Same as the Windows UI: saving the profile pushes the merged values to the
                // PC's /api/profile so both sides stay in step.
                if let payload = mergedProfilePayload() {
                    Task { await library.pushProfile(payload) }
                }
                dismissDialog()
            } label: {
                Text(embedded ? "Confirm" : "Done")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(confirmDisabled ? Color.white.opacity(0.54) : Color(red: 0.09, green: 0.07, blue: 0.04))
                    .padding(.horizontal, 22).padding(.vertical, 10)
                    .background(Capsule().fill(confirmDisabled ? Color.white.opacity(0.21) : accent))
                    .shadow(color: confirmDisabled ? .clear : accent.opacity(0.3), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(confirmDisabled)
            .accessibilityIdentifier("profile-done")
        }
        .padding(.horizontal, embedded ? 0 : 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    /// Photo avatar as a data URL for the PC profile (max ~280 KB, matching the PC's 400 KB cap).
    private func avatarPayloadValue() -> String? {
        if avatar == "photo" {
            guard let img = profilePhoto(),
                  let d = ImageStore.downsample(img, maxW: 160, maxH: 160).jpegData(compressionQuality: 0.8) else { return nil }
            let s = "data:image/jpeg;base64," + d.base64EncodedString()
            return s.count <= 380_000 ? s : nil
        }
        return ""
    }

    private func personasPayload() -> [[String: Any]] {
        let existing = (library.profile["personas"] as? [[String: Any]]) ?? []
        return personas.map { p in
            let id = p["id"] ?? ""
            var out: [String: Any] = ["id": id, "name": p["name"] ?? "", "pronouns": p["pronouns"] ?? "", "desc": p["desc"] ?? ""]
            var sent = ""
            if p["image"]?.isEmpty == false, let img = personaImage(p),
               let d = ImageStore.downsample(img, maxW: 240, maxH: 240).jpegData(compressionQuality: 0.82) {
                let s = "data:image/jpeg;base64," + d.base64EncodedString()
                if s.count <= 380_000 { sent = s }
            }
            if sent.isEmpty, let ex = existing.first(where: { storyString($0["id"]) == id }), let im = ex["image"] as? String {
                sent = im
            }
            out["image"] = sent
            return out
        }
    }

    /// The last synced PC profile with this screen's edits applied (the PC replaces the whole dict on save).
    private func mergedProfilePayload() -> [String: Any]? {
        var p = library.profile
        guard images.canPaint, !p.isEmpty else { return nil }
        p["name"] = playerName
        p["pronouns"] = pronouns
        if let av = avatarPayloadValue() { p["avatar"] = av }
        p["accent"] = accentHex
        p["theme"] = mood
        p["font"] = fontDesign
        p["textSize"] = textSize == "small" ? "sm" : (textSize == "large" ? "lg" : "md")
        p["boxOpacity"] = min(96, max(35, Int((boxOpacity * 100).rounded())))
        p["typeSpeed"] = textSpeed
        p["inputAssist"] = inputAssist
        p["autoBackgrounds"] = autoBackgrounds
        p["autoAdvancedBg"] = autoAdvancedBg
        p["autoCharacter"] = autoCharacters
        p["showChoices"] = showChoices
        p["quickChoices"] = quickChoices
        p["weatherFx"] = weatherFx
        p["ambientAudio"] = ambientAudio
        p["storyColors"] = storyColors
        p["bgMotion"] = bgMotion
        p["statusFields"] = selectedStatusFields
        p["imageModel"] = ["engine": selEngine == "noobai" ? "noobai" : "anima",
                           "unet": selUnet, "clip": selClip, "vae": selVae]
        if !personas.isEmpty {
            p["personas"] = personasPayload()
            p["activePersona"] = activeID
        }
        return p
    }

    private func resetDefaults() {
        accentHex = "#f0a75a"
        mood = "dusk"
        theme = "glass"
        fontDesign = "bold"
        textSize = "medium"
        fontSize = 16
        boxOpacity = 0.78
        textSpeed = "normal"
        inputAssist = false
        autoBackgrounds = true
        autoAdvancedBg = true
        autoCharacters = true
        showChoices = false
        quickChoices = false
        weatherFx = true
        ambientAudio = false
        AmbientSoundscape.shared.setStoryAmbient(false, weather: "", scene: "", location: "")
        storyColors = true
        bgMotion = true
        statusFieldsRaw = StoryLogic.defaultStatusFields.joined(separator: ",")
        selEngine = "anima"
        selUnet = ""
        selClip = ""
        selVae = ""
        playerName = "Traveler"
        pronouns = ""
        avatar = ""
        charName = playerName
        charPronouns = pronouns
        charDesc = ""
        if let i = personas.firstIndex(where: { $0["id"] == activeID }) {
            personas[i]["name"] = playerName
            personas[i]["pronouns"] = pronouns
            personas[i]["desc"] = ""
            personas[i]["image"] = ""
            savePersonas()
        } else {
            syncActivePersona()
        }
    }
}

// MARK: - Rainbow hue slider (custom accent colour)

struct RainbowSlider: View {
    @Binding var hex: String
    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .pink, .red],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 10)
                let hue = currentHue()
                Circle().fill(Color(hex: hslToHex(hue)))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(.white, lineWidth: 2))
                    .offset(x: max(0, min(w - 22, CGFloat(hue) * w - 11)))
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let p = max(0, min(1, v.location.x / w))
                hex = hslToHex(p * 0.95)
            })
        }
        .frame(height: 24)
    }

    private func currentHue() -> Double {
        let c = UIColor(Color(hex: hex))
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return Double(h)
    }

    /// Same custom-colour formula as the PC: HSL saturation 84%, lightness 65%
    /// (`hslToHex(hue, 84, 65)` in static/app.js), so custom accents stay pastel.
    private func hslToHex(_ h: Double) -> String {
        let hue = ((h.truncatingRemainder(dividingBy: 1)) + 1).truncatingRemainder(dividingBy: 1)
        let s = 0.84, l = 0.65
        let c = (1 - abs(2 * l - 1)) * s
        let hh = hue * 6
        let x = c * (1 - abs(hh.truncatingRemainder(dividingBy: 2) - 1))
        let m = l - c / 2
        let rgb: (Double, Double, Double)
        switch Int(hh) % 6 {
        case 0: rgb = (c, x, 0)
        case 1: rgb = (x, c, 0)
        case 2: rgb = (0, c, x)
        case 3: rgb = (0, x, c)
        case 4: rgb = (x, 0, c)
        default: rgb = (c, 0, x)
        }
        func ch(_ v: Double) -> Int { max(0, min(255, Int((v + m) * 255 + 0.5))) }
        return String(format: "#%02x%02x%02x", ch(rgb.0), ch(rgb.1), ch(rgb.2))
    }
}

/// PC `.modal-backdrop`: the page behind the profile dialog stays visible through a heavy blur +
/// dim. The blur itself is a UIKit `UIVisualEffectView` (fades with `UIView.animate` alpha);
/// `-lantern.uitest` swaps it for solid dark glass so snapshots stay fast and deterministic.
private struct ProfileDialogBackdrop: View {
    var shown: Bool = true
    private var flat: Bool { lanternUITestMode }
    var body: some View {
        ZStack {
            if flat {
                glassDark
            } else {
                BlurBackdrop(shown: shown)
            }
            glassDark.opacity((flat ? 0.72 : 0.24) * (shown ? 1 : 0))
            LinearGradient(colors: [Color.black.opacity(0.05), Color.black.opacity(0.22)],
                           startPoint: .top, endPoint: .bottom)
                .opacity(shown ? 1 : 0)
        }
        .contentShape(Rectangle())
        .onTapGesture { } // swallow taps so the page behind doesn't react
    }
}

/// UIKit blur that can fade smoothly: SwiftUI `.opacity` on a Material (or a group containing
/// one) makes the material drop its backdrop and flash grey, so the alpha is animated in UIKit.
private struct BlurBackdrop: UIViewRepresentable {
    var shown: Bool
    func makeUIView(context: Context) -> UIVisualEffectView {
        let v = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
        v.alpha = 0
        v.isUserInteractionEnabled = false
        return v
    }
    func updateUIView(_ v: UIVisualEffectView, context: Context) {
        let target: CGFloat = shown ? 1 : 0
        guard abs(v.alpha - target) > 0.001 else { return }
        UIView.animate(withDuration: shown ? 0.22 : 0.20, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]) {
            v.alpha = target
        }
    }
}
