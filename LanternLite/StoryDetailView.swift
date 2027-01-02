import SwiftUI
import UIKit

/// What the story details page shows: a starter preset or a saved story (PC `#story-page`).
struct StoryDetailTarget: Identifiable {
    let id: String
    let preset: [String: Any]?
    let storyID: String?

    static func preset(_ p: [String: Any]) -> StoryDetailTarget {
        StoryDetailTarget(id: "preset-" + storyString(p["id"]), preset: p, storyID: nil)
    }
    static func story(_ id: String) -> StoryDetailTarget {
        StoryDetailTarget(id: "story-" + id, preset: nil, storyID: id)
    }
}

/// Visual port of the PC story details page (`#story-page` / `showStoryPage` in app.js):
/// hero with cover + kicker/title/description/chips, "Characters in this story",
/// "Features" switches, "Description" (premise), "Story progress" stats, and the
/// Back / Begin story → (or Continue story →) footer.
struct StoryDetailView: View {
    @ObservedObject var library: LibraryStore
    let runner: LlamaRunner
    @ObservedObject private var images = ImageStore.shared
    let target: StoryDetailTarget
    let onStart: ([String: Any]) -> Void
    /// Closes the page (LibraryView animates the overlay out).
    let onClose: () -> Void

    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.autoAdvancedBg") private var autoAdvancedBg = true
    @AppStorage("lantern.playerName") private var profileName = "Traveler"
    @AppStorage("lantern.pronouns") private var profilePronouns = ""
    @AppStorage("lantern.avatar") private var profileAvatar = ""
    @AppStorage("lantern.avatarFile") private var profileAvatarFile = "avatar.jpg"

    @State private var story: [String: Any] = [:]
    @State private var loaded = false
    @State private var faceURLs: [String: String] = [:]
    @State private var selectedMood = ""
    @State private var faceBusy = false
    @State private var showEdit = false
    @State private var showStudioEdit = false
    @State private var showDelete = false
    @State private var editTitle = ""
    @State private var editDesc = ""
    @State private var starting = false

    private let moodOrder = ["calm", "happy", "angry", "surprised", "sad"]

    // MARK: Derived content

    private var isPreset: Bool { target.preset != nil }
    private var preset: [String: Any] { target.preset ?? [:] }

    private var title: String {
        if isPreset { return storyString(preset["title"]) }
        let t = storyString(story["title"])
        return t.isEmpty ? "Untitled" : t
    }
    private var desc: String {
        if isPreset {
            let tag = storyString(preset["tagline"])
            return tag.isEmpty ? storyString(preset["premise"]) : tag
        }
        let d = storyString(story["description"])
        return d.isEmpty ? storyString(story["premise"]) : d
    }
    private var accent: Color {
        let hex = isPreset ? storyString(preset["accent"]) : storyString(story["accent"])
        return hex.isEmpty ? lanternAccent : Color(hex: hex)
    }
    private var palette: [String] {
        (isPreset ? preset["palette"] as? [String] : story["palette"] as? [String]) ?? []
    }
    private var turns: [[String: Any]] { (story["turns"] as? [[String: Any]]) ?? [] }
    private var lastTurn: [String: Any]? { turns.last }
    private var kicker: String {
        if isPreset { return "Starter story" }
        return storyString(story["preset_id"]) == "custom" ? "Your story" : "Saved story"
    }
    private var presetID: String { storyString(preset["id"]) }

    private var styleLabel: String {
        let styles = library.artStyles
        if isPreset {
            let prompt = storyString(preset["art_style"])
            if let hit = styles.first(where: { storyString($0["prompt"]) == prompt }), !storyString(hit["label"]).isEmpty {
                return storyString(hit["label"])
            }
            return "Story-specific style"
        }
        let sid = storyString(story["art_style_id"])
        if !sid.isEmpty, let hit = styles.first(where: { storyString($0["id"]) == sid }), !storyString(hit["label"]).isEmpty {
            return storyString(hit["label"])
        }
        let pid = storyString(story["preset_id"])
        if !pid.isEmpty && pid != "custom" { return "Story-specific style" }
        return "Custom style"
    }

