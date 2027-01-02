import SwiftUI
import PhotosUI
import UIKit

// MARK: - Shared text area

struct StudioTextArea: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 120
    var maxChars: Int = 8000
    var showCount: Bool = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.36))
                    .padding(.horizontal, 15).padding(.vertical, 14)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $text)
                .font(.footnote)
                .foregroundStyle(.white)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 9).padding(.vertical, 7)
                .frame(minHeight: minHeight)
                .onChange(of: text) { _, v in if v.count > maxChars { text = String(v.prefix(maxChars)) } }
        }
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.055)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        .overlay(alignment: .bottomTrailing) {
            if showCount {
                Text("\(text.count)/\(maxChars.formatted())")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.trailing, 10).padding(.bottom, 7)
            }
        }
    }
}

@MainActor
private func studioRefImage(_ ref: String, maxPixel: CGFloat = 260) -> UIImage? {
    ImageStore.uiImage(ref: ref, maxPixel: maxPixel)
}

// MARK: - Content tab

struct StudioContentTabView: View {
    @ObservedObject var studio: StudioController
    let accent: Color

    private var d: StudioDraft { studio.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            methodBlock
            worldBlock
            charactersBlock
            playersBlock
            backgroundsBlock
        }
    }

    private var methodBlock: some View {
        StudioCard {
            StudioHeader(title: "Content writing method")
            HStack(spacing: 8) {
                methodButton("Create new", "new")
                methodButton("Load sourcebook", "sourcebook")
            }
            Text(d.writingMethod == "sourcebook"
                 ? "Load a sourcebook's world and characters, then add what you want."
                 : "Write the world and characters yourself from scratch.")
                .font(.caption2).foregroundStyle(.white.opacity(0.58))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func methodButton(_ label: String, _ value: String) -> some View {
        let on = d.writingMethod == value
        return Button {
            studio.draft.writingMethod = value
        } label: {
            Text(label)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(on ? .white : .white.opacity(0.55))
                .frame(maxWidth: .infinity).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(on ? accent.opacity(0.22) : Color.white.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(on ? accent.opacity(0.65) : Color.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var worldBinding: Binding<String> {
        Binding(get: { studio.draft.worldSetting }, set: { studio.draft.worldSetting = String($0.prefix(8000)) })
    }
    private var extraBinding: Binding<String> {
        Binding(get: { studio.draft.additionalSettings }, set: { studio.draft.additionalSettings = String($0.prefix(8000)) })
    }

    private var worldBlock: some View {
        StudioCard {
            StudioHeader(title: "World setting")
            if d.writingMethod == "sourcebook" {
                sourcebookPicker
                if !d.sourcebookPremise.isEmpty {
                    Text(d.sourcebookPremise)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.045)))
                }
                StudioSmallButton(title: studio.isBusy("additional") ? "Writing\u{2026}" : "Generate additional settings",
                                  icon: "wand.and.stars", disabled: studio.isBusy("additional")) {
                    Task { await studio.generateWorld(additional: true) }
                }
                StudioLabel(text: "Additional settings", hint: "(optional)")
                StudioTextArea(placeholder: "Add extra settings on top of the selected sourcebook",
                               text: extraBinding, minHeight: 110, maxChars: 8000)
            } else {
                StudioSmallButton(title: studio.isBusy("world") ? "Writing\u{2026}" : "Generate world setting",
                                  icon: "wand.and.stars", disabled: studio.isBusy("world")) {
                    Task { await studio.generateWorld(additional: false) }
                }
                StudioTextArea(placeholder: "Write your own original world setting",
                               text: worldBinding, minHeight: 170, maxChars: 8000)
            }
        }
    }

    private var sourcebookPicker: some View {
        let books = studio.sourcebooks()
        let current = books.first(where: { $0.id == d.sourcebookId })
        return VStack(alignment: .leading, spacing: 4) {
            StudioLabel(text: "Sourcebook")
            Menu {
                Button("None") { studio.loadSourcebook(nil) }
                ForEach(books) { sb in
                    Button(sb.title) { studio.loadSourcebook(sb) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(current?.title ?? "Pick a Lantern sourcebook")
                        .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.white.opacity(0.5))
                }
                .padding(.horizontal, 11).padding(.vertical, 11)
                .glassField(radius: 11)
            }
        }
    }

    // Characters
    private var charactersBlock: some View {
        StudioCard {
            StudioHeader(title: "Characters", trailing: "\(d.characters.count)/10")
            if d.characters.isEmpty {
                StudioEmptyState(icon: "person.2.fill", message: "Add characters who will shape the plot together",
                                 buttons: [("+ Add new character", { studio.openCharEditor(kind: .characters, index: -1) })])
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(d.characters.enumerated()), id: \.element.id) { idx, c in
                        StudioCharacterRow(character: c, isPlayer: false,
                            onEdit: { studio.openCharEditor(kind: .characters, index: idx) },
                            onDelete: { studio.deleteCharacter(kind: .characters, index: idx) })
                    }
                }
                if d.characters.count < 10 {
                    StudioSmallButton(title: "+ Add new character") { studio.openCharEditor(kind: .characters, index: -1) }
                }
            }
        }
    }

    private var playersBlock: some View {
        StudioCard {
            StudioHeader(title: "Player Characters", trailing: "\(d.playerCharacters.count)/10")
            if d.playerCharacters.isEmpty {
                StudioEmptyState(icon: "sparkles", message: "Create the main characters players can choose from",
                    buttons: [
                        ("+ Pick from NPC characters", { if !d.characters.isEmpty { studio.showPickNPC = true } }),
                        ("+ Add new character", { studio.openCharEditor(kind: .playerCharacters, index: -1) }),
                    ], disabled: [d.characters.isEmpty, false])
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(d.playerCharacters.enumerated()), id: \.element.id) { idx, c in
                        StudioCharacterRow(character: c, isPlayer: true,
                            onEdit: { studio.openCharEditor(kind: .playerCharacters, index: idx) },
                            onDelete: { studio.deleteCharacter(kind: .playerCharacters, index: idx) })
                    }
                }
                if d.playerCharacters.count < 10 {
                    HStack(spacing: 8) {
                        StudioSmallButton(title: "+ Pick from NPC characters", filled: false,
                                          disabled: d.characters.isEmpty) { studio.showPickNPC = true }
                        StudioSmallButton(title: "+ Add new character") { studio.openCharEditor(kind: .playerCharacters, index: -1) }
                    }
                }
            }
        }
    }

    private var backgroundsBlock: some View {
        StudioCard {
            StudioHeader(title: "Backgrounds", trailing: "\(d.backgrounds.count)/50")
            if d.backgrounds.isEmpty {
                StudioEmptyState(icon: "mountain.2.fill", message: "Create vivid backgrounds to deepen the plot's immersion",
                                 buttons: [("+ Add new background", { studio.openBgEditor(index: -1) })])
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(d.backgrounds.enumerated()), id: \.element.id) { idx, b in
                        StudioBackgroundCard(background: b,
                            onEdit: { studio.openBgEditor(index: idx) },
                            onDelete: { studio.deleteBackground(index: idx) })
                    }
                }
                if d.backgrounds.count < 50 {
                    StudioSmallButton(title: "+ Add new background") { studio.openBgEditor(index: -1) }
                }
            }
        }
    }
}

