import SwiftUI
import UIKit

struct NewStoryView: View {
    @ObservedObject var library: LibraryStore
    let onCreated: ([String: Any]) -> Void
    @Environment(\.dismiss) private var dismiss

    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @State private var mode = 0

    // Custom story fields
    @State private var title = ""
    @State private var charName = ""
    @State private var charRole = ""
    @State private var charLook = ""
    @State private var setting = ""
    @State private var playerRole = ""
    @State private var openingBrief = ""
    @State private var tone = ""
    @State private var styleIndex = 0
    @State private var dice = true
    @State private var phone = false
    @State private var status = false

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        Picker("Mode", selection: $mode) {
                            Text("Starter stories").tag(0)
                            Text("Custom story").tag(1)
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 8) {
                            Text("You play").font(.caption).foregroundStyle(.white.opacity(0.5))
                            TextField("Your name", text: $playerName)
                                .padding(9)
                                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.08)))
                                .foregroundStyle(.white)
                                .textInputAutocapitalization(.words)
                        }

                        if mode == 0 {
                            presetList
                        } else {
                            customForm
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("New story")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Presets

    private var presetList: some View {
        VStack(alignment: .leading, spacing: 10) {
            if library.presets.isEmpty {
                Text("No presets loaded yet. Sync from your PC to bring the 25 starter stories over.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.55))
            }
            ForEach(Array(library.presets.enumerated()), id: \.offset) { item in
                presetCard(item.element)
            }
        }
    }

    private func presetCard(_ p: [String: Any]) -> some View {
        let pid = storyString(p["id"])
        let title = storyString(p["title"])
        let tagline = storyString(p["tagline"])
        let char = p["character"] as? [String: Any] ?? [:]
        let cname = storyString(char["name"])
        let accent = Color(hex: storyString(p["accent"]))
        let coverPath = library.coverFile(pid)?.path
        let intro = library.introFor(presetID: pid, playerName: playerName)
        let imgs = library.cachedPresetCharacter(presetID: pid)
        return Button {
            if let story = StoryLogic.makePresetStory(preset: p, playerName: playerName,
                                                      introTurn: intro?.turn, introBg: intro?.bg ?? "",
                                                      characterImages: imgs) {
                onCreated(story)
                dismiss()
            }
        } label: {
            HStack(spacing: 12) {
                coverThumb(coverPath: coverPath, accent: accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    if !tagline.isEmpty {
                        Text(tagline).font(.caption).foregroundStyle(.white.opacity(0.55)).lineLimit(2)
                    }
                    if !cname.isEmpty {
                        Text("with \(cname)").font(.caption2.weight(.medium)).foregroundStyle(accent)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.3))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func coverThumb(coverPath: String?, accent: Color) -> some View {
        if let coverPath, let img = UIImage(contentsOfFile: coverPath) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 72, height: 52).clipShape(RoundedRectangle(cornerRadius: 9))
        } else {
            RoundedRectangle(cornerRadius: 9)
                .fill(accent.opacity(0.25))
                .frame(width: 72, height: 52)
                .overlay(Image(systemName: "sparkles").foregroundStyle(accent))
        }
    }

    // MARK: Custom

    private var customForm: some View {
        VStack(alignment: .leading, spacing: 12) {
            labeledField("Title", placeholder: "Story title", text: $title)
            labeledField("Lead character's name", placeholder: "e.g. Maren", text: $charName)
            labeledField("Who they are", placeholder: "personality, role in the world…", text: $charRole, lines: 3)
            labeledField("Their look", placeholder: "age, hair, eyes, outfit, colours (optional)", text: $charLook, lines: 2)
            labeledField("Setting / premise", placeholder: "Where and when does the story open?", text: $setting, lines: 4)
            labeledField("Who you play", placeholder: "a traveler who just arrived", text: $playerRole, lines: 2)
            labeledField("Opening brief (optional)", placeholder: "What should the opening scene set up?", text: $openingBrief, lines: 2)
            labeledField("Tone (optional)", placeholder: "e.g. cozy mystery, dark fantasy", text: $tone)
            stylePicker
            featureToggles
            Button {
                createCustom()
            } label: {
                Text("Create story").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
        }
    }

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("ART STYLE").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(library.artStyles.enumerated()), id: \.offset) { item in
                        let idx = item.offset
                        Button {
                            styleIndex = idx
                        } label: {
                            Text(storyString(item.element["label"]))
                                .font(.caption.weight(.medium))
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(Capsule().fill(styleIndex == idx ? lanternAccent.opacity(0.25) : Color.white.opacity(0.06)))
                                .foregroundStyle(styleIndex == idx ? lanternAccent : .white.opacity(0.7))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var featureToggles: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("FEATURES").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Toggle("Dice luck checks", isOn: $dice).tint(lanternAccent).font(.footnote)
            Toggle("Phone messages", isOn: $phone).tint(lanternAccent).font(.footnote)
            Toggle("Status HUD", isOn: $status).tint(lanternAccent).font(.footnote)
        }
    }

    private func labeledField(_ label: String, placeholder: String, text: Binding<String>, lines: Int = 1) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.45))
            TextField(placeholder, text: text, axis: lines > 1 ? Axis.vertical : Axis.horizontal)
                .lineLimit(lines > 1 ? 1...lines : 1...1)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                .foregroundStyle(.white)
                .textInputAutocapitalization(.sentences)
        }
    }

    private func createCustom() {
        let style = styleIndex < library.artStyles.count ? library.artStyles[styleIndex] : [:]
        let story = StoryLogic.makeCustomStory(
            title: title, premise: setting, charName: charName, charRole: charRole,
            playerName: playerName, playerRole: playerRole,
            artStyleID: storyString(style["id"]), artStylePrompt: storyString(style["prompt"]),
            accent: storyString(style["accent"]), palette: (style["palette"] as? [String]) ?? [],
            description: "", tone: tone, openingBrief: openingBrief, characterLook: charLook,
            features: ["dice": dice, "phone": phone, "status": status])
        onCreated(story)
        dismiss()
    }
}
