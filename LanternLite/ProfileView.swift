import SwiftUI

/// Visual port of the PC "Your profile" dialog: identity card + 2-column accordion of cards.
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
    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @AppStorage("lantern.pronouns") private var pronouns = ""
    @AppStorage("lantern.avatar") private var avatar = "\u{1F98A}"
    @AppStorage("lantern.textEngine") private var textEngine = "phone"
    @State private var showModelList = false

    @State private var openTile = ""
    @State private var engineMsg = ""
    @State private var showClearConfirm = false

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }
    private let swatches = ["#805bf1", "#f0a75a", "#ff7a9c", "#9fd67a", "#a99bff", "#6fc3ff", "#ffd166"]
    private let avatars = ["\u{1F98A}", "\u{1F431}", "\u{1F9D1}\u{200D}\u{1F3A4}", "\u{1F409}", "\u{1F319}", "\u{2B50}", "\u{1F3EE}", "\u{1F525}", "\u{1F43A}", "\u{1F3AD}", "\u{1F989}", "\u{1F9D9}"]

    private let tiles: [(id: String, title: String, sub: String)] = [
        ("character", "My character", "Your personal roster \u{2014} save several characters, each with pronouns and a portrait"),
        ("ai", "AI Settings", "Model, speed, scenes & characters"),
        ("interface", "Interface", "Colours, mood, fonts, box opacity & live preview"),
        ("image", "Image engine", "ComfyUI diffusion model, text encoder & VAE"),
        ("data", "Data & stats", "Saved stories, cached images & export"),
        ("about", "About & updates", "Version, components & check for updates"),
    ]

    var body: some View {
        ZStack {
            LanternBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    header
                    identityCard
                    tileGrid
                    if !openTile.isEmpty { expandedCard }
                    footer
                }
                .padding(16)
                .padding(.bottom, 30)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack {
            Text("Your profile").font(.title3.weight(.bold)).foregroundStyle(.white)
            Spacer()
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.8))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.white.opacity(0.08)))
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
                Text(displayAvatar)
                    .font(.system(size: 30))
                    .frame(width: 64, height: 64)
                    .background(Circle().fill(accent))
                VStack(alignment: .leading, spacing: 6) {
                    Text("Name stories call you by default")
                        .font(.caption2).foregroundStyle(.white.opacity(0.5))
                    TextField("Your name", text: $playerName)
                        .textInputAutocapitalization(.words)
                        .padding(.horizontal, 11).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                        .foregroundStyle(.white)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Your pronouns")
                        .font(.caption2).foregroundStyle(.white.opacity(0.5))
                    TextField("e.g. he/him", text: $pronouns)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(.horizontal, 11).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                        .foregroundStyle(.white)
                }
                .frame(width: 108)
            }
            Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
            HStack(spacing: 8) {
                Text("PROFILE PICTURE").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
                Spacer()
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(avatars, id: \.self) { a in
                        Button {
                            avatar = a
                        } label: {
                            Text(a).font(.body)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(.white.opacity(0.06)))
                                .overlay(Circle().stroke(avatar == a ? accent : .clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.08), lineWidth: 1))
    }

    private var displayAvatar: String {
        let a = avatar.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? "\u{1F98A}" : a
    }

    // MARK: Tile grid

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
                    .font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(active ? accent.opacity(0.14) : .white.opacity(0.05)))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(active ? accent.opacity(0.45) : .white.opacity(0.08), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: Expanded card content

    @ViewBuilder
    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: 12) {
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
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 18).stroke(accent.opacity(0.3), lineWidth: 1))
    }

    private var characterPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MY CHARACTER").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("Active persona: \(playerName.isEmpty ? "Traveler" : playerName) (\(pronouns.isEmpty ? "no pronouns" : pronouns)), avatar \(displayAvatar). These are sent with new stories as the player name.")
                .font(.footnote).foregroundStyle(.white.opacity(0.75))
            Toggle(isOn: $showChoices) {
                Text("Show multiple-choice buttons").font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
            .tint(accent)
            Text("Full multi-persona roster editing lives on the PC (Profile \u{2192} My character); the phone uses your synced active persona.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var aiPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("AI SETTINGS").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("TEXT ENGINE").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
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
            Text("Same prompts, same story JSON either way.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    // MARK: Phone model manager (9B stays installed; add a smaller 4B for faster on-device beats)

    private var modelManager: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("PHONE MODEL").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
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

    private var interfacePanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("INTERFACE").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("THEME").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            Picker("Theme", selection: $theme) {
                Text("Glass").tag("glass")
                Text("Gray flat").tag("gray")
                Text("Black flat").tag("black")
            }
            .pickerStyle(.segmented)
            Text("ACCENT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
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
            Text("READING FONT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            Picker("Font", selection: $fontDesign) {
                Text("Default").tag("default")
                Text("Serif").tag("serif")
                Text("Rounded").tag("rounded")
            }
            .pickerStyle(.segmented)
            sliderRow("Text size", value: $fontSize, range: 13...21, label: "\(Int(fontSize)) pt")
            sliderRow("Box opacity", value: $boxOpacity, range: 0.35...0.95, label: "\(Int(boxOpacity * 100))%")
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

    private var imagePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("IMAGE ENGINE").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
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
            if onDevice.busy {
                ProgressView(value: onDevice.progress).tint(accent)
            }
            if !onDevice.status.isEmpty {
                Text(onDevice.status).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            if !engineMsg.isEmpty {
                Text(engineMsg).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            Text("Images use your PC's ComfyUI + Anima (same art as the exe) when reachable, then the on-device Core ML Stable Diffusion model (512 px), then a plain backdrop.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private var dataPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DATA & STATS").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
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
            Text("ABOUT & UPDATES").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("Lantern Lite \u{00B7} v0.8 (0.8)").font(.footnote.weight(.semibold)).foregroundStyle(.white)
            Text("100% local AI visual novel on your iPhone \u{2014} no accounts, no ads, no subscriptions. Stories are written by the same GGUF model on-device; painted art comes from your own PC's Lantern + ComfyUI (identical art), or the on-device Core ML fallback.")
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
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .background(Capsule().fill(.white.opacity(0.07)))
                    .overlay(Capsule().stroke(.white.opacity(0.1), lineWidth: 1))
            }
            .buttonStyle(.plain)
            Spacer()
            Button {
                dismiss()
            } label: {
                Text("Done")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22).padding(.vertical, 11)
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
    }
}