struct StudioEmptyState: View {
    let icon: String
    let message: String
    let buttons: [(String, () -> Void)]
    var disabled: [Bool] = []

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.78))
                .shadow(color: .black.opacity(0.25), radius: 4, x: 0, y: 2)
            Text(message)
                .font(.caption).foregroundStyle(.white.opacity(0.58))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                ForEach(Array(buttons.enumerated()), id: \.offset) { pair in
                    let idx = pair.offset
                    let btn = pair.element
                    StudioSmallButton(title: btn.0, disabled: idx < disabled.count ? disabled[idx] : false, action: btn.1)
                }
            }
        }
        .padding(.vertical, 14).padding(.horizontal, 6)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

struct StudioCharacterRow: View {
    let character: StudioCharacter
    let isPlayer: Bool
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07))
                if let img = studioRefImage(character.primaryImage, maxPixel: 160) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Text(String(character.name.prefix(1)).uppercased())
                        .font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(width: 44, height: 54).clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(character.name.isEmpty ? "Unnamed" : character.name)
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                Text(character.short.isEmpty ? (character.description.isEmpty ? "No description yet" : character.description) : character.short)
                    .font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                HStack(spacing: 4) {
                    Text(isPlayer ? "PLAYABLE" : "NPC")
                        .font(.system(size: 8, weight: .bold)).tracking(0.6)
                        .foregroundStyle(isPlayer ? Color(red: 0.62, green: 0.80, blue: 1.0) : .white.opacity(0.62))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(Capsule().fill(isPlayer ? Color.blue.opacity(0.16) : Color.white.opacity(0.08)))
                    if character.outfits.count > 1 {
                        Text("\(character.outfits.count) outfits").font(.system(size: 9)).foregroundStyle(.white.opacity(0.45))
                    }
                }
            }
            Spacer(minLength: 0)
            Button(action: onEdit) { Image(systemName: "pencil").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.75)).frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(0.08))) }.buttonStyle(.plain)
            Button(action: onDelete) { Image(systemName: "xmark").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.68)).frame(width: 30, height: 30).background(Circle().fill(Color.white.opacity(0.07))) }.buttonStyle(.plain)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }
}

