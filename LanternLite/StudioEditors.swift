import SwiftUI
import PhotosUI
import UIKit

@MainActor
private func refImage(_ ref: String, maxPixel: CGFloat = 520) -> UIImage? {
    ImageStore.uiImage(ref: ref, maxPixel: maxPixel)
}

struct StudioTopBar: View {
    let title: String
    let trailing: String
    let onBack: () -> Void
    let onConfirm: () -> Void
    var confirmEnabled: Bool = true

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.white.opacity(0.10)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Text(title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
            if !trailing.isEmpty {
                Text(trailing)
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
            }
            Button(action: onConfirm) {
                Text("Confirm")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white.opacity(confirmEnabled ? 0.95 : 0.4))
                    .padding(.horizontal, 13).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(lanternAccent.opacity(confirmEnabled ? 0.88 : 0.35)))
            }
            .buttonStyle(.plain)
            .disabled(!confirmEnabled)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.035))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
    }
}

private func editorBackground() -> some View {
    LinearGradient(colors: [Color(red: 0.075, green: 0.075, blue: 0.105), Color(red: 0.045, green: 0.045, blue: 0.065)],
                   startPoint: .top, endPoint: .bottom).ignoresSafeArea()
}

// MARK: - Character editor

struct StudioCharacterEditorView: View {
    @ObservedObject var studio: StudioController
    @State private var photoItem: PhotosPickerItem?

    private var e: StudioCharEditor? { studio.charEditor }

    private var pickerShown: Binding<Bool> {
        Binding(get: {
            if let t = studio.photoTarget {
                switch t { case .character, .expression(_): return true; default: return false }
            }
            return false
        }, set: { if !$0 { studio.photoTarget = nil } })
    }

