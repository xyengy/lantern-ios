import SwiftUI
import UIKit

private extension Array {
    subscript(intro i: Int) -> Element? { i >= 0 && i < count ? self[i] : nil }
}

private struct IntroImagePick: Identifiable {
    let card: Int
    var id: Int { card }
}

private func introBackground() -> some View {
    LinearGradient(colors: [Color(red: 0.075, green: 0.075, blue: 0.105), Color(red: 0.045, green: 0.045, blue: 0.065)],
                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
}

// MARK: - Intro data helpers (characters, personas, backgrounds)

struct StudioIntroResolvedChar {
    let name: String
    let primaryRef: String
    let uiImage: UIImage?
    let expressions: [String: String]
    let isPersona: Bool
}

@MainActor
enum StudioIntroData {
    static func personas() -> [[String: String]] {
        let ud = UserDefaults.standard
        var stored: [[String: String]] = []
        if let data = ud.data(forKey: "lantern.personas"),
           let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            stored = arr
        } else if let s = ud.string(forKey: "lantern.personas"), let data = s.data(using: .utf8),
                  let arr = try? JSONSerialization.jsonObject(with: data) as? [[String: String]] {
            stored = arr
        } else if let arr = ud.array(forKey: "lantern.personas") as? [[String: String]] {
            stored = arr
        }
        return stored.filter { !(($0["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)).isEmpty }
    }

    static func activePersona() -> [String: String]? {
        let list = personas()
        let active = UserDefaults.standard.string(forKey: "lantern.activePersona") ?? ""
        return list.first(where: { $0["id"] == active }) ?? list.first
    }

    static func personaImage(_ p: [String: String]) -> UIImage? {
        guard let f = p["image"], !f.isEmpty else { return nil }
        let url = ImageStore.docs.appendingPathComponent("profile", isDirectory: true).appendingPathComponent(f)
        return ImageStore.decodedImage(path: url.path, maxPixel: 680)
    }

    static func charPos(_ studio: StudioController) -> Int {
        guard let e = studio.introEditor else { return 0 }
        return max(0, min(e.turns.count, e.charPos))
    }

    static func beatAfterChar(_ studio: StudioController, _ index: Int) -> Bool {
        index >= charPos(studio)
    }

    static func speakerValue(_ studio: StudioController, _ index: Int) -> String {
        guard let e = studio.introEditor, let raw = e.speakers[intro: index] else { return "narrator" }
        if raw == "playable" { return beatAfterChar(studio, index) ? "playable" : "narrator" }
        if raw.hasPrefix("character:characters:") { return raw }
        return "narrator"
    }

    static func playableCharacter(_ studio: StudioController) -> StudioIntroResolvedChar? {
        if let p = studio.draft.playerCharacters.first {
            return StudioIntroResolvedChar(name: p.name.isEmpty ? "Playable" : p.name,
                                           primaryRef: p.primaryImage, uiImage: nil,
                                           expressions: p.expressions, isPersona: false)
        }
        if let persona = activePersona() {
            let name = (persona["name"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return StudioIntroResolvedChar(name: name.isEmpty ? "Your character" : name,
                                           primaryRef: "", uiImage: personaImage(persona),
                                           expressions: [:], isPersona: true)
        }
        return nil
    }

    static func resolvedCharacter(_ studio: StudioController, _ index: Int) -> StudioIntroResolvedChar? {
        let sv = speakerValue(studio, index)
        if sv == "playable" { return playableCharacter(studio) }
        let prefix = "character:characters:"
        if sv.hasPrefix(prefix) {
            let key = String(sv.dropFirst(prefix.count))
            if let c = studio.draft.characters.first(where: { $0.id == key })
                ?? studio.draft.characters.first(where: { $0.name == key }) {
                return StudioIntroResolvedChar(name: c.name.isEmpty ? "Untitled" : c.name,
                                               primaryRef: c.primaryImage, uiImage: nil,
                                               expressions: c.expressions, isPersona: false)
            }
        }
        return nil
    }

    static func image(for c: StudioIntroResolvedChar, expr: String, maxPixel: CGFloat) -> UIImage? {
        if let img = c.uiImage { return img }
        let exRef = (expr != "default" && !expr.isEmpty) ? (c.expressions[expr] ?? "") : ""
        let ref = !exRef.isEmpty ? exRef : c.primaryRef
        if ref.isEmpty { return nil }
        return ImageStore.uiImage(ref: ref, maxPixel: maxPixel)
    }

    static func bgIndex(_ studio: StudioController, _ index: Int) -> Int {
        guard let e = studio.introEditor, let n = e.bgs[intro: index] else { return -1 }
        return n >= 0 && n < studio.draft.backgrounds.count ? n : -1
    }

    static func background(_ studio: StudioController, _ index: Int) -> StudioBackground? {
        let n = bgIndex(studio, index)
        return n >= 0 && n < studio.draft.backgrounds.count ? studio.draft.backgrounds[n] : nil
    }

    static func speakerLabel(_ studio: StudioController, _ index: Int) -> String {
        let sv = speakerValue(studio, index)
        if sv == "playable" { return "Playable character" }
        if sv.hasPrefix("character:characters:") {
            return resolvedCharacter(studio, index)?.name ?? "Character"
        }
        return "Narrator"
    }
}

// MARK: - Create intro workspace

struct StudioIntroEditorView: View {
    @ObservedObject var studio: StudioController
    @State private var imagePick: IntroImagePick?
    @State private var addBgAfterPicker: Int?
    @State private var scrollPage: String?

    private var beatCount: Int { studio.introEditor?.turns.count ?? 0 }
    private var totalChars: Int { (studio.introEditor?.turns ?? []).reduce(0) { $0 + $1.count } }
    private var isFull: Bool { beatCount >= 50 || totalChars >= 3000 }

    private var initialPageToken: String {
        let count = studio.introEditor?.turns.count ?? 0
        if count == 0 { return "empty-add" }
        let idx = max(0, min(count - 1, studio.introEditor?.previewIdx ?? 0))
        return "beat:\(idx)"
    }

    var body: some View {
        ZStack {
            introBackground()
            GeometryReader { _ in
                VStack(spacing: 0) {
                    topBar
                    pillsBar
                    GeometryReader { stripGeo in
                        cardStrip(geo: stripGeo)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
        .onAppear {
            if scrollPage == nil { scrollPage = initialPageToken }
        }
        .onChange(of: studio.introEditor?.previewIdx) { _, newValue in
            guard let e = studio.introEditor, !e.turns.isEmpty else { return }
            let idx = max(0, min(e.turns.count - 1, newValue ?? 0))
            let token = "beat:\(idx)"
            if scrollPage != token {
                withAnimation(.easeInOut(duration: 0.2)) { scrollPage = token }
            }
        }
        .onChange(of: studio.introCardSeq()) { _, _ in
            let seq = studio.introCardSeq()
            if let cur = scrollPage, seq.contains(cur) { return }
            scrollPage = initialPageToken
        }
        .onChange(of: scrollPage) { _, token in
            guard let token, token.hasPrefix("beat:"), let idx = Int(token.dropFirst(5)) else { return }
            if studio.introEditor?.previewIdx != idx { studio.setIntroPreview(index: idx) }
        }
        .sheet(item: $studio.bgEditor) { _ in
            StudioBackgroundEditorView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: Binding(get: { studio.showPickNPC }, set: { studio.showPickNPC = $0 })) {
            StudioPickNPCView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $imagePick, onDismiss: {
            if let c = addBgAfterPicker {
                addBgAfterPicker = nil
                studio.openBgEditor(index: -1, introCard: c)
            }
        }) { pick in
            StudioIntroImagePickerView(
                studio: studio,
                cardIndex: pick.card,
                onClose: { imagePick = nil },
                onPick: { idx in
                    studio.setIntroBg(index: pick.card, bgIndex: idx)
                    imagePick = nil
                },
                onAddBackground: {
                    addBgAfterPicker = pick.card
                    imagePick = nil
                })
                .preferredColorScheme(.dark)
        }
    }

    // Compact top bar: back chevron, centered character counter, Done (matches the mobile reference).
    private var topBar: some View {
        ZStack {
            Text("\(totalChars.formatted()) / 3,000 characters")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white.opacity(0.84))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .padding(.horizontal, 52)
                .accessibilityIdentifier("intro-counter")
            HStack(spacing: 8) {
                Button { studio.introEditor = nil } label: {
                    Image(systemName: "chevron.left")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back")
                .accessibilityIdentifier("intro-back")
                Spacer(minLength: 0)
                Button { studio.confirmIntroEditor() } label: {
                    Text("Done")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Capsule().fill(lanternAccent.opacity(0.9)))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("intro-done")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private func beatPill(_ label: String, active: Bool) -> some View {
        HStack(spacing: 3) {
            Image(systemName: "circle.grid.2x2.fill").font(.system(size: 8))
            Text(label).font(.system(size: 10.5, weight: .bold))
        }
        .foregroundStyle(active ? .white : .white.opacity(0.68))
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(Capsule().fill(active ? lanternAccent.opacity(0.28) : Color.white.opacity(0.075)))
        .overlay(Capsule().strokeBorder(active ? lanternAccent.opacity(0.85) : Color.white.opacity(0.10), lineWidth: 1))
    }

    // Compact pills: beat tabs + Character select pill on the left, + count/50 menu on the right.
    private var pillsBar: some View {
        let count = beatCount
        let active = studio.introEditor?.previewIdx ?? 0
        return HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    if count == 0 {
                        beatPill("#1", active: false).opacity(0.45)
                    } else {
                        ForEach(0..<count, id: \.self) { i in
                            Button { selectBeat(i) } label: {
                                beatPill("#\(i + 1)", active: active == i)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    HStack(spacing: 4) {
                        Image(systemName: "person.crop.circle").font(.system(size: 10, weight: .semibold))
                        Text("Character select").font(.system(size: 10.5, weight: .semibold))
                    }
                    .foregroundStyle(.white.opacity(0.74))
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.075)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                }
                .padding(.vertical, 2)
            }
            Menu {
                Button { addDialogue() } label: { Label("Add dialogue", systemImage: "plus.bubble") }
                    .disabled(isFull)
                Button { studio.showPickNPC = true } label: { Label("Add playable character", systemImage: "person.badge.plus") }
                Button {
                    Task {
                        await studio.generateIntro()
                        if let idx = studio.introEditor?.previewIdx, !(studio.introEditor?.turns.isEmpty ?? true) {
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.2)) { scrollPage = "beat:\(idx)" }
                            }
                        }
                    }
                } label: {
                    Label(studio.isBusy("intro") ? "Writing\u{2026}" : "Generate intro", systemImage: "wand.and.stars")
                }
                .disabled(!studio.introPrereqOk || studio.isBusy("intro"))
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus").font(.system(size: 9, weight: .bold))
                    Text("\(count)/50").font(.system(size: 10.5, weight: .bold))
                }
                .foregroundStyle(.white.opacity(isFull ? 0.42 : 0.94))
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(Capsule().fill(lanternAccent.opacity(0.22)))
                .overlay(Capsule().strokeBorder(lanternAccent.opacity(0.55), lineWidth: 1))
            }
            .accessibilityLabel("Add or generate intro beats")
            .accessibilityIdentifier("intro-add-menu")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }

    private func selectBeat(_ index: Int) {
        studio.setIntroPreview(index: index)
        withAnimation(.easeInOut(duration: 0.2)) { scrollPage = "beat:\(index)" }
    }

    private func addDialogue() {
        guard !isFull else { return }
        let newIndex = beatCount
        studio.addIntroTurn()
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) { scrollPage = "beat:\(newIndex)" }
        }
    }

    private func beatIndex(_ token: String) -> Int? {
        guard token.hasPrefix("beat:") else { return nil }
        return Int(token.dropFirst(5))
    }

    private func cardStrip(geo: GeometryProxy) -> some View {
        let pageW = geo.size.width
        let pageH = geo.size.height
        let width = min(430, max(240, pageW - 28))
        let height = max(180, pageH - 16)
        let count = beatCount
        let full = isFull
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 0) {
                if count == 0 {
                    StudioIntroEmptyCard(width: width, height: height) { addDialogue() }
                        .frame(width: pageW, height: pageH)
                        .id("empty-add")
                    StudioIntroCharacterCard(studio: studio, width: width, height: height)
                        .frame(width: pageW, height: pageH)
                        .id("char")
                } else {
                    ForEach(studio.introCardSeq(), id: \.self) { token in
                        Group {
                            if token == "char" {
                                StudioIntroCharacterCard(studio: studio, width: width, height: height)
                            } else if let i = beatIndex(token) {
                                StudioIntroBeatCard(
                                    studio: studio, index: i, width: width, height: height,
                                    onPickImage: { imagePick = IntroImagePick(card: i) })
                            }
                        }
                        .frame(width: pageW, height: pageH)
                        .id(token)
                    }
                    StudioIntroAddTailCard(width: width, height: height, disabled: full) { addDialogue() }
                        .frame(width: pageW, height: pageH)
                        .id("tail")
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrollPage, anchor: .center)
    }
}

// MARK: - Beat card

struct StudioIntroBeatCard: View {
    @ObservedObject var studio: StudioController
    let index: Int
    let width: CGFloat
    let height: CGFloat
    let onPickImage: () -> Void

    @State private var dropTargeted = false

    private var editor: StudioIntroEditor? { studio.introEditor }
    private var kind: String { (editor?.kinds[intro: index] ?? "dialogue") == "cutscene" ? "cutscene" : "dialogue" }
    private var isCutscene: Bool { kind == "cutscene" }
    private var text: String { editor?.turns[intro: index] ?? "" }
    private var isActive: Bool { (editor?.previewIdx ?? 0) == index }
    private var exprKey: String { editor?.exprs[intro: index] ?? "default" }
    private var resolved: StudioIntroResolvedChar? {
        isCutscene ? nil : StudioIntroData.resolvedCharacter(studio, index)
    }
    private var selectedBg: StudioBackground? { StudioIntroData.background(studio, index) }
    private var isFull: Bool {
        let e = editor
        return (e?.turns.count ?? 0) >= 50 || ((e?.turns ?? []).reduce(0) { $0 + $1.count }) >= 3000
    }
    private var editorHeight: CGFloat { min(96, max(56, height * 0.16)) }
    private var stageBottomPad: CGFloat { min(190, max(112, height * 0.27)) }

    private var selectedBgName: String {
        guard let b = selectedBg else { return "No background" }
        return b.name.isEmpty ? "Background" : b.name
    }

    var body: some View {
        ZStack {
            backgroundLayer
            LinearGradient(colors: [Color.black.opacity(0.30), Color.clear, Color.black.opacity(0.88)],
                           startPoint: .top, endPoint: .bottom)
            if !isCutscene { characterStage }
            contentLayer
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(isActive ? lanternAccent.opacity(0.9) : Color.white.opacity(dropTargeted ? 0.7 : 0.12),
                          lineWidth: isActive || dropTargeted ? 2 : 1))
        .shadow(color: isActive ? lanternAccent.opacity(0.22) : Color.black.opacity(0.25),
                radius: isActive ? 14 : 8, x: 0, y: 6)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .simultaneousGesture(TapGesture().onEnded { studio.setIntroPreview(index: index) })
        .dropDestination(for: String.self) { items, location in
            guard let token = items.first, token != "beat:\(index)" else { return false }
            studio.reorderIntroCards(drag: token, target: "beat:\(index)", after: location.x > width / 2)
            return true
        } isTargeted: { dropTargeted = $0 }
    }

    @ViewBuilder
    private var backgroundLayer: some View {
        if let b = selectedBg, let img = ImageStore.uiImage(ref: b.image, maxPixel: 900) {
            Image(uiImage: img)
                .resizable().scaledToFill()
                .frame(width: width, height: height)
                .clipped()
        } else {
            LinearGradient(colors: [Color(red: 0.13, green: 0.13, blue: 0.18), Color(red: 0.07, green: 0.07, blue: 0.10)],
                           startPoint: .top, endPoint: .bottom)
        }
    }

    @ViewBuilder
    private var characterStage: some View {
        if let c = resolved {
            VStack {
                Spacer(minLength: 0)
                if let img = StudioIntroData.image(for: c, expr: exprKey, maxPixel: 820) {
                    Image(uiImage: img)
                        .resizable().scaledToFit()
                        .frame(maxWidth: width * 0.82, maxHeight: max(90, height * 0.48))
                        .padding(.bottom, stageBottomPad)
                        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 5)
                } else {
                    Text(String(c.name.prefix(1)).uppercased())
                        .font(.system(size: 32, weight: .bold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 68, height: 68)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        .padding(.bottom, stageBottomPad)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .allowsHitTesting(false)
        }
    }

    private var contentLayer: some View {
        VStack(spacing: 6) {
            header
            if isCutscene {
                Spacer(minLength: 2)
                cutsceneEditor
                Spacer(minLength: 2)
                cutsceneImageButton
            } else {
                toolsRow
                Spacer(minLength: 0)
                composer
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var composer: some View {
        VStack(spacing: 5) {
            speakerRow
            if resolved != nil { exprTabs }
            dialogueEditor
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.74))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
                .draggable("beat:\(index)")
                .accessibilityLabel("Move beat")
            Text("#\(index + 1)")
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white.opacity(0.82))
            HStack(spacing: 12) {
                kindTab("Dialogue", "dialogue")
                kindTab("Cutscene", "cutscene")
            }
            .padding(.leading, 2)
            Spacer(minLength: 0)
            Button { studio.removeIntroTurn(index: index) } label: {
                Image(systemName: "trash")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.black.opacity(0.28)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete beat")
        }
    }

    private func kindTab(_ label: String, _ value: String) -> some View {
        let on = kind == value
        return Button { studio.setIntroKind(index: index, kind: value) } label: {
            VStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 11, weight: on ? .bold : .semibold))
                    .foregroundStyle(on ? .white : .white.opacity(0.58))
                Capsule()
                    .fill(on ? lanternAccent : Color.clear)
                    .frame(height: 2)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
        .buttonStyle(.plain)
    }

    private var toolsRow: some View {
        HStack(spacing: 6) {
            Button { studio.openBgEditor(index: -1, introCard: index) } label: {
                Text("+ Add background")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(studio.draft.backgrounds.count >= 50 ? 0.36 : 0.88))
                    .lineLimit(1)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.30)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(studio.draft.backgrounds.count >= 50)
            Menu {
                Button("No background") { studio.setIntroBg(index: index, bgIndex: -1) }
                ForEach(Array(studio.draft.backgrounds.enumerated()), id: \.element.id) { bi, b in
                    Button(b.name.isEmpty ? "Background \(bi + 1)" : b.name) {
                        studio.setIntroBg(index: index, bgIndex: bi)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "photo").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.68))
                    Text(selectedBgName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 8).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.30)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
    }

    private var speakerOptions: [(value: String, label: String)] {
        var opts: [(value: String, label: String)] = [("narrator", "Narrator")]
        if StudioIntroData.beatAfterChar(studio, index) { opts.append(("playable", "Playable character")) }
        for c in studio.draft.characters {
            opts.append(("character:characters:\(c.id)", c.name.isEmpty ? "Untitled" : c.name))
        }
        return opts
    }

    private func speakerPill(_ opt: (value: String, label: String), active: Bool) -> some View {
        HStack(spacing: 3) {
            if opt.value == "narrator" {
                Image(systemName: "text.alignleft").font(.system(size: 8, weight: .bold))
            } else if opt.value == "playable" {
                Image(systemName: "person.fill").font(.system(size: 8, weight: .bold))
            } else {
                Image(systemName: "person").font(.system(size: 8, weight: .bold))
            }
            Text(opt.label).font(.system(size: 10, weight: .semibold)).lineLimit(1)
        }
        .foregroundStyle(active ? .white : .white.opacity(0.74))
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(Capsule().fill(active ? lanternAccent.opacity(0.30) : Color.black.opacity(0.28)))
        .overlay(Capsule().strokeBorder(active ? lanternAccent.opacity(0.85) : Color.white.opacity(0.12), lineWidth: 1))
    }

    private var speakerRow: some View {
        let current = StudioIntroData.speakerValue(studio, index)
        let opts = speakerOptions
        return HStack(spacing: 5) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    ForEach(Array(opts.enumerated()), id: \.offset) { _, opt in
                        Button { studio.setIntroSpeaker(index: index, value: opt.value) } label: {
                            speakerPill(opt, active: current == opt.value)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(opt.label))
                    }
                }
                .padding(.vertical, 1)
            }
            Menu {
                ForEach(Array(opts.enumerated()), id: \.offset) { _, opt in
                    Button {
                        studio.setIntroSpeaker(index: index, value: opt.value)
                    } label: {
                        if current == opt.value {
                            Label(opt.label, systemImage: "checkmark")
                        } else {
                            Text(opt.label)
                        }
                    }
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(Color.black.opacity(0.30)))
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
            .accessibilityLabel("More speakers")
        }
    }

    private var exprTabs: some View {
        let items: [(String, String)] = [("default", "Default")] + StudioExpression.all.map { ($0.key, $0.label) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Button { studio.setIntroExpr(index: index, key: item.0) } label: {
                        VStack(spacing: 3) {
                            Text(item.1)
                                .font(.system(size: 10.5, weight: exprKey == item.0 ? .bold : .semibold))
                                .foregroundStyle(exprKey == item.0 ? .white : .white.opacity(0.66))
                            Capsule()
                                .fill(exprKey == item.0 ? lanternAccent : Color.clear)
                                .frame(height: 2)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
            .padding(.vertical, 1)
        }
    }

    private var dialogueEditor: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text("Enter dialogue or action")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.36))
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .allowsHitTesting(false)
            }
            TextEditor(text: Binding(get: { text }, set: { studio.updateIntroTurn(index: index, text: $0) }))
                .font(.footnote)
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 7).padding(.vertical, 5)
        }
        .frame(height: editorHeight)
        .accessibilityIdentifier("intro-dialogue-\(index)")
        .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(Color.black.opacity(0.36)))
        .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(Color.white.opacity(0.13), lineWidth: 1))
    }

    private var cutsceneEditor: some View {
        ZStack {
            if text.isEmpty {
                Text("Enter content to display on screen")
                    .font(.footnote.italic())
                    .foregroundStyle(.white.opacity(0.42))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                    .allowsHitTesting(false)
            }
            TextEditor(text: Binding(get: { text }, set: { studio.updateIntroTurn(index: index, text: $0) }))
                .font(.footnote.italic())
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 8).padding(.vertical, 10)
        }
        .frame(height: max(84, height * 0.34))
        .background(RoundedRectangle(cornerRadius: 15, style: .continuous).fill(Color.black.opacity(0.24)))
        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous)
            .strokeBorder(Color.white.opacity(0.36), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
    }

    private var cutsceneImageButton: some View {
        Button(action: onPickImage) {
            HStack(spacing: 5) {
                if selectedBg != nil { Image(systemName: "photo").font(.caption2.weight(.semibold)) }
                Text(selectedBg.map { "Image: " + ($0.name.isEmpty ? "Selected image" : $0.name) } ?? "+ Add image (optional)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white.opacity(0.88))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.30)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Character select placeholder card

struct StudioIntroCharacterCard: View {
    @ObservedObject var studio: StudioController
    let width: CGFloat
    let height: CGFloat

    @State private var dropTargeted = false

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.13, green: 0.12, blue: 0.16), Color(red: 0.08, green: 0.075, blue: 0.105)],
                           startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "circle.grid.2x2.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.74))
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                        .draggable("char")
                        .accessibilityLabel("Move Character select")
                    Text("Character select")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer(minLength: 0)
                }
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    Image(systemName: "person.fill")
                        .font(.system(size: 38, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.3))
                        .frame(width: 82, height: 82)
                        .background(Circle().fill(Color.white.opacity(0.055)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                    Text("Select playable character")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.white.opacity(0.88))
                    Text("From here, you can write dialogue for the playable character")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.56))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 22)
                Spacer(minLength: 0)
            }
            .padding(14)
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(dropTargeted ? lanternAccent.opacity(0.85) : Color.white.opacity(0.24),
                          style: StrokeStyle(lineWidth: dropTargeted ? 2 : 1.2, dash: [6, 5])))
        .shadow(color: Color.black.opacity(0.25), radius: 8, x: 0, y: 6)
        .dropDestination(for: String.self) { items, location in
            guard let token = items.first, token != "char" else { return false }
            studio.reorderIntroCards(drag: token, target: "char", after: location.x > width / 2)
            return true
        } isTargeted: { dropTargeted = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Character select")
    }
}