struct StudioBackgroundCard: View {
    let background: StudioBackground
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                Color.white.opacity(0.055)
                if let img = studioRefImage(background.image, maxPixel: 300) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Image(systemName: "photo").font(.title3).foregroundStyle(.white.opacity(0.35))
                }
            }
            .frame(height: 86).clipShape(RoundedRectangle(cornerRadius: 10))
            Text(background.name.isEmpty ? "Untitled place" : background.name)
                .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
            if !background.description.isEmpty {
                Text(background.description).font(.caption2).foregroundStyle(.white.opacity(0.52)).lineLimit(2)
            }
            HStack(spacing: 6) {
                Spacer()
                Button(action: onEdit) { Image(systemName: "pencil").font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.72)).frame(width: 26, height: 26).background(Circle().fill(Color.white.opacity(0.08))) }.buttonStyle(.plain)
                Button(action: onDelete) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white.opacity(0.65)).frame(width: 26, height: 26).background(Circle().fill(Color.white.opacity(0.07))) }.buttonStyle(.plain)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
    }
}

// MARK: - Intro tab

private struct StudioChoiceDragState {
    var original: Int
    var target: Int
    var text: String
    var useDice: Bool
    var translation: CGSize
    var startFrame: CGRect
    var settling: Bool
}

private struct StudioChoiceFrameKey: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

struct StudioIntroTabView: View {
    @ObservedObject var studio: StudioController
    let accent: Color
    @State private var choiceDrag: StudioChoiceDragState?
    @State private var choiceFrames: [Int: CGRect] = [:]