    var body: some View {
        ZStack {
            editorBackground()
            VStack(spacing: 0) {
                StudioTopBar(title: e?.data.name.isEmpty == false ? (e?.data.name ?? "Character") : "Character",
                             trailing: editorCount,
                             onBack: { studio.charEditor = nil },
                             onConfirm: { studio.confirmCharEditor() },
                             confirmEnabled: !studio.isBusy("charImage") && !studio.isBusy("expr") && !studio.isBusy("photo"))
                ScrollView {
                    if let ce = e {
                        VStack(alignment: .leading, spacing: 12) {
                            infoSection(ce)
                            outfitSection(ce)
                            expressionSection(ce)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 12)
                        .padding(.bottom, 30)
                        .dismissKeyboardOnTap()
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .preferredColorScheme(.dark)
        .lanternSwipe(onBack: { studio.charEditor = nil })
        .photosPicker(isPresented: pickerShown, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            let target = studio.photoTarget ?? .character
            photoItem = nil
            Task { await studio.handlePickedPhoto(item, target: target) }
        }
    }

    private var editorCount: String {
        guard let ce = e else { return "0/10" }
        let listCount = ce.kind == .characters ? studio.draft.characters.count : studio.draft.playerCharacters.count
        let n = ce.index >= 0 ? ce.index + 1 : min(listCount + 1, 10)
        return "\(n)/10"
    }

    private func infoSection(_ ce: StudioCharEditor) -> some View {
        let data = ce.data
        return StudioCard {
            Text("Character Info").font(.subheadline.weight(.bold)).foregroundStyle(.white)
            StudioSmallButton(title: studio.isBusy("charInfo") ? "Generating\u{2026}" : "Generate character info",
                              icon: "wand.and.stars", disabled: studio.isBusy("charInfo")) {
                Task { await studio.generateCharacterInfo() }
            }
            StudioLabel(text: "Name")
            StudioCounterField(placeholder: "Enter a name.", text: Binding(get: { studio.charEditor?.data.name ?? "" }, set: { studio.updateCharInfo(name: $0) }), maxChars: 40)
            StudioLabel(text: "Short description")
            StudioCounterField(placeholder: "Write a brief intro that captures the character's traits.",
                               text: Binding(get: { studio.charEditor?.data.short ?? "" }, set: { studio.updateCharInfo(short: $0) }), maxChars: 80, lines: 2)
            StudioLabel(text: "Character description")
            StudioCounterField(placeholder: "Describe speech patterns, personality, and habits for AI to reference.",
                               text: Binding(get: { studio.charEditor?.data.description ?? "" }, set: { studio.updateCharInfo(description: $0) }), maxChars: 1000, lines: 4)
            StudioLabel(text: "Appearance", hint: "optional \u{2014} guides painted sprites")
            StudioCounterField(placeholder: "e.g. silver hair, patched coat, sharp grey eyes",
                               text: Binding(get: { studio.charEditor?.data.look ?? "" }, set: { studio.updateCharInfo(look: $0) }), maxChars: 300, lines: 2)
            if ce.kind == .playerCharacters {
                StudioLabel(text: "Pronouns")
                Menu {
                    ForEach(["", "she/her", "he/him", "they/them", "it/its"], id: \.self) { p in
                        Button(p.isEmpty ? "unspecified" : p) { studio.updateCharInfo(pronouns: p) }
                    }
                } label: {
                    HStack {
                        Text(data.pronouns.isEmpty ? "unspecified" : data.pronouns).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        Spacer()
                        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.white.opacity(0.6))
                    }
                    .padding(.horizontal, 11).padding(.vertical, 10)
                    .glassField(radius: 11)
                }
            }
        }
    }

    private func outfitSection(_ ce: StudioCharEditor) -> some View {
        let data = ce.data
        let of = studio.currentOutfit ?? StudioOutfit()
        let hasImg = !of.image.isEmpty
        let busy = studio.isBusy("charImage") || studio.isBusy("expr") || studio.isBusy("photo")
        return StudioCard {
            Text("Character image").font(.subheadline.weight(.bold)).foregroundStyle(.white)
            HStack(alignment: .center, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(data.outfits.enumerated()), id: \.element.id) { idx, o in
                            Button {
                                studio.charEditor?.outfitIdx = idx
                            } label: {
                                Text(o.name.isEmpty ? "Default outfit" : o.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(ce.outfitIdx == idx ? .white : .white.opacity(0.52))
                                    .padding(.horizontal, 8).padding(.vertical, 7)
                                    .overlay(alignment: .bottom) {
                                        Rectangle().fill(ce.outfitIdx == idx ? lanternAccent : Color.clear).frame(height: 2)
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Button {
                    studio.addOutfit()
                } label: {
                    Text("+ Add outfit (\(data.outfits.count)/10)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white.opacity(data.outfits.count >= 10 ? 0.4 : 0.9))
                        .padding(.horizontal, 9).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .disabled(data.outfits.count >= 10)
            }
            StudioLabel(text: "Outfit name")
            StudioCounterField(placeholder: "e.g. Casual wear, pajamas",
                               text: Binding(get: { studio.currentOutfit?.name ?? "" }, set: { studio.updateOutfit(name: $0) }), maxChars: 20)
            if data.outfits.count > 1 {
                Text("When there are two or more outfits, give them names that distinguish them.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.5))
            }
            StudioLabel(text: "Outfit description")
            StudioCounterField(placeholder: "e.g. Red pleated skirt. Worn when going to school.",
                               text: Binding(get: { studio.currentOutfit?.description ?? "" }, set: { studio.updateOutfit(description: $0) }), maxChars: 60, lines: 2)
            Text("Write what the outfit is and when it is worn. The AI uses this description to choose and dress the character in an outfit that fits the situation. (Required when another outfit is added.)")
                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
            ZStack {
                RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.045))
                if let img = refImage(of.image) {
                    Image(uiImage: img).resizable().scaledToFit()
                } else {
                    VStack(spacing: 5) {
                        Image(systemName: "person.crop.rectangle").font(.title2).foregroundStyle(.white.opacity(0.45))
                        Text("Add a full-body image of this character.").font(.caption).foregroundStyle(.white.opacity(0.72))
                        Text("Upload or paint with AI").font(.caption2).foregroundStyle(.white.opacity(0.48))
                    }
                    .multilineTextAlignment(.center).padding(10)
                }
                if busy {
                    Color.black.opacity(0.55)
                    VStack(spacing: 7) {
                        ProgressView().tint(.white)
                        Text(studio.isBusy("charImage") ? "Painting\u{2026}" : (studio.isBusy("photo") ? "Saving\u{2026}" : studio.busyNote.isEmpty ? "Painting\u{2026}" : studio.busyNote))
                            .font(.caption2.weight(.semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                    }
                }
            }
            .aspectRatio(9.0 / 16.0, contentMode: .fit)
            .frame(maxWidth: 250)
            .frame(maxWidth: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
            HStack(spacing: 7) {
                StudioSmallButton(title: "Upload\u{2026}", disabled: busy) { studio.photoTarget = .character }
                StudioSmallButton(title: studio.isBusy("charImage") ? "Painting\u{2026}" : "Paint with AI", disabled: busy) {
                    Task { await studio.paintCharacter() }
                }
                if hasImg {
                    StudioSmallButton(title: "Remove", filled: false, disabled: busy) { studio.updateOutfit(image: "") }
                }
            }
            if data.outfits.count > 1 {
                StudioSmallButton(title: "Delete outfit", filled: false, disabled: busy) { studio.removeOutfit() }
            }
        }
    }

    private func expressionSection(_ ce: StudioCharEditor) -> some View {
        let hasBase = !ce.data.primaryImage.isEmpty
        let exprBusy = studio.isBusy("expr")
        return StudioCard {
            HStack(spacing: 4) {
                Text("Expression Image").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Text("(Optional)").font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            StudioSmallButton(title: exprBusy ? (studio.busyNote.isEmpty ? "Painting\u{2026}" : studio.busyNote) : "Generate expression images",
                              icon: "wand.and.stars", disabled: exprBusy || studio.isBusy("charImage") || studio.isBusy("photo")) {
                Task { await studio.generateAllExpressions() }
            }
            if !hasBase {
                Text("Available once a base image is added")
                    .font(.caption2).foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.56))
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(StudioExpression.all, id: \.key) { item in
                    StudioExpressionCard(
                        title: item.label,
                        ref: ce.data.expressions[item.key] ?? "",
                        busy: studio.isBusy("expr:\(item.key)"),
                        disabled: exprBusy || studio.isBusy("charImage") || studio.isBusy("photo"),
                        onUpload: { studio.photoTarget = .expression(item.key) },
                        onPaint: { Task { await studio.paintCharacter(expression: item.phrase, expressionKey: item.key) } })
                }
            }
        }
    }
}

struct StudioExpressionCard: View {
    let title: String
    let ref: String
    let busy: Bool
    let disabled: Bool
    let onUpload: () -> Void
    let onPaint: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Button(action: onUpload) {
                ZStack {
                    Color.white.opacity(0.035)
                    if let img = refImage(ref) {
                        Image(uiImage: img).resizable().scaledToFill()
                    } else {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.title3.weight(.medium)).foregroundStyle(.white.opacity(0.48))
                            Text("Add image").font(.caption2).foregroundStyle(.white.opacity(0.48))
                        }
                    }
                    if busy {
                        Color.black.opacity(0.55)
                        ProgressView().tint(.white)
                    }
                }
                .frame(height: 170)
                .clipped()
            }
            .buttonStyle(.plain)
            .disabled(disabled)
            HStack(spacing: 4) {
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.white)
                Spacer(minLength: 0)
                Button(action: onPaint) {
                    Text(ref.isEmpty ? "Paint" : "Repaint")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(lanternAccent.opacity(disabled ? 0.4 : 1))
                }
                .buttonStyle(.plain)
                .disabled(disabled)
            }
            .padding(.horizontal, 8).padding(.vertical, 7)
        }
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
    }
}

// MARK: - Background editor

struct StudioBackgroundEditorView: View {
    @ObservedObject var studio: StudioController
    @State private var photoItem: PhotosPickerItem?

    private var e: StudioBgEditor? { studio.bgEditor }

    private var pickerShown: Binding<Bool> {
        Binding(get: { studio.photoTarget == .background }, set: { if !$0 { studio.photoTarget = nil } })
    }

    var body: some View {
        ZStack {
            editorBackground()
            VStack(spacing: 0) {
                StudioTopBar(title: e?.data.name.isEmpty == false ? (e?.data.name ?? "Background") : "Background",
                             trailing: bgCount,
                             onBack: { studio.bgEditor = nil },
                             onConfirm: { studio.confirmBgEditor() },
                             confirmEnabled: !studio.isBusy("bgImage") && !studio.isBusy("photo"))
                ScrollView {
                    if let be = e {
                        StudioCard {
                            StudioLabel(text: "Name")
                            StudioCounterField(placeholder: "e.g. Rain-soaked harbor at night",
                                               text: Binding(get: { studio.bgEditor?.data.name ?? "" }, set: { studio.updateBg(name: $0) }), maxChars: 40)
                            StudioLabel(text: "Description")
                            StudioCounterField(placeholder: "Describe the light, mood, architecture and details for the painter and the AI.",
                                               text: Binding(get: { studio.bgEditor?.data.description ?? "" }, set: { studio.updateBg(description: $0) }), maxChars: 300, lines: 4)
                            StudioSmallButton(title: studio.isBusy("bgSuggest") ? "Thinking\u{2026}" : "Suggest background",
                                              icon: "wand.and.stars", disabled: studio.isBusy("bgSuggest")) {
                                Task { await studio.suggestBackground() }
                            }
                            ZStack {
                                RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.045))
                                if let img = refImage(be.data.image, maxPixel: 720) {
                                    Image(uiImage: img).resizable().scaledToFill()
                                } else {
                                    VStack(spacing: 5) {
                                        Image(systemName: "mountain.2.fill").font(.title2).foregroundStyle(.white.opacity(0.45))
                                        Text("Background image").font(.caption).foregroundStyle(.white.opacity(0.72))
                                        Text("16:9 \u{00B7} upload or paint with AI").font(.caption2).foregroundStyle(.white.opacity(0.48))
                                    }
                                }
                                if studio.isBusy("bgImage") || studio.isBusy("photo") {
                                    Color.black.opacity(0.55)
                                    VStack(spacing: 7) {
                                        ProgressView().tint(.white)
                                        Text(studio.isBusy("bgImage") ? "Painting\u{2026}" : "Saving\u{2026}")
                                            .font(.caption2.weight(.semibold)).foregroundStyle(.white)
                                    }
                                }
                            }
                            .aspectRatio(16.0 / 9.0, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                            HStack(spacing: 8) {
                                StudioSmallButton(title: "Upload\u{2026}", disabled: studio.isBusy("bgImage") || studio.isBusy("photo")) { studio.photoTarget = .background }
                                StudioSmallButton(title: studio.isBusy("bgImage") ? "Painting\u{2026}" : "Paint with AI",
                                                  disabled: studio.isBusy("bgImage") || studio.isBusy("photo")) {
                                    Task { await studio.paintBackground() }
                                }
                                if !be.data.image.isEmpty {
                                    StudioSmallButton(title: "Remove", filled: false) { studio.updateBg(image: "") }
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 30)
                        .dismissKeyboardOnTap()
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
        .lanternSwipe(onBack: { studio.bgEditor = nil })
        .photosPicker(isPresented: pickerShown, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            photoItem = nil
            Task { await studio.handlePickedPhoto(item, target: .background) }
        }
    }

    private var bgCount: String {
        guard let be = e else { return "0/50" }
        let n = be.index >= 0 ? be.index + 1 : min(studio.draft.backgrounds.count + 1, 50)
        return "\(n)/50"
    }
}

// MARK: - Intro editor

struct StudioIntroEditorView: View {
    @ObservedObject var studio: StudioController

    private var totalChars: Int { (studio.introEditor?.turns ?? []).reduce(0) { $0 + $1.count } }

    var body: some View {
        ZStack {
            editorBackground()
            VStack(spacing: 0) {
                StudioTopBar(title: "Create intro",
                             trailing: "\(studio.introEditor?.turns.count ?? 0)/50 \u{00B7} \(totalChars)/3,000",
                             onBack: { studio.introEditor = nil },
                             onConfirm: { studio.confirmIntroEditor() })
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        StudioSmallButton(title: studio.isBusy("intro") ? "Writing\u{2026}" : "Generate intro",
                                          icon: "wand.and.stars", disabled: studio.isBusy("intro") || !studio.introPrereqOk) {
                            Task { await studio.generateIntro() }
                        }
                        if let ie = studio.introEditor {
                            VStack(spacing: 8) {
                                ForEach(Array(ie.turns.enumerated()), id: \.offset) { idx, t in
                                    StudioIntroTurnEditor(index: idx, total: ie.turns.count, text: t,
                                        onText: { studio.updateIntroTurn(index: idx, text: $0) },
                                        onUp: { studio.moveIntroTurn(index: idx, up: true) },
                                        onDown: { studio.moveIntroTurn(index: idx, up: false) },
                                        onDelete: { studio.removeIntroTurn(index: idx) })
                                }
                            }
                            StudioSmallButton(title: "+ Add turn",
                                              disabled: ie.turns.count >= 50 || totalChars >= 3000) {
                                studio.addIntroTurn()
                            }
                            Text("Up to 50 short turns and 3,000 characters. Turn order becomes the planned opening of your story.")
                                .font(.caption2).foregroundStyle(.white.opacity(0.5))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 30)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
        .lanternSwipe(onBack: { studio.introEditor = nil })
    }
}

struct StudioIntroTurnEditor: View {
    let index: Int
    let total: Int
    let text: String
    let onText: (String) -> Void
    let onUp: () -> Void
    let onDown: () -> Void
    let onDelete: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Turn \(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.78))
                Spacer()
                Button(action: onUp) { Image(systemName: "arrow.up").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26) }.buttonStyle(.plain).disabled(index == 0).opacity(index == 0 ? 0.3 : 0.7)
                Button(action: onDown) { Image(systemName: "arrow.down").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26) }.buttonStyle(.plain).disabled(index == total - 1).opacity(index == total - 1 ? 0.3 : 0.7)
                Button(action: onDelete) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).frame(width: 26, height: 26) }.buttonStyle(.plain).foregroundStyle(.white.opacity(0.68))
            }
            .foregroundStyle(.white.opacity(0.75))
            StudioTextArea(placeholder: "A short moment in the opening sequence\u{2026}",
                           text: Binding(get: { text }, set: { onText($0) }), minHeight: 58, maxChars: 600)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}

// MARK: - Pick from NPC characters

struct StudioPickNPCView: View {
    @ObservedObject var studio: StudioController
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            editorBackground()
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Button { studio.showPickNPC = false } label: {
                        Image(systemName: "chevron.left").font(.footnote.weight(.bold))
                            .foregroundStyle(.white.opacity(0.9)).frame(width: 34, height: 34)
                            .background(Circle().fill(Color.white.opacity(0.10)))
                    }.buttonStyle(.plain)
                    Text("Pick from characters").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                    Spacer()
                    Button { studio.showPickNPC = false } label: {
                        Text("Done").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 13).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 10).fill(lanternAccent.opacity(0.85)))
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .overlay(alignment: .bottom) { Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1) }
                ScrollView {
                    if studio.draft.characters.isEmpty {
                        Text("Add an NPC character first, then pick them here as a playable character.")
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                            .padding(24)
                    } else {
                        VStack(spacing: 8) {
                            ForEach(Array(studio.draft.characters.enumerated()), id: \.element.id) { idx, c in
                                StudioPickRow(character: c, added: studio.draft.playerCharacters.contains(where: { $0.name.lowercased() == c.name.lowercased() }),
                                              disabled: studio.draft.playerCharacters.count >= 10) {
                                    studio.copyNPCToPlayer(index: idx)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 30)
                    }
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.large])
        .presentationDragIndicator(.hidden)
        .presentationBackground(Color(red: 0.075, green: 0.075, blue: 0.105))
        .lanternSwipe(onBack: { dismiss() })
    }
}

struct StudioPickRow: View {
    let character: StudioCharacter
    let added: Bool
    let disabled: Bool
    let onAdd: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.07))
                if let img = refImage(character.primaryImage, maxPixel: 140) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Text(String(character.name.prefix(1)).uppercased())
                        .font(.footnote.weight(.bold)).foregroundStyle(.white.opacity(0.65))
                }
            }
            .frame(width: 42, height: 52).clipShape(RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(character.name).font(.footnote.weight(.semibold)).foregroundStyle(.white)
                Text(character.short.isEmpty ? character.description : character.short)
                    .font(.caption2).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
            }
            Spacer(minLength: 0)
            Button(action: onAdd) {
                Text(added ? "Added" : "+ Add")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(added || disabled ? 0.4 : 0.92))
                    .padding(.horizontal, 11).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .disabled(added || disabled)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 13).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
    }
}
