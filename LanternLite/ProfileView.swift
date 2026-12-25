import SwiftUI
import PhotosUI
import UIKit

/// Visual port of the PC "Your profile" dialog: identity card + accordion of cards.
struct ProfileView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var store: ModelStore
    @ObservedObject var runner: LlamaRunner
    @ObservedObject private var images = ImageStore.shared
    @StateObject private var onDevice = OnDeviceImageEngine.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("lantern.theme") private var theme = "glass"
    @AppStorage("lantern.accentHex") private var accentHex = "#805bf1"
    @AppStorage("lantern.fontSize") private var fontSize = 16.0
    @AppStorage("lantern.boxOpacity") private var boxOpacity = 0.72
    @AppStorage("lantern.fontDesign") private var fontDesign = "default"
    @AppStorage("lantern.inputAssist") private var inputAssist = false
    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoAdvancedBg") private var autoAdvancedBg = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.showChoices") private var showChoices = true
    @AppStorage("lantern.storyColors") private var storyColors = true
    @AppStorage("lantern.bgMotion") private var bgMotion = true
    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @AppStorage("lantern.pronouns") private var pronouns = ""
    @AppStorage("lantern.avatar") private var avatar = "\u{1F98A}"
    @AppStorage("lantern.textEngine") private var textEngine = "phone"

    @State private var openTile = ""
    @State private var engineMsg = ""
    @State private var showClearConfirm = false
    @State private var showModelList = false

    // My character (persona roster)
    @State private var personas: [[String: String]] = []
    @State private var activeID = ""
    @State private var charName = ""
    @State private var charPronouns = ""
    @State private var charDesc = ""
    @State private var portraitItem: PhotosPickerItem?
    @State private var profilePhotoItem: PhotosPickerItem?
    @State private var loadedPersonas = false

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }
    private let swatches = ["#805bf1", "#f0a75a", "#ff7a9c", "#9fd67a", "#a99bff", "#6fc3ff", "#ffd166"]
    private let avatars = ["\u{1F98A}", "\u{1F431}", "\u{1F9D1}\u{200D}\u{1F3A4}", "\u{1F409}", "\u{1F319}", "\u{2B50}", "\u{1F3EE}", "\u{1F525}", "\u{1F43A}", "\u{1F3AD}", "\u{1F989}", "\u{1F9D9}"]
    private let pronounOptions = ["", "he/him", "she/her", "they/them", "he/they", "she/they"]

    private let tiles: [(id: String, title: String, sub: String)] = [
        ("character", "My character", "Your personal roster \u{2014} save several characters, each with pronouns and a portrait"),
        ("ai", "AI Settings", "Model, speed, scenes & characters"),
        ("interface", "Interface", "Colours, mood, fonts, box opacity & live preview"),
        ("image", "Image engine", "ComfyUI diffusion model, text encoder & VAE"),
        ("data", "Data & stats", "Saved stories, cached images & export"),
        ("about", "About & updates", "Version, components & check for updates"),
    ]

    private static var profileDir: URL {
        let d = ImageStore.docs.appendingPathComponent("profile", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    var body: some View {
        ZStack {
            LanternBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    identityCard
                    if !openTile.isEmpty { expandedCard }
                    tileGrid
                    footer
                }
                .padding(16)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { loadPersonas() }
        .onChange(of: portraitItem) { _, item in loadPortrait(item) }
        .onChange(of: profilePhotoItem) { _, item in loadProfilePhoto(item) }
    }

    private var header: some View {
        HStack {
            Text("Your profile").font(.title3.weight(.bold)).foregroundStyle(.white)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.white.opacity(0.09)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close profile")
        }
        .padding(.top, 6)
    }

    // MARK: Identity

    private var identityCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                avatarCircle(size: 64, fontSize: 30)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name stories call you by default")
                        .font(.caption2).foregroundStyle(.white.opacity(0.55))
                    TextField("Your name", text: $playerName)
                        .textInputAutocapitalization(.words)
                        .padding(.horizontal, 12).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(accent.opacity(0.75), lineWidth: 1.5))
                        .foregroundStyle(.white)
                        .onChange(of: playerName) { _, v in syncActivePersona() }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your pronouns").font(.caption2).foregroundStyle(.white.opacity(0.55))
                    Menu {
                        ForEach(pronounOptions, id: \.self) { p in
                            Button(p.isEmpty ? "None" : p) { pronouns = p; syncActivePersona() }
                        }
                    } label: {
                        HStack {
                            Text(pronouns.isEmpty ? "Pronouns" : pronouns).font(.footnote).foregroundStyle(.white)
                            Spacer()
                            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.6))
                        }
                        .padding(.horizontal, 11).padding(.vertical, 11)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.1), lineWidth: 1))
                    }
                }
                .frame(width: 120)
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            Text("PROFILE PICTURE").font(.caption2.weight(.semibold)).tracking(1.0).foregroundStyle(.white.opacity(0.5))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(avatars, id: \.self) { a in
                        Button {
                            avatar = a
                        } label: {
                            Text(a).font(.body)
                                .frame(width: 36, height: 36)
                                .background(Circle().fill(.white.opacity(0.07)))
                                .overlay(Circle().stroke(avatar == a ? accent : .clear, lineWidth: 2.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $profilePhotoItem, matching: .images) {
                    Text("Upload photo\u{2026}").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
                Button {
                    let initial = playerName.trimmingCharacters(in: .whitespaces)
                    avatar = initial.isEmpty ? "T" : String(initial.prefix(1)).uppercased()
                } label: {
                    Text("Use initial").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(.white.opacity(0.08)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.09), lineWidth: 1))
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
                    LinearGradient(colors: [accent, accent.opacity(0.6)], startPoint: .topLeading, endPoint: .bottomTrailing)))
        }
    }

    private var displayAvatar: String {
        let a = avatar.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty || a == "photo" ? "D" : a
    }

    private func profilePhoto() -> UIImage? {
        UIImage(contentsOfFile: Self.profileDir.appendingPathComponent("avatar.jpg").path)
    }

    private func loadProfilePhoto(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            defer { profilePhotoItem = nil }
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let small = ImageStore.downsample(img, maxW: 320, maxH: 320)
                if let d = small.jpegData(compressionQuality: 0.85) {
                    try? d.write(to: Self.profileDir.appendingPathComponent("avatar.jpg"), options: .atomic)
                    avatar = "photo"
                }
            }
        }
    }

    // MARK: Tiles

    private var tileGrid: some View {
        let cols = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]
        return LazyVGrid(columns: cols, spacing: 10) {
            ForEach(Array(tiles.enumerated()), id: \.offset) { item in
                tileButton(id: item.element.id, title: item.element.title, sub: item.element.sub)
            }
        }
    }

    private func tileButton(id: String, title: String, sub: String) -> some View {
        let active = openTile == id
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                openTile = active ? "" : id
            }
        } label: {
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.5)).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: active ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(accent.opacity(active ? 1 : 0.55))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14).fill(active ? accent.opacity(0.14) : .white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(active ? accent.opacity(0.5) : .white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(openTitle).font(.headline.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { openTile = "" }
                } label: {
                    Image(systemName: "chevron.up").font(.footnote.weight(.semibold)).foregroundStyle(accent)
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
            }
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1)
            switch openTile {
            case "character": characterPanel
            case "ai": aiPanel
            case "interface": interfacePanel
            case "image": imagePanel
            case "data": dataPanel
            default: aboutPanel
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.1), lineWidth: 1))
    }

    private var openTitle: String {
        (tiles.first { $0.id == openTile })?.title ?? ""
    }

    // MARK: My character (matches PC: roster chips, portrait tile, name/pronouns, description)

    private func loadPersonas() {
        guard !loadedPersonas else { return }
        loadedPersonas = true
        if let data = UserDefaults.standard.data(forKey: "lantern.personas"),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]], !arr.isEmpty {
            personas = arr
            activeID = UserDefaults.standard.string(forKey: "lantern.activePersona") ?? arr[0]["id"] ?? ""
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
        activeID = id
        loadActivePersona()
        playerName = charName
        pronouns = charPronouns
        savePersonas()
    }

    private func addPersona() {
        let id = "p" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased().prefix(10))
        personas.append(["id": id, "name": "New character", "pronouns": "", "desc": "", "image": ""])
        selectPersona(id)
    }

    private func deletePersona(_ id: String) {
        guard personas.count > 1 else { return }
        personas.removeAll { $0["id"] == id }
        if activeID == id { activeID = personas[0]["id"] ?? "" }
        loadActivePersona()
        playerName = charName
        pronouns = charPronouns
        savePersonas()
        _ = id
    }

    private func personaImage(_ p: [String: String]) -> UIImage? {
        guard let f = p["image"], !f.isEmpty else { return nil }
        return UIImage(contentsOfFile: Self.profileDir.appendingPathComponent(f).path)
    }

    private func loadPortrait(_ item: PhotosPickerItem?) {
        guard let item else { return }
        Task {
            defer { portraitItem = nil }
            if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                let small = ImageStore.downsample(img, maxW: 320, maxH: 320)
                let fname = activeID + ".jpg"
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
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(personas, id: \.self) { p in
                        let pid = p["id"] ?? ""
                        let active = pid == activeID
                        Button {
                            selectPersona(pid)
                        } label: {
                            HStack(spacing: 6) {
                                Text(String((p["name"] ?? "?").prefix(1)).uppercased())
                                    .font(.caption.weight(.bold)).foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(Circle().fill(active ? accent : .white.opacity(0.25)))
                                Text(p["name"] ?? "").font(.footnote.weight(.semibold))
                                    .foregroundStyle(active ? accent : .white.opacity(0.85)).lineLimit(1)
                                if active && personas.count > 1 {
                                    Button {
                                        deletePersona(pid)
                                    } label: {
                                        Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                                            .foregroundStyle(accent)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Capsule().fill(active ? accent.opacity(0.18) : .white.opacity(0.05)))
                            .overlay(Capsule().stroke(active ? accent : .white.opacity(0.12), lineWidth: active ? 1.5 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 4)
                }
            }
            HStack {
                Spacer()
                Button {
                    addPersona()
                } label: {
                    Text("+ New character").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(Capsule().fill(.white.opacity(0.08)))
                        .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12)
                            .fill(LinearGradient(colors: [accent.opacity(0.35), Color(red: 0.2, green: 0.15, blue: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        if let p = personas.first(where: { $0["id"] == activeID }), let img = personaImage(p) {
                            Image(uiImage: img).resizable().scaledToFill()
                                .frame(width: 96, height: 120).clipShape(RoundedRectangle(cornerRadius: 12))
                        } else {
                            Text(charName.isEmpty ? "?" : String(charName.prefix(1)).uppercased())
                                .font(.system(size: 40, weight: .bold)).foregroundStyle(accent)
                        }
                    }
                    .frame(width: 96, height: 120)
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(0.14), lineWidth: 1))
                    PhotosPicker(selection: $portraitItem, matching: .images) {
                        Text("Upload image\u{2026}").font(.caption.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Capsule().fill(.white.opacity(0.08)))
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("Character name").font(.caption).foregroundStyle(.white.opacity(0.55))
                                Spacer()
                                Text("\(charName.count)/100").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.4))
                            }
                            TextField("Character name", text: $charName)
                                .textInputAutocapitalization(.words)
                                .padding(.horizontal, 11).padding(.vertical, 10)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
                                .foregroundStyle(.white)
                                .onChange(of: charName) { _, v in
                                    if v.count > 100 { charName = String(v.prefix(100)) }
                                    updateActivePersona()
                                }
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Pronouns").font(.caption).foregroundStyle(.white.opacity(0.55))
                            Menu {
                                ForEach(pronounOptions, id: \.self) { p in
                                    Button(p.isEmpty ? "None" : p) { charPronouns = p; updateActivePersona() }
                                }
                            } label: {
                                HStack {
                                    Text(charPronouns.isEmpty ? "Pronouns" : charPronouns).font(.footnote).foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.6))
                                }
                                .padding(.horizontal, 11).padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.1), lineWidth: 1))
                            }
                        }
                        .frame(width: 104)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Character description").font(.caption).foregroundStyle(.white.opacity(0.55))
                            Spacer()
                            Text("\(charDesc.count)/2000").font(.caption2.monospacedDigit()).foregroundStyle(.white.opacity(0.4))
                        }
                        TextField("Who are you? Background, personality, appearance, what you're carrying, what you want\u{2026}",
                                  text: $charDesc, axis: .vertical)
                            .lineLimit(4...6)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.07)))
                            .foregroundStyle(.white)
                            .onChange(of: charDesc) { _, v in
                                if v.count > 2000 { charDesc = String(v.prefix(2000)) }
                                updateActivePersona()
                            }
                    }
                }
            }
            Text("The selected character is used for \u{201C}You play\u{201D} when you create your own story.")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
        }
    }

    // MARK: AI settings

    private var aiPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("TEXT ENGINE").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            Picker("Text engine", selection: $textEngine) {
                Text("On this phone").tag("phone")
                Text("PC over Wi-Fi").tag("pc")
            }
            .pickerStyle(.segmented)
            Text(textEngine == "pc"
                 ? "Uses your PC's qwen35rp:q4 over Wi-Fi (8\u{2013}22 s a beat). If the PC is off or not synced, it falls back to the model on this phone."
                 : "Runs the GGUF model on this phone. Slow on the 9B; pick a smaller model below or switch to PC over Wi-Fi.")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
            if textEngine == "pc" && !images.canPaint {
                Text("Sync from your PC first so the phone knows its address + session.")
                    .font(.caption).foregroundStyle(.orange.opacity(0.9))
            }
            modelManager
            Divider().background(.white.opacity(0.08))
            Toggle(isOn: $inputAssist) {
                Text("AI input assist (model rephrases your typed line)").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Toggle(isOn: $autoBackgrounds) {
                Text("Paint scene backgrounds").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Toggle(isOn: $autoAdvancedBg) {
                Text("Auto high-detail backgrounds (PC)").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Toggle(isOn: $autoCharacters) {
                Text("Show full-body character sprites").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Toggle(isOn: $showChoices) {
                Text("Multiple-choice buttons").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Text("Same prompts, same story JSON either way.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var modelManager: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PHONE MODEL").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Button {
                    showModelList.toggle()
                    if showModelList && store.models.isEmpty { Task { await store.fetchModels() } }
                } label: {
                    Text(showModelList ? "Hide models" : "Get models from PC").font(.caption.weight(.semibold)).foregroundStyle(accent)
                }
                .buttonStyle(.plain)
            }
            ForEach(Array(store.downloadedModels().enumerated()), id: \.offset) { item in
                downloadedRow(name: item.element.name, size: item.element.size)
            }
            if let err = store.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
            }
            if store.busy {
                if let p = store.progress { ProgressView(value: p).tint(accent) }
                Text(store.status).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            if showModelList {
                if store.models.isEmpty && !store.busy {
                    Text("Asking your PC which models it has\u{2026}").font(.caption).foregroundStyle(.white.opacity(0.5))
                }
                ForEach(Array(store.models.enumerated()), id: \.offset) { item in
                    remoteRow(item.element)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.04)))
    }

    private func sizeText(_ bytes: Int64) -> String {
        String(format: "%.1f GB", Double(bytes) / 1_000_000_000.0)
    }

    private func downloadedRow(name: String, size: Int64) -> some View {
        let active = store.currentFile == name
        return HStack(spacing: 8) {
            Image(systemName: active ? "checkmark.circle.fill" : "circle")
                .font(.footnote).foregroundStyle(active ? Color.green : .white.opacity(0.45))
            VStack(alignment: .leading, spacing: 1) {
                Text(shortName(name)).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(sizeText(size) + (active ? " \u{00B7} in use" : " \u{00B7} tap to use")).font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(active ? accent.opacity(0.16) : .white.opacity(0.03)))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !active, !store.busy else { return }
            store.useModel(file: name)
            runner.loaded = false
            if let url = store.modelURL { runner.load(path: url.path) }
        }
    }

    private func remoteRow(_ m: [String: Any]) -> some View {
        let model = storyString(m["model"])
        let size = Int64(StoryLogic.intVal(m["size"]) ?? 0)
        let defaultOne = StoryLogic.boolVal(m["default"])
        let guess: String = defaultOne ? "qwen35rp-q4.gguf"
            : (model.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".gguf")
        let downloaded = store.downloadedModels().contains { $0.name == guess }
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(defaultOne ? "9B \u{00B7} qwen35rp:q4 (quality, slow)" : shortName(model))
                    .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(size > 0 ? sizeText(size) + (defaultOne ? " \u{00B7} already on phone" : "") : "size unknown")
                    .font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            Spacer(minLength: 0)
            Button {
                Task {
                    await store.downloadModel(model)
                    if let url = store.modelURL {
                        runner.loaded = false
                        runner.load(path: url.path)
                    }
                }
            } label: {
                Text(downloaded ? "Re-download" : "Download")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(0.22)))
                    .foregroundStyle(accent)
            }
            .buttonStyle(.plain)
            .disabled(store.busy)
        }
        .padding(.vertical, 4).padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(.white.opacity(0.03)))
    }

    private func shortName(_ n: String) -> String {
        let low = n.lowercased()
        if low.contains("uncensored-aggressive") && low.contains("4b") { return "Qwen3.5 4B RP (fast, smaller)" }
        if low.contains("qwen35rp") { return "qwen35rp 9B (quality)" }
        if low.contains("aetherweave") { return "Aetherweave 9B" }
        return n.replacingOccurrences(of: ".gguf", with: "")
    }

    // MARK: Interface

    private var interfacePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("THEME").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            Picker("Theme", selection: $theme) {
                Text("Glass").tag("glass")
                Text("Gray flat").tag("gray")
                Text("Black flat").tag("black")
            }
            .pickerStyle(.segmented)
            Text("ACCENT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(swatches, id: \.self) { hex in
                        Button {
                            accentHex = hex
                        } label: {
                            Circle().fill(Color(hex: hex))
                                .frame(width: 28, height: 28)
                                .overlay(Circle().stroke(.white.opacity(accentHex == hex ? 0.95 : 0.15), lineWidth: accentHex == hex ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Text("READING FONT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            Picker("Font", selection: $fontDesign) {
                Text("Default").tag("default")
                Text("Serif").tag("serif")
                Text("Rounded").tag("rounded")
            }
            .pickerStyle(.segmented)
            sliderRow("Text size", value: $fontSize, range: 13...21, label: "\(Int(fontSize)) pt")
            sliderRow("Box opacity", value: $boxOpacity, range: 0.35...0.95, label: "\(Int(boxOpacity * 100))%")
            Toggle(isOn: $storyColors) {
                Text("Stories recolour the UI with their accent").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Toggle(isOn: $bgMotion) {
                Text("Subtle background motion").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }.tint(accent)
            Text("Preview: the rain drums on the tavern roof while Maren slides a chipped cup across the bar.")
                .font(previewFont)
                .foregroundStyle(.white)
                .lineSpacing(4)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(boxOpacity * (theme == "gray" ? 0.35 : 0.12))))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(accent.opacity(0.35), lineWidth: 1))
        }
    }

    private var previewFont: Font {
        let size = CGFloat(fontSize)
        switch fontDesign {
        case "serif": return .system(size: size, design: .serif)
        case "rounded": return .system(size: size, design: .rounded)
        default: return .system(size: size)
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.footnote).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(label).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            }
            Slider(value: value, in: range).tint(accent)
        }
    }

    // MARK: Image engine / Data / About

    private var imagePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(images.canPaint ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(images.canPaint ? "PC painting ready (\(images.base))" : "PC painting: sync from your PC first")
                    .font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            HStack(spacing: 8) {
                Circle().fill(onDevice.isInstalled ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(onDevice.isInstalled ? "On-device Core ML image model installed" : "On-device image model: not installed")
                    .font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            Button {
                Task { engineMsg = await onDevice.downloadFromPC() }
            } label: {
                HStack {
                    if onDevice.busy { ProgressView().tint(.white) }
                    Text(onDevice.busy ? "Downloading…" : "Download image model from PC").font(.footnote.weight(.semibold))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
            .disabled(onDevice.busy || !images.canPaint)
            if onDevice.busy { ProgressView(value: onDevice.progress).tint(accent) }
            if !onDevice.status.isEmpty { Text(onDevice.status).font(.caption).foregroundStyle(.white.opacity(0.55)) }
            if !engineMsg.isEmpty { Text(engineMsg).font(.caption).foregroundStyle(.white.opacity(0.55)) }
            Text("Images use your PC's ComfyUI + Anima (same art as the exe) when reachable, then the on-device Core ML Stable Diffusion model (512 px), then a plain backdrop.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var dataPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(library.stories.count) stories on this phone \u{00B7} \(library.presets.count) starter presets \u{00B7} \(library.coverURLs.count) covers cached")
                .font(.footnote).foregroundStyle(.white.opacity(0.8))
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Text("Clear cached images").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Color.red.opacity(0.15)))
                    .foregroundStyle(lanternRed)
            }
            .buttonStyle(.plain)
            .confirmationDialog("Delete cached background/character images on the phone?", isPresented: $showClearConfirm) {
                Button("Clear images", role: .destructive) { clearMediaCache() }
                Button("Cancel", role: .cancel) {}
            }
            Text("Export a story as JSON from its share button in the library; import JSON from PC or Files. Cached images live in Documents/media.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func clearMediaCache() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: ImageStore.mediaDir, includingPropertiesForKeys: nil) {
            for u in items {
                let name = u.lastPathComponent
                if name == "covers" || name == "characters" { continue }
                try? fm.removeItem(at: u)
            }
        }
        images.version += 1
    }

    private var aboutPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lantern Lite \u{00B7} v0.9 (10)").font(.footnote.weight(.semibold)).foregroundStyle(.white)
            Text("100% local AI visual novel on your iPhone \u{2014} no accounts, no ads, no subscriptions. Stories are written by the same GGUF model on-device (or your PC's model over Wi-Fi); painted art comes from your own PC's Lantern + ComfyUI (identical art), or the on-device Core ML fallback.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
            Text("Profile, accent, fonts and story files are synced from the PC; updates are installed by sideloading the new LanternLite.ipa (stories stay).")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack {
            Button {
                resetDefaults()
            } label: {
                Text("Reset to defaults")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Capsule().fill(.white.opacity(0.08)))
                    .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24).padding(.vertical, 11)
                    .background(Capsule().fill(accent))
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 4)
    }

    private func resetDefaults() {
        theme = "glass"
        accentHex = "#805bf1"
        fontDesign = "default"
        fontSize = 16
        boxOpacity = 0.72
        inputAssist = false
        autoBackgrounds = true
        autoAdvancedBg = true
        autoCharacters = true
        showChoices = true
        storyColors = true
        bgMotion = true
        textEngine = "phone"
    }
}
