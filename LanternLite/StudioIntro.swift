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

    private var beatCount: Int { studio.introEditor?.turns.count ?? 0 }
    private var totalChars: Int { (studio.introEditor?.turns ?? []).reduce(0) { $0 + $1.count } }
    private var isFull: Bool { beatCount >= 50 || totalChars >= 3000 }

    var body: some View {
        ZStack {
            introBackground()
            GeometryReader { geo in
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        topBar
                        pillsBar(proxy: proxy)
                        cardStrip(geo: geo, proxy: proxy)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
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

    private var topBar: some View {
        HStack(spacing: 8) {
            Button { studio.introEditor = nil } label: {
                Image(systemName: "chevron.left")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.10)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 1) {
                Text("Create intro")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text("\(beatCount)/50 \u{00B7} \(totalChars.formatted())/3,000 characters")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { studio.confirmIntroEditor() } label: {
                Text("Done")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(lanternAccent.opacity(0.9)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }

    private func pillText(_ label: String) -> some View {
        Text(label)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1)
            .padding(.horizontal, 11).padding(.vertical, 7)
            .background(Capsule().fill(Color.white.opacity(0.10)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }

    private func beatPill(_ label: String, active: Bool) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "circle.grid.2x2.fill").font(.system(size: 9))
            Text(label).font(.caption2.weight(.bold))
        }
        .foregroundStyle(active ? .white : .white.opacity(0.7))
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Capsule().fill(active ? lanternAccent.opacity(0.26) : Color.white.opacity(0.08)))
        .overlay(Capsule().strokeBorder(active ? lanternAccent.opacity(0.8) : Color.white.opacity(0.10), lineWidth: 1))
    }

    private func pillsBar(proxy: ScrollViewProxy) -> some View {
        let e = studio.introEditor
        let count = e?.turns.count ?? 0
        let active = e?.previewIdx ?? 0
        let full = isFull
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                if count == 0 {
                    beatPill("#1", active: false).opacity(0.45)
                } else {
                    ForEach(0..<count, id: \.self) { i in
                        Button { selectBeat(i, proxy: proxy) } label: {
                            beatPill("#\(i + 1)", active: active == i)
                        }
                        .buttonStyle(.plain)
                    }
                }
                HStack(spacing: 5) {
                    Image(systemName: "person.crop.circle").font(.system(size: 11, weight: .semibold))
                    Text("Character select").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.74))
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Capsule().fill(Color.white.opacity(0.08)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                Button { addDialogue(proxy: proxy) } label: { pillText("+ Add dialogue \(count)/50") }
                    .buttonStyle(.plain)
                    .disabled(full)
                    .opacity(full ? 0.4 : 1)
                Button { studio.showPickNPC = true } label: { pillText("+ Add playable") }
                    .buttonStyle(.plain)
                Button {
                    Task {
                        await studio.generateIntro()
                        if let idx = studio.introEditor?.previewIdx, !(studio.introEditor?.turns.isEmpty ?? true) {
                            DispatchQueue.main.async {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo("beat-\(idx)", anchor: .center)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "wand.and.stars").font(.caption2.weight(.bold))
                        Text(studio.isBusy("intro") ? "Writing\u{2026}" : "Generate intro")
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(.white.opacity(studio.introPrereqOk && !studio.isBusy("intro") ? 0.92 : 0.4))
                    .padding(.horizontal, 11).padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.12)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .disabled(!studio.introPrereqOk || studio.isBusy("intro"))
            }
            .padding(.horizontal, 12)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }

    private func selectBeat(_ index: Int, proxy: ScrollViewProxy) {
        studio.setIntroPreview(index: index)
        withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("beat-\(index)", anchor: .center) }
    }

    private func addDialogue(proxy: ScrollViewProxy) {
        guard !isFull else { return }
        let newIndex = beatCount
        studio.addIntroTurn()
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("beat-\(newIndex)", anchor: .center) }
        }
    }

    private func beatIndex(_ token: String) -> Int? {
        guard token.hasPrefix("beat:") else { return nil }
        return Int(token.dropFirst(5))
    }

    private func cardStrip(geo: GeometryProxy, proxy: ScrollViewProxy) -> some View {
        let width = min(344, max(270, geo.size.width - 34))
        let height = max(420, geo.size.height - 12)
        let count = studio.introEditor?.turns.count ?? 0
        let full = isFull
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .center, spacing: 12) {
                if count == 0 {
                    StudioIntroEmptyCard(width: width, height: height) { addDialogue(proxy: proxy) }
                        .id("empty-add")
                    StudioIntroCharacterCard(studio: studio, width: width, height: height)
                        .id("char")
                } else {
                    ForEach(studio.introCardSeq(), id: \.self) { token in
                        if token == "char" {
                            StudioIntroCharacterCard(studio: studio, width: width, height: height)
                                .id("char")
                        } else if let i = beatIndex(token) {
                            StudioIntroBeatCard(
                                studio: studio, index: i, width: width, height: height,
                                onPickImage: { imagePick = IntroImagePick(card: i) })
                                .id("beat-\(i)")
                        }
                    }
                    StudioIntroAddTailCard(height: height, disabled: full) { addDialogue(proxy: proxy) }
                        .id("tail")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .onAppear { scrollToPreview(proxy) }
        .onChange(of: studio.introEditor?.previewIdx) { _, _ in scrollToPreview(proxy) }
    }

    private func scrollToPreview(_ proxy: ScrollViewProxy) {
        guard let e = studio.introEditor, !e.turns.isEmpty else { return }
        let idx = max(0, min(e.turns.count - 1, e.previewIdx))
        DispatchQueue.main.async {
            withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo("beat-\(idx)", anchor: .center) }
        }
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

    private var selectedBgName: String {
        guard let b = selectedBg else { return "No background" }
        return b.name.isEmpty ? "Background" : b.name
    }

    private var speakerLabel: String { StudioIntroData.speakerLabel(studio, index) }

    var body: some View {
        ZStack {
            backgroundLayer
            LinearGradient(colors: [Color.black.opacity(0.22), Color.clear, Color.black.opacity(0.86)],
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
                        .frame(maxWidth: width * 0.86, maxHeight: height * 0.66)
                        .padding(.bottom, 104)
                        .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 5)
                } else {
                    Text(String(c.name.prefix(1)).uppercased())
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 82, height: 82)
                        .background(Circle().fill(Color.white.opacity(0.10)))
                        .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                        .padding(.bottom, 148)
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
                Spacer(minLength: 4)
                cutsceneEditor
                Spacer(minLength: 4)
                cutsceneImageButton
            } else {
                toolsRow
                Spacer(minLength: 0)
                if resolved != nil { exprTabs }
                speakerRow
                dialogueEditor
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 12)
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.74))
                .frame(width: 30, height: 30)
                .contentShape(Rectangle())
                .draggable("beat:\(index)")
                .accessibilityLabel("Move beat")
            Text("#\(index + 1)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white.opacity(0.92))
            HStack(spacing: 2) {
                kindButton("Dialogue", "dialogue")
                kindButton("Cutscene", "cutscene")
            }
            .padding(2)
            .background(Capsule().fill(Color.black.opacity(0.30)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            Spacer(minLength: 0)
            Button { studio.removeIntroTurn(index: index) } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.78))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.black.opacity(0.28)))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete beat")
        }
    }

    private func kindButton(_ label: String, _ value: String) -> some View {
        Button { studio.setIntroKind(index: index, kind: value) } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(kind == value ? .white : .white.opacity(0.56))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(Capsule().fill(kind == value ? Color.white.opacity(0.17) : Color.clear))
        }
        .buttonStyle(.plain)
    }

    private var toolsRow: some View {
        HStack(spacing: 6) {
            Button { studio.openBgEditor(index: -1, introCard: index) } label: {
                Text("+ Add background")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(studio.draft.backgrounds.count >= 50 ? 0.36 : 0.86))
                    .lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 7)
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
                    Text(selectedBgName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.black.opacity(0.30)))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
        }
    }

    private var exprTabs: some View {
        let items: [(String, String)] = [("default", "Default")] + StudioExpression.all.map { ($0.key, $0.label) }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Button { studio.setIntroExpr(index: index, key: item.0) } label: {
                        Text(item.1)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(exprKey == item.0 ? .white : .white.opacity(0.68))
                            .padding(.horizontal, 9).padding(.vertical, 5)
                            .background(Capsule().fill(exprKey == item.0 ? Color.white.opacity(0.22) : Color.white.opacity(0.075)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var speakerRow: some View {
        HStack(spacing: 6) {
            Menu {
                Button("Narrator") { studio.setIntroSpeaker(index: index, value: "narrator") }
                if StudioIntroData.beatAfterChar(studio, index) {
                    Button("Playable character") { studio.setIntroSpeaker(index: index, value: "playable") }
                }
                ForEach(studio.draft.characters) { c in
                    Button(c.name.isEmpty ? "Untitled" : c.name) {
                        studio.setIntroSpeaker(index: index, value: "character:characters:\(c.id)")
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "person").font(.system(size: 10, weight: .semibold))
                    Text(speakerLabel).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
                }
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 9).padding(.vertical, 7)
                .background(Capsule().fill(Color.black.opacity(0.30)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
            }
            Spacer(minLength: 4)
            Button { studio.addIntroTurn(insertAt: index + 1, beforeChar: true) } label: {
                Text("+ Add next beat")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white.opacity(isFull ? 0.35 : 0.84))
                    .lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 7)
                    .background(Capsule().fill(Color.black.opacity(0.24)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(isFull)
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
        .frame(height: 96)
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
        .frame(height: max(160, height * 0.34))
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
            .padding(.vertical, 10)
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
            .strokeBorder(dropTargeted ? lanternAccent.opacity(0.8) : Color.white.opacity(0.12),
                          lineWidth: dropTargeted ? 2 : 1))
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
            VStack(spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
                Text("No opening beats yet")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                Text("Add a conversation or scene description. Up to 50 beats.")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.56))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 22)
                Text("+ Add intro dialogue")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.95))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Capsule().fill(lanternAccent.opacity(0.55)))
            }
            .frame(width: width, height: height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
        }
        .buttonStyle(.plain)
    }
}

struct StudioIntroAddTailCard: View {
    let height: CGFloat
    let disabled: Bool
    let onAdd: () -> Void

    var body: some View {
        Button(action: onAdd) {
            VStack(spacing: 8) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.68))
                Text("Add next beat")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(0.86))
                Text("Dialogue or\ncutscene")
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.48))
                    .multilineTextAlignment(.center)
            }
            .frame(width: 128, height: height)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1.2, dash: [6, 5])))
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