    private var themName: String {
        if isPreset {
            let n = storyString((preset["character"] as? [String: Any])?["name"])
            return n.isEmpty ? "The Stranger" : n
        }
        let n = storyString(story["character_name"])
        return n.isEmpty ? "The Stranger" : n
    }
    private var themRole: String {
        if isPreset {
            let r = storyString((preset["character"] as? [String: Any])?["role"])
            return r.isEmpty ? "a mysterious stranger" : r
        }
        let r = storyString(story["character_role"])
        return r.isEmpty ? "a mysterious stranger" : r
    }
    private var youName: String {
        if isPreset {
            let n = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
            return n.isEmpty ? "Traveler" : n
        }
        let n = storyString(story["player_name"])
        if !n.isEmpty { return n }
        let p = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? "Traveler" : p
    }
    private var youPronouns: String { isPreset ? profilePronouns : storyString(story["player_pronouns"]) }
    private var youRole: String { isPreset ? storyString(preset["player_role"]) : storyString(story["player_role"]) }
    private var youLine: String {
        let parts = [youPronouns, youRole].filter { !$0.isEmpty }
        let s = parts.joined(separator: " \u{2014} ")
        return s.isEmpty ? "A traveler who just arrived." : s
    }

    private var currentFaceRef: String {
        if let r = faceURLs[selectedMood], !r.isEmpty { return r }
        if let r = faceURLs["calm"], !r.isEmpty { return r }
        return faceURLs.values.sorted().first ?? ""
    }

    private var heroImage: UIImage? {
        if isPreset {
            if let path = library.coverFile(presetID)?.path, let img = ImageStore.decodedImage(path: path, maxPixel: 760) { return img }
            return nil
        }
        let cover = storyString(story["cover_image"])
        if !cover.isEmpty, let img = ImageStore.uiImage(ref: cover, maxPixel: 760) { return img }
        let bg = storyString(story["background_image"])
        if !bg.isEmpty, let img = ImageStore.uiImage(ref: bg, maxPixel: 760) { return img }
        let pid = storyString(story["preset_id"])
        if !pid.isEmpty, pid != "custom", let path = library.coverFile(pid)?.path, let img = ImageStore.decodedImage(path: path, maxPixel: 760) {
            return img
        }
        return nil
    }