    private var d: StudioDraft { studio.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            introBlock
            choicesBlock
        }
    }

    private var introBlock: some View {
        StudioCard {
            StudioHeader(title: "Intro", trailing: "\(d.introTurns.count)/50 turns \u{00B7} \(d.introCharCount.formatted())/3,000 characters")
            if d.introTurns.isEmpty {
                StudioEmptyState(icon: "bubble.left.and.bubble.right.fill",
                    message: "Use your content to create the opening of the plot!",
                    buttons: [
                        (studio.isBusy("intro") ? "Writing\u{2026}" : "Generate intro", { Task { await studio.generateIntro() } }),
                        ("+ Create intro", { studio.openIntroEditor() }),
                    ], disabled: [studio.isBusy("intro") || !studio.introPrereqOk, false])
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(d.introTurns.enumerated()), id: \.offset) { idx, t in
                        HStack(alignment: .top, spacing: 8) {
                            Text("\(idx + 1)")
                                .font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                                .frame(width: 20, height: 20).background(Circle().fill(accent.opacity(0.16)))
                            Text(t).font(.caption).foregroundStyle(.white.opacity(0.78))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 11).fill(Color.white.opacity(0.035)))
                    }
                }
                HStack(spacing: 8) {
                    StudioSmallButton(title: studio.isBusy("intro") ? "Writing\u{2026}" : "Generate intro",
                                      icon: "wand.and.stars", disabled: studio.isBusy("intro") || !studio.introPrereqOk) {
                        Task { await studio.generateIntro() }
                    }
                    StudioSmallButton(title: "Edit intro") { studio.openIntroEditor() }
                    StudioSmallButton(title: "Clear", filled: false) { studio.draft.introTurns = [] }
                }
            }
            Text(studio.introPrereqOk ? "Intro generation is ready." : "Available once you've filled in world, cast, player character & background")
                .font(.caption2)
                .foregroundStyle(studio.introPrereqOk ? Color(red: 0.55, green: 0.9, blue: 0.7) : Color(red: 1.0, green: 0.56, blue: 0.56))
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
            StudioLabel(text: "Opening cue", hint: "(optional \u{2014} a better intro)")
            StudioCounterField(placeholder: "e.g. Start mid-storm with a stranger pulling you out of the water.",
                               text: Binding(get: { studio.draft.opening }, set: { studio.draft.opening = String($0.prefix(600)) }), maxChars: 600)
        }
    }

    private var choicesBlock: some View {
        StudioCard {
            StudioHeader(title: "Choices", trailing: "\(d.choices.count)/4")
            if !d.choices.isEmpty {
                let drag = choiceDrag
                let active = drag != nil && !(drag?.settling ?? false)
                ZStack(alignment: .topLeading) {
                    VStack(spacing: 8) {
                        if active, let dg = drag {
                            let others = d.choices.indices.filter { $0 != dg.original }
                            ForEach(Array(0..<d.choices.count), id: \.self) { pos in
                                if pos == dg.target {
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .fill(lanternAccent.opacity(0.08))
                                        .frame(height: max(46, dg.startFrame.height))
                                        .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                            .strokeBorder(lanternAccent.opacity(0.65),
                                                          style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
                                        .background(GeometryReader { geo in
                                            Color.clear.preference(key: StudioChoiceFrameKey.self,
                                                                   value: [-1: geo.frame(in: .named("choicesList"))])
                                        })
                                } else {
                                    let oi = others[pos < dg.target ? pos : pos - 1]
                                    choiceRowView(oi, d.choices[oi], displayIndex: pos)
                                }
                            }
                        } else {
                            ForEach(Array(d.choices.enumerated()), id: \.offset) { idx, c in
                                choiceRowView(idx, c, displayIndex: idx)
                            }
                        }
                    }
                    .coordinateSpace(name: "choicesList")
                    .onPreferenceChange(StudioChoiceFrameKey.self) { choiceFrames = $0 }

                    if let dg = drag {
                        StudioChoiceRow(
                            index: dg.target, total: d.choices.count, text: dg.text, useDice: dg.useDice,
                            onText: { _ in }, onDice: { _ in },
                            onDragChanged: { _ in }, onDragEnded: { _ in }, onDelete: {},
                            titleNumber: dg.target)
                            .frame(width: dg.startFrame.width, height: dg.startFrame.height, alignment: .topLeading)
                            .scaleEffect(dg.settling ? 1 : 1.02)
                            .background(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color(red: 0.17, green: 0.14, blue: 0.22)))
                            .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(lanternAccent.opacity(0.62), lineWidth: 1))
                            .shadow(color: Color.black.opacity(0.52), radius: dg.settling ? 12 : 28, x: 0, y: dg.settling ? 6 : 16)
                            .position(x: dg.startFrame.midX + dg.translation.width,
                                      y: dg.startFrame.midY + dg.translation.height)
                            .allowsHitTesting(false)
                            .zIndex(40)
                    }
                }
            }
            HStack(spacing: 8) {
                StudioSmallButton(title: studio.isBusy("choices") ? "Writing\u{2026}" : "Generate choices",
                                  icon: "wand.and.stars", disabled: studio.isBusy("choices") || !studio.choicesPrereqOk) {
                    Task { await studio.generateChoices() }
                }
                StudioSmallButton(title: "+ Add choice", disabled: d.choices.count >= 4) { studio.addChoice() }
            }
            Text(studio.choicesPrereqOk ? "Choices can be generated or edited by hand." : "Available once you've filled in world, cast, player, background, and intro")
                .font(.caption2)
                .foregroundStyle(studio.choicesPrereqOk ? Color(red: 0.55, green: 0.9, blue: 0.7) : Color(red: 1.0, green: 0.56, blue: 0.56))
                .frame(maxWidth: .infinity, alignment: .center)
                .multilineTextAlignment(.center)
        }
    }

    private func choiceRowView(_ idx: Int, _ c: StudioChoice, displayIndex: Int) -> some View {
        StudioChoiceRow(
            index: idx, total: d.choices.count, text: c.text, useDice: c.useDice,
            onText: { studio.updateChoice(index: idx, text: $0) },
            onDice: { studio.updateChoice(index: idx, useDice: $0) },
            onDragChanged: { value in choiceDragChanged(idx, c, value) },
            onDragEnded: { value in choiceDragEnded(idx, value) },
            onDelete: { studio.deleteChoice(index: idx) },
            titleNumber: displayIndex)
        .background(GeometryReader { geo in
            Color.clear.preference(key: StudioChoiceFrameKey.self,
                                   value: [idx: geo.frame(in: .named("choicesList"))])
        })
    }

    private func choiceDragChanged(_ idx: Int, _ c: StudioChoice, _ value: DragGesture.Value) {
        if choiceDrag == nil {
            guard let frame = choiceFrames[idx] else { return }
            choiceDrag = StudioChoiceDragState(original: idx, target: idx, text: c.text, useDice: c.useDice,
                                              translation: value.translation, startFrame: frame, settling: false)
        }
        guard let cur = choiceDrag, !cur.settling else { return }
        choiceDrag?.translation = value.translation
        let ghostCenterY = cur.startFrame.midY + (value.location.y - value.startLocation.y)
        let others = d.choices.indices.filter { $0 != cur.original }
        var target = others.count
        for (pos, oi) in others.enumerated() {
            if let f = choiceFrames[oi], ghostCenterY < f.midY { target = pos; break }
        }
        if target != cur.target {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) { choiceDrag?.target = target }
        }
    }

    private func choiceDragEnded(_ idx: Int, _ value: DragGesture.Value) {
        guard let dg = choiceDrag, dg.original == idx, !dg.settling else { return }
        let finalFrame = choiceFrames[-1] ?? dg.startFrame.offsetBy(dx: dg.translation.width, dy: dg.translation.height)
        let target = max(0, min(d.choices.count - 1, dg.target))
        let dx = finalFrame.midX - dg.startFrame.midX
        let dy = finalFrame.midY - dg.startFrame.midY
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            if target != dg.original { studio.moveChoice(from: dg.original, to: target) }
            choiceDrag?.translation = CGSize(width: dx, height: dy)
            choiceDrag?.settling = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            if choiceDrag?.settling == true { choiceDrag = nil }
        }
    }
}