// MARK: - Add cards

struct StudioIntroEmptyCard: View {
    let width: CGFloat
    let height: CGFloat
    let onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
                Text("Add dialogue to build your intro")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.94))
                    .multilineTextAlignment(.center)
                Text("Add lively character interactions with 'Dialogue', or atmospheric scene descriptions with 'Cutscene'.")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.58))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18)
                Text("+ Add intro dialogue")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.96))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(lanternAccent.opacity(0.62)))
                    .padding(.top, 2)
            }
            .padding(.horizontal, 14)
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.22), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
        }
        .buttonStyle(.plain)
    }
}

struct StudioIntroAddTailCard: View {
    let width: CGFloat
    let height: CGFloat
    let disabled: Bool
    let onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            VStack(spacing: 10) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                Text("Add next beat")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.88))
                Text("Dialogue or cutscene")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.5))
                    .multilineTextAlignment(.center)
            }
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
    }
}

// MARK: - Optional cutscene image picker

struct StudioIntroImagePickerView: View {
    @ObservedObject var studio: StudioController
    let cardIndex: Int
    let onClose: () -> Void
    let onPick: (Int) -> Void
    let onAddBackground: () -> Void

    private var selected: Int { StudioIntroData.bgIndex(studio, cardIndex) }

    var body: some View {
        ZStack {
            introBackground()
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button(action: onClose) {
                        Image(systemName: "chevron.left")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(.white.opacity(0.9))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(.plain)
                    Text("Add image")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button(action: onClose) {
                        Text("Done")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(lanternAccent.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                ScrollView {
                    VStack(spacing: 8) {
                        Button { onPick(-1) } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07))
                                    Image(systemName: "text.alignleft").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                                }
                                .frame(width: 52, height: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("No image").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                                    Text("Text only cutscene").font(.caption2).foregroundStyle(.white.opacity(0.55))
                                }
                                Spacer(minLength: 0)
                                Text(selected < 0 ? "Selected" : "Use")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white.opacity(selected < 0 ? 0.95 : 0.7))
                                    .padding(.horizontal, 11).padding(.vertical, 7)
                                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
                            }
                            .padding(9)
                            .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
                            .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected < 0 ? lanternAccent.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        ForEach(Array(studio.draft.backgrounds.enumerated()), id: \.element.id) { bi, b in
                            Button { onPick(bi) } label: {
                                HStack(spacing: 10) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07))
                                        if let img = ImageStore.uiImage(ref: b.image, maxPixel: 140) {
                                            Image(uiImage: img).resizable().scaledToFill()
                                        } else {
                                            Image(systemName: "mountain.2.fill").font(.caption).foregroundStyle(.white.opacity(0.45))
                                        }
                                    }
                                    .frame(width: 52, height: 40).clipShape(RoundedRectangle(cornerRadius: 9))
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(b.name.isEmpty ? "Background \(bi + 1)" : b.name)
                                            .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                                        Text(b.description.isEmpty ? "Background image" : b.description)
                                            .font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                                    }
                                    Spacer(minLength: 0)
                                    Text(selected == bi ? "Selected" : "Use")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.white.opacity(selected == bi ? 0.95 : 0.7))
                                        .padding(.horizontal, 11).padding(.vertical, 7)
                                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
                                }
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
                                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(selected == bi ? lanternAccent.opacity(0.65) : Color.white.opacity(0.08), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                        Button(action: onAddBackground) {
                            Text("+ Add background")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white.opacity(studio.draft.backgrounds.count >= 50 ? 0.36 : 0.9))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .disabled(studio.draft.backgrounds.count >= 50)
                    }
                    .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 30)
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
    }
}