    private var sceneCount: Int {
        var tags = Set<String>()
        for t in turns {
            let tag = storyString(t["scene_tag"]).isEmpty ? storyString(t["scene_name"]) : storyString(t["scene_tag"])
            if !tag.isEmpty { tags.insert(tag.lowercased()) }
        }
        return tags.count
    }
    private var lastPlayedText: String {
        if isPreset { return "New" }
        let ts = StoryLogic.intVal(story["updated"]) ?? 0
        guard ts > 0 else { return "\u{2014}" }
        let df = DateFormatter()
        df.dateStyle = .medium
        df.timeStyle = .none
        return df.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
    }
    private var progressNote: String {
        if isPreset {
            return "Your opening beat will be written by the local model, then this page tracks every message you send."
        }
        let n = turns.count
        let countText = "\(n) message\(n == 1 ? "" : "s") sent so far"
        let scene = storyString(lastTurn?["scene_name"])
        if !scene.isEmpty {
            return "Currently at \u{201C}\(scene)\u{201D}. \(countText) \u{2014} pick up right where you left off."
        }
        return countText + "."
    }
    private var footNote: String {
        if isPreset { return "A new story \u{2014} the local model writes the opening beat." }
        let n = turns.count
        let scene = storyString(lastTurn?["scene_name"])
        return "\(n) message\(n == 1 ? "" : "s") \u{2014} picks up at \u{201C}\(scene.isEmpty ? "the opening scene" : scene)\u{201D}"
    }
    private var featureNote: String {
        var parts: [String] = []
        let o = images.imageOptions
        if StoryLogic.boolVal(o["ok"]), let bg = o["background"] as? [String: Any],
           let w = StoryLogic.intVal(bg["width"]), let h = StoryLogic.intVal(bg["height"]) {
            let adv = o["advanced"] as? [String: Any] ?? [:]
            var s = "Scenes \(w)\u{00D7}\(h)"
            if StoryLogic.boolVal(adv["enabled"]), let aw = StoryLogic.intVal(adv["width"]), let ah = StoryLogic.intVal(adv["height"]) {
                s += " \u{00B7} high-detail \(aw)\u{00D7}\(ah)"
            }
            parts.append(s)
        }
        if isPreset {
            parts.append("First background & portrait are painted when you begin")
        } else if let tier = lastTurn?["bg_render"] as? String, !tier.isEmpty {
            parts.append("latest background: \(tier == "advanced" ? "high detail" : "standard")")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    // MARK: Body

    /// Screenshot loop: `-lantern.uitest.detail bottom|mid` scrolls the page without gestures.
    private func uitestScrollDetail(_ proxy: ScrollViewProxy) {
        let spec = uitestArg("lantern.uitest.detail")
        guard !spec.isEmpty else { return }
        let id = spec == "bottom" ? "detail-bottom" : "detail-features"
        for delay in [0.4, 0.9, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withoutAnimation { proxy.scrollTo(id, anchor: spec == "bottom" ? .bottom : .top) }
            }
        }
    }

    var body: some View {
        ZStack {
            LanternBackdrop(mood: "dusk", palette: palette, blobs: true, motion: false)
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            hero.id("detail-top")
                            VStack(alignment: .leading, spacing: 18) {
                                charactersSection
                                featuresSection.id("detail-features")
                                descriptionSection
                                progressSection.id("detail-bottom")
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 16)
                            .padding(.bottom, 22)
                            .dismissKeyboardOnTap()
                        }
                    }
                    .scrollDismissesKeyboard(.immediately)
                    .onAppear { uitestScrollDetail(proxy) }
                }
                footer
            }
            // PC phone story page: full-height frosted card inset 10 pt with 30 pt corners.
            // Static dark glass (no live material): the page's own backdrop is static, so a blur
            // only re-sampled this card while the overlay faded in -> colors shifted at the end
            // of the animation and a bright rim showed during the fade.
            .background(
                ZStack {
                    Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 28.0 / 255.0).opacity(0.94)
                    LinearGradient(colors: [Color.white.opacity(0.05), Color.clear],
                                   startPoint: .top, endPoint: .center)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            .shadow(color: .black.opacity(0.55), radius: 28, x: 0, y: 16)
            .padding(.horizontal, 10)
            .padding(.top, 6)
            .padding(.bottom, 8)
        }
        .preferredColorScheme(.dark)
        .lanternSwipe(onBack: { onClose() }, onForward: { if !starting && (isPreset || !story.isEmpty) { begin() } })
        .onAppear(perform: onLoaded)
        .confirmationDialog("Delete \u{201C}\(title)\u{201D} from this phone?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete story", role: .destructive) {
                if let sid = target.storyID { library.deleteStory(id: sid) }
                onClose()
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showEdit) { editSheet }
        .fullScreenCover(isPresented: $showStudioEdit) {
            if let sid = target.storyID,
               let current = library.storyDict(id: sid) ?? (story.isEmpty ? nil : story) {
                NewStoryView(
                    library: library, runner: runner, editingStory: current,
                    onClose: { showStudioEdit = false },
                    onCreated: { _ in },
                    onSaved: { updated in
                        story = updated
                        library.storeStory(updated)
                        Task { _ = await library.pushStoryNow(updated) }
                    })
            }
        }
    }

    private func onLoaded() {
        guard !loaded else { return }
        loaded = true
        if let sid = target.storyID, let d = library.storyDict(id: sid) { story = d }
        setupFace()
    }

    // MARK: Hero

    private var hero: some View {
        ZStack(alignment: .topLeading) {
            GeometryReader { geo in
                heroBackground
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            }
            LinearGradient(colors: [Color.black.opacity(0.38), Color.black.opacity(0.12), Color.black.opacity(0.82)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                heroTopRow
                Spacer(minLength: 110)
                Text(kicker.uppercased())
                    .font(.caption2.weight(.bold)).tracking(1.3).foregroundStyle(accent)
                Text(title)
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                if !desc.isEmpty {
                    Text(desc)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.84))
                        .fixedSize(horizontal: false, vertical: true)
                }
                heroChips
            }
            .padding(16)
        }
        .frame(maxWidth: .infinity, minHeight: 320, alignment: .topLeading)
        .clipped()
    }

    @ViewBuilder
    private var heroBackground: some View {
        if let img = heroImage {
            Image(uiImage: img).resizable().scaledToFill()
        } else {
            let c1 = palette.count > 0 && palette[0].hasPrefix("#") ? Color(hex: palette[0]) : Color(red: 0.11, green: 0.09, blue: 0.24)
            let c2 = palette.count > 1 && palette[1].hasPrefix("#") ? Color(hex: palette[1]) : accent.opacity(0.55)
            LinearGradient(colors: [c1, c2], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    private var heroTopRow: some View {
        HStack(spacing: 8) {
            Button { onClose() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.left").font(.caption.weight(.bold))
                    Text("Back").font(.caption.weight(.semibold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .staticGlassCapsule(tintOpacity: 0.48, border: Color.white.opacity(0.12), shadowOpacity: 0.2, shadowRadius: 10, shadowY: 4)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("detail-back")

            Spacer(minLength: 4)
            if !isPreset {
                // Only stories the player created themselves can be edited; starter stories and
                // their saved runs stay read-only.
                if storyString(story["preset_id"]) == "custom" {
                    Button {
                        editTitle = title
                        editDesc = storyString(story["description"])
                        showEdit = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "pencil").font(.caption2.weight(.bold))
                            Text("Edit details").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .staticGlassCapsule(tintOpacity: 0.48, border: Color.white.opacity(0.12), shadowOpacity: 0.2, shadowRadius: 10, shadowY: 4)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("detail-edit")
                }
                Button {
                    showDelete = true
                } label: {
                    Text("Delete story").font(.caption.weight(.semibold)).foregroundStyle(lanternRed)
                        .padding(.horizontal, 11).padding(.vertical, 7)
                        .staticGlassCapsule(tintOpacity: 0.48, border: lanternRed.opacity(0.35), shadowOpacity: 0.2, shadowRadius: 10, shadowY: 4)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("detail-delete")
            }
        }
    }

    private var heroChips: some View {
        FlowLayout(spacing: 6) {
            chip(isPreset ? "New story \u{2014} not started yet" : "In progress", dot: accent)
            chip(styleLabel)
            if isPreset {
                chip("Local model: Auto")
            } else {
                chip(chatChipText)
                let f = StoryLogic.storyFeatures(story)
                chip("Dice: \(f["dice"] == false ? "off" : "luck checks")", dot: f["dice"] == false ? nil : accent)
                chip("Phone: \(f["phone"] == true ? "on" : "off")", dot: f["phone"] == true ? accent : nil)
                chip("Status: \(f["status"] == true ? "on" : "off")", dot: f["status"] == true ? accent : nil)
            }
        }
        .padding(.top, 2)
    }

    private var chatChipText: String {
        let model = storyString(story["model"])
        if model.isEmpty { return "Chat: Auto" }
        return StoryLogic.boolVal(story["model_auto"]) ? "Chat: Auto (\(model))" : "Chat: \(model)"
    }

    private func chip(_ text: String, dot: Color? = nil) -> some View {
        HStack(spacing: 5) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.88)).lineLimit(1)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .staticGlassCapsule(tintOpacity: 0.38, border: Color.white.opacity(0.12), shadowOpacity: 0.0, shadowRadius: 0, shadowY: 0)
    }

    // MARK: Characters

    private var charactersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Characters in this story")
            themCard
            youCard
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.subheadline.weight(.bold)).foregroundStyle(.white)
    }

    private var themCard: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.32), Color(red: 0.11, green: 0.10, blue: 0.2)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                if let img = ImageStore.uiImage(ref: currentFaceRef, maxPixel: 420) {
                    Image(uiImage: img).resizable().scaledToFill()
                        .frame(width: 88, height: 112)
                        .clipped()
                } else {
                    Text(String(themName.prefix(1)).uppercased())
                        .font(.system(size: 34, weight: .heavy)).foregroundStyle(accent)
                    if faceBusy {
                        VStack {
                            Spacer()
                            HStack(spacing: 5) {
                                ProgressView().controlSize(.mini).tint(.white)
                                Text("Painting\u{2026}").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 4)
                            .background(Capsule().fill(Color.black.opacity(0.55)))
                            .padding(.bottom, 6)
                        }
                    }
                }
            }
            .frame(width: 88, height: 112)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))

            VStack(alignment: .leading, spacing: 3) {
                Text(isPreset ? "You will meet" : "You talk to")
                    .font(.caption2.weight(.bold)).tracking(0.8).foregroundStyle(accent)
                Text(themName).font(.headline.weight(.bold)).foregroundStyle(.white)
                Text(themRole).font(.footnote).foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
                if !isPreset && !faceURLs.isEmpty {
                    moodRow
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBg)
    }

    private var moodRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(moodOrder, id: \.self) { m in
                    let has = faceURLs[m] != nil
                    Button {
                        guard has else { return }
                        selectedMood = m
                        if let url = faceURLs[m], !ImageStore.exists(url) {
                            Task { _ = await images.downloadRef(url) }
                        }
                    } label: {
                        Text(m)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(has ? (selectedMood == m ? .white : .white.opacity(0.78)) : .white.opacity(0.28))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(selectedMood == m && has ? accent.opacity(0.55) : .white.opacity(0.07)))
                            .overlay(Capsule().stroke(selectedMood == m && has ? accent : .white.opacity(0.1), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .disabled(!has)
                }
            }
            .padding(.top, 4)
        }
    }

    private var youCard: some View {
        HStack(alignment: .top, spacing: 12) {
            youAvatar
            VStack(alignment: .leading, spacing: 3) {
                Text("You play").font(.caption2.weight(.bold)).tracking(0.8).foregroundStyle(.white.opacity(0.6))
                Text(youName).font(.headline.weight(.bold)).foregroundStyle(.white)
                Text(youLine).font(.footnote).foregroundStyle(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(panelBg)
    }

    @ViewBuilder
    private var youAvatar: some View {
        if profileAvatar == "photo",
           let img = ImageStore.decodedImage(path: ImageStore.docs.appendingPathComponent("profile/" + profileAvatarFile).path, maxPixel: 160) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 88, height: 112).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.55), accent.opacity(0.22)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Text(youAvatarText).font(.system(size: 34, weight: .bold)).foregroundStyle(.white)
            }
            .frame(width: 88, height: 112)
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 1))
        }
    }

    private var youAvatarText: String {
        let n = youName.trimmingCharacters(in: .whitespacesAndNewlines)
        return n.isEmpty ? "T" : String(n.prefix(1)).uppercased()
    }

    private var panelBg: some View {
        // PC `.sp-section` / `.sp-char`: subtle white inner card on the frosted page.
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(Color.white.opacity(0.045))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }

    // MARK: Features

    private var featuresSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Features")
            featureRow("Background generation", "Paint a new scene backdrop whenever the place or time changes.", isOn: $autoBackgrounds)
            featureRow("Character generation", "Paint full-body expression sprites for the character you meet.", isOn: $autoCharacters)
            featureRow("Auto high-detail scenes", "Grand or complex scenes render at 2304\u{00D7}1296 with a refine pass instead of 1536\u{00D7}864.", isOn: $autoAdvancedBg)
            if !featureNote.isEmpty {
                Text(featureNote).font(.caption2).foregroundStyle(.white.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func featureRow(_ title: String, _ sub: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.92))
                Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.5)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: isOn).labelsHidden().tint(Color(red: 0.2, green: 0.78, blue: 0.35))
        }
        .padding(.horizontal, 11).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(.white.opacity(0.045)))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).stroke(.white.opacity(0.06), lineWidth: 1))
    }

    // MARK: Description

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Description")
            Text(descriptionText)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.04)))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(.white.opacity(0.07), lineWidth: 1))
        }
    }

    private var descriptionText: String {
        let s = isPreset ? storyString(preset["premise"]) : storyString(story["premise"])
        return s.isEmpty ? "No description yet." : s
    }

    // MARK: Progress

    private var progressSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("Story progress")
            HStack(spacing: 8) {
                statTile("\(turns.count)", turns.count == 1 ? "Message" : "Messages")
                statTile("\(sceneCount)", sceneCount == 1 ? "Scene" : "Scenes")
                statTile(lastPlayedText, "Last played")
            }
            Text(progressNote).font(.caption2).foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statTile(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.subheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(.white.opacity(0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.white.opacity(0.08), lineWidth: 1))
    }

    // MARK: Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !isPreset && !story.isEmpty && storyString(story["preset_id"]) == "custom" {
                Button { showStudioEdit = true } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles").font(.caption2.weight(.bold))
                        Text("Edit in Story Studio").font(.caption.weight(.bold))
                    }
                    .foregroundStyle(.white.opacity(0.94))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(accent.opacity(0.26)))
                    .overlay(Capsule().strokeBorder(accent.opacity(0.55), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("detail-studio-edit")
            }
            Text(footNote).font(.caption2).foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button { onClose() } label: {
                    Text("Back").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.72))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Capsule().fill(Color.white.opacity(0.075)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("detail-back-footer")
                Spacer()
                Button { begin() } label: {
                    Text((isPreset && !hasSavedCopy) ? "Begin story \u{2192}" : "Continue story \u{2192}")
                        .font(.footnote.weight(.bold)).foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                        .padding(.horizontal, 20).padding(.vertical, 10)
                        .background(Capsule().fill(accent))
                        .shadow(color: accent.opacity(0.3), radius: 12, x: 0, y: 6)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier((isPreset && !hasSavedCopy) ? "detail-begin" : "detail-continue")
                .disabled(starting || (!isPreset && story.isEmpty))
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10).padding(.bottom, 12)
        // Static footer fill (no live material inside the fading overlay).
        .background(Color(red: 22.0 / 255.0, green: 22.0 / 255.0, blue: 27.0 / 255.0).opacity(0.97))
        .overlay(alignment: .top) {
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
        }
    }

    // MARK: Face loading / painting

    private func setupFace() {
        if isPreset {
            let cached = library.cachedPresetCharacter(presetID: presetID)
            if let url = cached["calm"] ?? cached.values.sorted().first {
                faceURLs = ["calm": url]
                selectedMood = "calm"
                if !ImageStore.exists(url) { Task { _ = await images.downloadRef(url) } }
            } else if images.canPaint {
                // Never painted before: paint this starter story's character now so the face appears
                // here and the first run starts with the sprite ready (PC: ensurePresetCharacter).
                faceBusy = true
                Task {
                    if let u = await images.paintPresetCharacter(presetID: presetID) {
                        faceURLs = ["calm": u]
                        selectedMood = "calm"
                    }
                    faceBusy = false
                }
            }
        } else {
            let raw = (story["character_images"] as? [String: Any]) ?? [:]
            var urls: [String: String] = [:]
            for (k, v) in raw {
                let s = storyString(v)
                if !s.isEmpty { urls[k] = s }
            }
            faceURLs = urls
            let want = storyString(lastTurn?["mood"])
            if urls[want] != nil { selectedMood = want }
            else if urls["calm"] != nil { selectedMood = "calm" }
            else { selectedMood = urls.keys.sorted().first ?? "" }
            for (_, url) in urls where !ImageStore.exists(url) {
                Task { _ = await images.downloadRef(url) }
            }
        }
    }

    // MARK: Actions

    private var hasSavedCopy: Bool {
        isPreset && library.savedStoryID(forPreset: presetID) != nil
    }

    private func begin() {
        guard !starting else { return }
        if isPreset {
            // One saved story per starter: if this starter was already begun, continue that copy
            // instead of creating another saved story with the same title.
            if let sid = library.savedStoryID(forPreset: presetID),
               let d = library.storyDict(id: sid) {
                starting = true
                onStart(d)
                onClose()
                return
            }
            starting = true
            // Windows starter stories ignore profile pronouns (cache key is name + "|").
            let intro = library.introFor(presetID: presetID, playerName: profileName, pronouns: "")
            let imgs = library.cachedPresetCharacter(presetID: presetID)
            guard let s = StoryLogic.makePresetStory(preset: preset, playerName: profileName,
                                                     introTurn: intro?.turn, introBg: intro?.bg ?? "",
                                                     characterImages: imgs, playerPronouns: "") else {
                starting = false
                return
            }
            library.storeStory(s)
            Task { _ = await library.pushStoryNow(s) }
            onStart(s)
            onClose()
        } else {
            guard let sid = target.storyID, let d = library.storyDict(id: sid) ?? (story.isEmpty ? nil : story) else { return }
            starting = true
            onStart(d)
            onClose()
        }
    }

    private func saveEdits() {
        let t = String(StoryLogic.replace(editTitle, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard !t.isEmpty else { return }
        // Start from the newest copy on disk: auto-sync may have pulled newer turns while the sheet was open.
        var updated = (target.storyID.flatMap { library.storyDict(id: $0) }) ?? story
        updated["title"] = t
        updated["description"] = String(StoryLogic.replace(editDesc, pattern: "\\s+", with: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(240))
        updated["updated"] = Int(Date().timeIntervalSince1970)
        story = updated
        library.storeStory(updated)
        library.queueStoryPush(updated)
        showEdit = false
    }

    private var editSheet: some View {
        ZStack {
            GlassSheetBackdrop()
            VStack(alignment: .leading, spacing: 12) {
                Text("Edit details").font(.headline.weight(.bold)).foregroundStyle(.white)
                Text("Story title").font(.caption2).foregroundStyle(.white.opacity(0.6))
                TextField("Title", text: $editTitle)
                    .textInputAutocapitalization(.sentences)
                    .padding(.horizontal, 11).padding(.vertical, 10)
                    .glassField(radius: 12)
                    .foregroundStyle(.white)
                Text("Short description").font(.caption2).foregroundStyle(.white.opacity(0.6))
                TextField("Short description", text: $editDesc, axis: .vertical)
                    .lineLimit(2...4)
                    .padding(.horizontal, 11).padding(.vertical, 10)
                    .glassField(radius: 12)
                    .foregroundStyle(.white)
                HStack(spacing: 10) {
                    Spacer()
                    Button { showEdit = false } label: {
                        Text("Cancel").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.72))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .background(Capsule().fill(Color.white.opacity(0.075)))
                    }
                    .buttonStyle(PressableButtonStyle())
                    Button { saveEdits() } label: {
                        Text("Save changes").font(.caption.weight(.bold)).foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                            .padding(.horizontal, 18).padding(.vertical, 9)
                            .background(Capsule().fill(accent))
                            .shadow(color: accent.opacity(0.28), radius: 10, x: 0, y: 5)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(editTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .dismissKeyboardOnTap()
        }
        .presentationDetents([.medium])
        .glassSheet()
        .preferredColorScheme(.dark)
        .noImplicitAnimations()
    }
}

/// Simple wrapping layout for the hero chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, maxW: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
            maxW = max(maxW, x - spacing)
        }
        return CGSize(width: proposal.width ?? maxW, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > width {
                x = 0
                y += rowH + spacing
                rowH = 0
            }
            s.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing
            rowH = max(rowH, sz.height)
        }
    }
}