struct StudioChoiceRow: View {
    let index: Int
    let total: Int
    let text: String
    let useDice: Bool
    let onText: (String) -> Void
    let onDice: (Bool) -> Void
    let onDragChanged: (DragGesture.Value) -> Void
    let onDragEnded: (DragGesture.Value) -> Void
    let onDelete: () -> Void
    var titleNumber: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "circle.grid.2x2.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.62))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 2, coordinateSpace: .named("choicesList"))
                        .onChanged(onDragChanged)
                        .onEnded(onDragEnded))
                    .accessibilityLabel("Move choice")
                Text("Choice \((titleNumber ?? index) + 1)").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.82))
                Spacer()
                Button(action: onDelete) { Image(systemName: "trash").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.68))
            }
            .foregroundStyle(.white.opacity(0.75))
            StudioTextArea(placeholder: "e.g. *Smiles slightly at his words, meeting his eyes.* Thanks, I had fun too.",
                           text: Binding(get: { text }, set: { onText($0) }), minHeight: 54, maxChars: 200)
            HStack {
                Text("Use dice").font(.caption2).foregroundStyle(.white.opacity(0.72))
                Spacer()
                Toggle("", isOn: Binding(get: { useDice }, set: { onDice($0) }))
                    .labelsHidden().tint(lanternAccent)
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.035)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

// MARK: - About tab

struct StudioAboutTabView: View {
    @ObservedObject var studio: StudioController
    let accent: Color
    @State private var tagText = ""

