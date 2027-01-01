import SwiftUI

/// Story direction editor (iOS parity with PC's Edit details -> Story direction):
/// roleplay style, lorebook entries, sudden event (timed goal + gauge) and event-cut rules.
struct StoryDirectionView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var pov = "second"
    @State private var tense = "present"
    @State private var length = "auto"
    @State private var emphasis = "balanced"
    @State private var pacing = "normal"
    @State private var difficulty = "normal"
    @State private var genre = ""
    @State private var voice = ""
    @State private var loreText = ""
    @State private var seOn = false
    @State private var seGoal = ""
    @State private var seName = "Progress"
    @State private var seStart = "0"
    @State private var seTarget = "100"
    @State private var seTurns = "5"
    @State private var cutRulesText = ""
    @State private var loaded = false

    var body: some View {
        ZStack {
            GlassSheetBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    section("ROLEPLAY STYLE") {
                        choice("Narration voice", $pov, ["second", "first", "third"])
                        choice("Tense", $tense, ["present", "past"])
                        choice("Beat length", $length, ["auto", "short", "medium", "long"])
                        choice("Emphasis", $emphasis, ["balanced", "dialogue", "action"])
                        choice("Pacing", $pacing, ["normal", "slow", "fast"])
                        choice("Difficulty", $difficulty, ["normal", "easy", "hard"])
                        labelledField("Genre / tone flavour", $genre, "e.g. gothic mystery")
                        labelledField("Narrator voice", $voice, "e.g. wry, intimate, lyrical")
                    }
                    section("LOREBOOK") {
                        Text("One entry per line: Name | keyword1, keyword2 | world fact. Entries are sent to the model only when their keywords appear in the scene or your action.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                        editor($loreText, minHeight: 120)
                    }
                    section("SUDDEN EVENT") {
                        Toggle(isOn: $seOn) {
                            Text("Sudden event (timed hidden goal with a visible gauge)")
                                .font(.footnote).foregroundStyle(.white.opacity(0.85))
                        }
                        .tint(lanternAccent)
                        labelledField("Goal", $seGoal, "e.g. Escape the collapsing mine")
                        labelledField("Gauge name", $seName, "Progress")
                        HStack(spacing: 8) {
                            numberField("Start", $seStart)
                            numberField("Target", $seTarget)
                            numberField("Turns", $seTurns)
                        }
                        if !suddenNote.isEmpty {
                            Text(suddenNote)
                                .font(.caption2).foregroundStyle(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    section("EVENT CUT RULES") {
                        Text("One per line: keyword | brief. A beat matching the keyword paints a collectible event cut.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.5))
                            .fixedSize(horizontal: false, vertical: true)
                        editor($cutRulesText, minHeight: 80)
                    }
                    Button {
                        save()
                    } label: {
                        Text("Save direction").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.white)
                    .accessibilityIdentifier("direction-save")
                }
                .padding(16)
                .dismissKeyboardOnTap()
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle("Story direction")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: load)
    }

    private var suddenNote: String {
        guard let se = player.story["sudden_event"] as? [String: Any], !StoryLogic.str(se["goal"]).isEmpty else { return "" }
        let status = StoryLogic.str(se["status"]).isEmpty ? "active" : StoryLogic.str(se["status"])
        if status == "active" {
            return "In progress: \(StoryLogic.str(se["gauge_name"])) \(StoryLogic.intVal(se["current"]) ?? 0)/\(StoryLogic.intVal(se["target"]) ?? 100), \(StoryLogic.intVal(se["turns_left"]) ?? 0) turns left. Saving unchanged keeps the result; editing restarts it."
        }
        return "Resolved: \(status). Saving unchanged keeps this result; editing restarts it."
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let rp = StoryLogic.normalizeRoleplayStyle(player.story["roleplay_style"])
        pov = rp["pov"] ?? "second"
        tense = rp["tense"] ?? "present"
        length = rp["length"] ?? "auto"
        emphasis = rp["emphasis"] ?? "balanced"
        pacing = rp["pacing"] ?? "normal"
        difficulty = rp["difficulty"] ?? "normal"
        genre = rp["genre"] ?? ""
        voice = rp["voice"] ?? ""
        let lore = StoryLogic.normalizeLorebook(player.story["lorebook"])
        loreText = lore.map { e -> String in
            let name = StoryLogic.str(e["name"])
            let keys = (e["keys"] as? [Any] ?? []).map { StoryLogic.str($0) }.joined(separator: ", ")
            return name + " | " + keys + " | " + StoryLogic.str(e["content"])
        }.joined(separator: "\n")
        let se = (player.story["sudden_event"] as? [String: Any]) ?? [:]
        seOn = !StoryLogic.str(se["goal"]).isEmpty
        seGoal = StoryLogic.str(se["goal"])
        seName = StoryLogic.str(se["gauge_name"]).isEmpty ? "Progress" : StoryLogic.str(se["gauge_name"])
        seStart = String(StoryLogic.intVal(se["start"]) ?? 0)
        seTarget = String(StoryLogic.intVal(se["target"]) ?? 100)
        seTurns = String(StoryLogic.intVal(se["turns"]) ?? 5)
        let rules = (player.story["event_cut_rules"] as? [Any] ?? []).map { StoryLogic.str($0) }.filter { !$0.isEmpty }
        cutRulesText = rules.joined(separator: "\n")
    }

    private func save() {
        var lore: [[String: Any]] = []
        for raw in loreText.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }
            let parts = line.components(separatedBy: "|")
            let name = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let keys = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let content = parts.count > 2 ? parts[2...].joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if content.isEmpty { continue }
            lore.append(["name": name, "keys": keys, "content": content, "enabled": true])
        }
        let se: [String: Any] = [
            "enabled": seOn, "goal": seGoal, "gauge_name": seName,
            "start": Int(seStart.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0,
            "target": Int(seTarget.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 100,
            "turns": Int(seTurns.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 5,
        ]
        let rules = cutRulesText.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        player.updateDirection(roleplayStyle: [
            "pov": pov, "tense": tense, "length": length, "emphasis": emphasis,
            "pacing": pacing, "difficulty": difficulty, "genre": genre, "voice": voice,
        ], lorebook: lore, suddenEvent: se, eventCutRules: rules)
        dismiss()
    }

    private func section<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.05)))
    }

    private func choice(_ label: String, _ sel: Binding<String>, _ opts: [String]) -> some View {
        HStack {
            Text(label).font(.footnote).foregroundStyle(.white.opacity(0.85))
            Spacer()
            Picker(label, selection: sel) {
                ForEach(opts, id: \.self) { o in Text(o.capitalized).tag(o) }
            }
            .pickerStyle(.menu)
            .tint(lanternAccent)
        }
    }

    private func labelledField(_ label: String, _ text: Binding<String>, _ placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            TextField(placeholder, text: text)
                .textInputAutocapitalization(.never)
                .padding(9)
                .glassField(radius: 10)
                .foregroundStyle(.white)
        }
    }

    private func numberField(_ label: String, _ text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            TextField(label, text: text)
                .keyboardType(.numberPad)
                .padding(9)
                .glassField(radius: 10)
                .foregroundStyle(.white)
        }
    }

    private func editor(_ text: Binding<String>, minHeight: CGFloat) -> some View {
        TextEditor(text: text)
            .frame(minHeight: minHeight)
            .scrollContentBackground(.hidden)
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
            .foregroundStyle(.white)
            .font(.footnote)
    }
}