    private var d: StudioDraft { studio.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            aboutFields
            coverBlock
        }
    }

    private var aboutFields: some View {
        StudioCard {
            StudioHeader(title: "Intro")
            StudioSmallButton(title: studio.isBusy("about") ? "Writing\u{2026}" : "Generate all intro text at once",
                              icon: "wand.and.stars", disabled: studio.isBusy("about")) {
                Task { await studio.generateAbout() }
            }
            StudioLabel(text: "Title")
            StudioCounterField(placeholder: "Enter a title",
                               text: Binding(get: { studio.draft.title }, set: { studio.draft.title = String($0.prefix(40)) }), maxChars: 40)
            StudioLabel(text: "One-line intro")
            StudioCounterField(placeholder: "Write a short sentence that shows the charm of your plot",
                               text: Binding(get: { studio.draft.oneLineIntro }, set: { studio.draft.oneLineIntro = String($0.prefix(80)) }), maxChars: 80)
            StudioLabel(text: "Detailed intro")
            StudioTextArea(placeholder: "Describe in detail so players can immerse in the plot",
                           text: Binding(get: { studio.draft.detailedIntro }, set: { studio.draft.detailedIntro = String($0.prefix(1000)) }),
                           minHeight: 130, maxChars: 1000)
            StudioLabel(text: "Hashtags", hint: "\(d.hashtags.count)/10")
            if !d.hashtags.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 80), spacing: 6, alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(Array(d.hashtags.enumerated()), id: \.offset) { idx, tag in
                        HStack(spacing: 4) {
                            Text("#\(tag)").font(.caption2).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                            Button { studio.removeHashtag(index: idx) } label: {
                                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.55))
                            }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                    }
                }
            }
            HStack(spacing: 6) {
                TextField("Add a hashtag", text: $tagText)
                    .font(.footnote).foregroundStyle(.white)
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .glassField(radius: 10)
                    .onSubmit { addTag() }
                StudioSmallButton(title: "+ Add", filled: true, disabled: d.hashtags.count >= 10) { addTag() }
                    .frame(width: 74)
            }
        }
    }

    private func addTag() {
        let raw = tagText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !raw.isEmpty { studio.addHashtag(raw) }
        tagText = ""
    }

    private var coverBlock: some View {
        StudioCard {
            StudioHeader(title: "Cover image")
            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05))
                    if let img = studioRefImage(d.coverImage, maxPixel: 520) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        VStack(spacing: 5) {
                            Image(systemName: "photo").font(.title2).foregroundStyle(.white.opacity(0.5))
                            Text("3:4 cover").font(.caption2).foregroundStyle(.white.opacity(0.45))
                        }
                    }
                }
                .frame(width: 165, height: 220)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                if !d.title.trimmingCharacters(in: .whitespaces).isEmpty {
                    Text("Add a 3:4 ratio image to represent your plot.")
                        .font(.caption2).foregroundStyle(.white.opacity(0.52))
                        .multilineTextAlignment(.center)
                } else {
                    Text("Enter a title to use this cover image")
                        .font(.caption2).foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.56))
                }
                HStack(spacing: 8) {
                    StudioSmallButton(title: "Upload\u{2026}", disabled: d.title.trimmingCharacters(in: .whitespaces).isEmpty || studio.isBusy("photo")) {
                        studio.photoTarget = .cover
                    }
                    StudioSmallButton(title: studio.isBusy("cover") ? "Painting\u{2026}" : "Paint with AI",
                                      disabled: d.title.trimmingCharacters(in: .whitespaces).isEmpty || studio.isBusy("cover")) {
                        Task { await studio.paintCover() }
                    }
                    if !d.coverImage.isEmpty {
                        StudioSmallButton(title: "Remove", filled: false) { studio.draft.coverImage = "" }
                    }
                }
            }
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Play settings tab

struct StudioSettingsTabView: View {
    @ObservedObject var studio: StudioController
    let accent: Color
    @Binding var textEngine: String

    private var d: StudioDraft { studio.draft }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            creationOptions
            playMethod
            placement
            roleplayStyle
            storyArt
        }
    }

    private var creationOptions: some View {
        StudioCard {
            StudioHeader(title: "Creation options")
            StudioToggleRow(title: "Available on your local network",
                sub: "Play this story on your iPhone and other devices signed in to this PC over your own Wi-Fi. Nothing is published to the internet.",
                isOn: Binding(get: { studio.draft.playSettings.shareLan }, set: { studio.draft.playSettings.shareLan = $0 }), accent: accent)
        }
    }

    private var playMethod: some View {
        StudioCard {
            StudioHeader(title: "Play method")
            StudioLabel(text: "Default input mode")
            HStack(spacing: 8) {
                segment("Choices", d.playSettings.inputMode == "choices", accent) { studio.setInputMode("choices") }
                segment("Free text", d.playSettings.inputMode == "free", accent) { studio.setInputMode("free") }
            }
            Text(d.playSettings.inputMode == "choices" ? "Players pick from suggested choices first, with free text one tap away." : d.playSettings.inputMode == "free" ? "Players type freely; suggestions stay out of the way." : "Choose how players will respond.")
                .font(.caption2).foregroundStyle(.white.opacity(0.56))
            Divider().overlay(Color.white.opacity(0.08))
            StudioToggleRow(title: "AI input assist",
                sub: "AI polishes the player's input and shows the playable character image alongside.",
                isOn: Binding(get: { studio.draft.playSettings.inputAssist }, set: { studio.draft.playSettings.inputAssist = $0 }), accent: accent)
            VStack(alignment: .leading, spacing: 6) {
                ForEach(StudioSettingsTabView.featureRows.indices, id: \.self) { i in
                    let row = StudioSettingsTabView.featureRows[i]
                    StudioToggleRow(title: row.0, sub: row.1,
                        isOn: Binding(get: { studio.draft.playSettings[keyPath: row.2] },
                                      set: { studio.draft.playSettings[keyPath: row.2] = $0 }), accent: accent)
                }
            }
        }
    }

    static let featureRows: [(String, String, WritableKeyPath<StudioPlaySettings, Bool>)] = [
        ("Dice event", "At key moments, players roll the dice themselves. The result decides whether they succeed.", \.diceEvent),
        ("Messages", "Players can message characters on Lantern's phone during play.", \.messages),
        ("Ending", "Adds an ending card and epilogue when the story reaches its conclusion.", \.ending),
        ("Peek into Dreams", "Peek into a sleeping character's dreams. Events in dreams do not become real events in the main story.", \.dreams),
        ("Character diary", "Read the diary pages characters leave behind during play.", \.diary),
        ("Relationships", "See how the characters' relationships shift as the story unfolds.", \.relationships),
        ("Live chat", "A playful broadcast-style viewer chat overlay for special scene moments.", \.liveChat),
        ("Lantern feed", "Characters share in-world posts between scenes.", \.socialFeed),
        ("Story stickers", "Turn part of a chat the player picks into a collectible sticker.", \.stickers),
        ("Event cuts", "Show special story moments as illustrations and collect them in the gallery.", \.eventCuts),
        ("Phone Peek", "Peek at a character's phone: call logs, notes, wallet and search history generated from the story.", \.phonePeek),
        ("Anonymous Board", "Load new posts and comments generated from the board name and your world.", \.anonymousBoard),
        ("Status window", "Shows location, weather, money, condition, mood, pose, goal and inner thought.", \.statusWindow),
        ("Calendar & time", "Keeps the story's current date and time visible at the top of the screen.", \.calendarTime),
        ("Quests", "AI adds and completes goals as the story unfolds. Players can remove goals they no longer want to pursue.", \.quests),
        ("Timed responses", "In tense scenes, the AI puts a time limit on your reply. If time runs out, the story moves on without you.", \.timedResponses),
        ("Sudden events", "In tense scenes the AI opens a gauge event. Reach the goal within the turn limit for success.", \.suddenEvents),
    ]

    private var placement: some View {
        let hasChars = !studio.draft.characters.isEmpty || !studio.draft.playerCharacters.isEmpty
        return StudioCard {
            StudioHeader(title: "Character placement")
            StudioLabel(text: "Character display")
            HStack(spacing: 8) {
                displayButton("One at a time", icon: "person.fill", "one")
                displayButton("Two together", icon: "person.2.fill", "two")
            }
            Text(hasChars ? "Choose how characters appear on screen" : "Add a character to choose how they appear on screen")
                .font(.caption2).foregroundStyle(.white.opacity(0.56))
            StudioLabel(text: "Character size", hint: "\(d.playSettings.characterSize)%")
            Slider(value: Binding(get: { Double(studio.draft.playSettings.characterSize) },
                                  set: { studio.draft.playSettings.characterSize = Int($0) }),
                   in: 20...100, step: 5,
                   onEditingChanged: { editing in studio.draggingSlider = editing })
                .tint(accent)
        }
        .disabled(!hasChars)
        .opacity(hasChars ? 1 : 0.45)
    }

    private var roleplayStyle: some View {
        StudioCard {
            StudioHeader(title: "Roleplay style")
            Text("How the narrator tells your story").font(.caption2).foregroundStyle(.white.opacity(0.55))
            rpPick("Narration voice", Binding(get: { studio.draft.roleplayStyle.pov }, set: { studio.draft.roleplayStyle.pov = $0 }),
                   [("second", "Second person (you)"), ("first", "First person (I)"), ("third", "Third person (he/she/they)")])
            rpPick("Tense", Binding(get: { studio.draft.roleplayStyle.tense }, set: { studio.draft.roleplayStyle.tense = $0 }),
                   [("present", "Present"), ("past", "Past")])
            rpPick("Beat length", Binding(get: { studio.draft.roleplayStyle.length }, set: { studio.draft.roleplayStyle.length = $0 }),
                   [("auto", "Auto"), ("short", "Short"), ("medium", "Medium"), ("long", "Long")])
            rpPick("Emphasis", Binding(get: { studio.draft.roleplayStyle.emphasis }, set: { studio.draft.roleplayStyle.emphasis = $0 }),
                   [("balanced", "Balanced"), ("dialogue", "Dialogue"), ("action", "Action")])
            rpPick("Pacing", Binding(get: { studio.draft.roleplayStyle.pacing }, set: { studio.draft.roleplayStyle.pacing = $0 }),
                   [("normal", "Normal"), ("slow", "Slow"), ("fast", "Fast")])
            rpPick("Difficulty", Binding(get: { studio.draft.roleplayStyle.difficulty }, set: { studio.draft.roleplayStyle.difficulty = $0 }),
                   [("normal", "Normal"), ("easy", "Easy"), ("hard", "Hard")])
            StudioLabel(text: "Genre / tone flavour", hint: "optional")
            StudioCounterField(placeholder: "e.g. gothic mystery, cosy fantasy",
                               text: Binding(get: { studio.draft.roleplayStyle.genre }, set: { studio.draft.roleplayStyle.genre = String($0.prefix(120)) }), maxChars: 120)
            StudioLabel(text: "Narrator voice", hint: "optional")
            StudioCounterField(placeholder: "e.g. wry, intimate, lyrical",
                               text: Binding(get: { studio.draft.roleplayStyle.voice }, set: { studio.draft.roleplayStyle.voice = String($0.prefix(120)) }), maxChars: 120)
        }
    }

    private var storyArt: some View {
        StudioCard {
            StudioHeader(title: "Story art & model")
            StudioLabel(text: "Art style")
            Menu {
                ForEach(Array(studio.library.artStyles.enumerated()), id: \.offset) { item in
                    Button(StoryLogic.str(item.element["label"])) { studio.draft.style = StoryLogic.str(item.element["id"]) }
                }
            } label: {
                menuBoxLabel(studio.currentStyleLabel)
            }
            StudioLabel(text: "Tone", hint: "optional")
            Menu {
                ForEach(StudioTone.options, id: \.v) { t in
                    Button(t.label) { studio.draft.tone = t.v }
                }
            } label: {
                menuBoxLabel(StudioTone.options.first(where: { $0.v == studio.draft.tone })?.label ?? "Auto \u{2014} fit the setting")
            }
            StudioLabel(text: "Story model")
            Menu {
                Button("Auto \u{2014} this phone (on-device)") { textEngine = "phone" }
                Button("PC over Wi-Fi") { textEngine = "pc" }
            } label: {
                menuBoxLabel(textEngine == "pc" ? "PC over Wi-Fi" : "Auto \u{2014} this phone")
            }
            Text(textEngine == "pc" ? "Beats are written by your PC's model over Wi-Fi; falls back to the phone if the PC is off."
                                    : "Beats are written on this phone with the downloaded model. Pick PC over Wi-Fi for speed at home.")
                .font(.caption2).foregroundStyle(.white.opacity(0.55))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func menuBoxLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.75)
            Spacer(minLength: 0)
            Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.65))
        }
        .padding(.horizontal, 11).padding(.vertical, 10)
        .glassField(radius: 11)
    }

    private func segment(_ label: String, _ on: Bool, _ accent: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.footnote.weight(.semibold))
                .foregroundStyle(on ? .white : .white.opacity(0.55))
                .frame(maxWidth: .infinity).padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 11).fill(on ? accent.opacity(0.22) : Color.white.opacity(0.045)))
                .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on ? accent.opacity(0.65) : Color.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func displayButton(_ label: String, icon: String, _ value: String) -> some View {
        let on = studio.draft.playSettings.characterDisplay == value
        return Button { studio.setCharacterDisplay(value) } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.footnote.weight(.semibold))
                Text(label).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(on ? .white : .white.opacity(0.56))
            .frame(maxWidth: .infinity).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11).fill(on ? accent.opacity(0.22) : Color.white.opacity(0.045)))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(on ? accent.opacity(0.65) : Color.white.opacity(0.10), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private func rpPick(_ label: String, _ sel: Binding<String>, _ options: [(v: String, label: String)]) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
            Spacer(minLength: 4)
            Menu {
                ForEach(Array(options.enumerated()), id: \.offset) { item in
                    Button(item.element.label) { sel.wrappedValue = item.element.v }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(options.first(where: { $0.v == sel.wrappedValue })?.label ?? sel.wrappedValue)
                        .font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.72)
                    Image(systemName: "chevron.down").font(.system(size: 9)).foregroundStyle(.white.opacity(0.62))
                }
                .padding(.horizontal, 9).padding(.vertical, 8)
                .glassField(radius: 9)
            }
            .frame(maxWidth: 190)
        }
    }
}

struct StudioToggleRow: View {
    let title: String
    let sub: String
    @Binding var isOn: Bool
    let accent: Color

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.55)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: $isOn).labelsHidden().tint(accent)
        }
        .padding(.vertical, 3)
    }
}

extension StudioController {
    var currentStyleLabel: String {
        let styles = library.artStyles
        if let hit = styles.first(where: { StoryLogic.str($0["id"]) == draft.style }) { return StoryLogic.str(hit["label"]) }
        return StoryLogic.str(styles.first?["label"] ?? "Art style")
    }
}
