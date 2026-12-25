import SwiftUI

// MARK: - Story screen (P5 text parity UI)

struct StoryScreenView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @Binding var inStory: Bool

    @State private var actionText = ""
    @State private var showBacklog = false
    @State private var showPhone = false
    @State private var showSaves = false
    @State private var showSettings = false

    private var accent: Color { Color(hex: storyString(player.story["accent"])) }
    private var busyNow: Bool { player.busy || runner.generating || runner.loading }
    private var hasPending: Bool { player.pendingCheck != nil }
    private var trimmedInput: String { actionText.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            topBar
            hudRow
            if let beat = player.beat {
                beatView(beat)
                if player.busy {
                    writingPill
                } else if hasPending {
                    dicePanel
                } else {
                    composer
                    actionRow
                }
            } else {
                openingButton
            }
            errorArea
            statsArea
        }
        .sheet(isPresented: $showBacklog) { BacklogView(player: player) }
        .sheet(isPresented: $showPhone) { PhoneView(player: player, runner: runner) }
        .sheet(isPresented: $showSaves) { SavesView(player: player) }
        .sheet(isPresented: $showSettings) { StorySettingsView(player: player, runner: runner, inStory: $inStory) }
    }

    // MARK: Top bar + HUD

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                inStory = false
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.caption2)
                    Text("Library").font(.footnote.weight(.medium))
                }
                .foregroundStyle(accent.opacity(0.9))
            }
            .buttonStyle(.plain)
            Spacer()
            iconButton("text.alignleft", $showBacklog)
            if player.features["phone"] == true {
                iconButton("message.fill", $showPhone)
            }
            iconButton("bookmark.fill", $showSaves)
            iconButton("slider.horizontal.3", $showSettings)
        }
    }

    private func iconButton(_ name: String, _ binding: Binding<Bool>) -> some View {
        Button {
            binding.wrappedValue = true
        } label: {
            Image(systemName: name).font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: 30, height: 30)
                .background(Circle().fill(.white.opacity(0.07)))
        }
        .buttonStyle(.plain)
    }

    private var hudRow: some View {
        let cal = StoryLogic.calendarChip(player.calendar)
        let showStatus = player.features["status"] == true
        let st = player.status
        let chips = showStatus ? StoryLogic.statusKeys.compactMap { k -> (String, String)? in
            let v = st[k] ?? ""
            return v.isEmpty ? nil : (k, v)
        } : []
        return Group {
            if !cal.isEmpty || !chips.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if !cal.isEmpty {
                            chipView(icon: "clock", text: cal, tint: .white.opacity(0.78))
                        }
                        ForEach(Array(chips.enumerated()), id: \.offset) { item in
                            chipView(icon: iconFor(item.element.0), text: item.element.1, tint: accent.opacity(0.92))
                        }
                    }
                }
            }
        }
    }

    private func iconFor(_ key: String) -> String {
        switch key {
        case "location": return "mappin.and.ellipse"
        case "weather": return "cloud.sun"
        case "money": return "banknote"
        default: return "heart"
        }
    }

    private func chipView(icon: String, text: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.caption2)
            Text(text).font(.caption.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(.white.opacity(0.06)))
    }

    // MARK: Beat content

    private func beatView(_ beat: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let scene = beat["scene_name"] as? String, !scene.isEmpty {
                sceneChip(scene: scene, mood: beat["mood"] as? String)
            }
            if let arr = beat["arrive"] as? [String: Any], !storyString(arr["name"]).isEmpty {
                arrivalLine(name: storyString(arr["name"]), role: arr["role"] as? String)
            }
            if let say = beat["player_say"] as? String, !say.isEmpty {
                playerBubble(say)
            }
            if let narration = beat["narration"] as? String, !narration.isEmpty {
                narrationView(narration)
            }
            if let dialogue = beat["dialogue"] as? String, !dialogue.isEmpty {
                dialogueBubble(speaker: beat["speaker"] as? String ?? "", dialogue: dialogue)
            }
            if let res = StoryLogic.resolvedCheck(beat) {
                checkResultBadge(res)
            }
            if let texts = beat["texts"] as? [String], !texts.isEmpty {
                HStack(spacing: 5) {
                    Image(systemName: "message.fill").font(.caption2)
                    Text(texts.count == 1 ? "New text message" : "\(texts.count) new text messages").font(.caption)
                }
                .foregroundStyle(accent.opacity(0.85))
            }
            if let choices = beat["choices"] as? [String], !choices.isEmpty, !busyNow, !hasPending {
                choicesView(choices)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.04)))
    }

    private func sceneChip(scene: String, mood: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse").font(.caption2)
            Text(scene).font(.caption.weight(.medium))
            if let mood, !mood.isEmpty {
                Text("\u{00B7} \(mood)").font(.caption).foregroundStyle(.white.opacity(0.4))
            }
        }
        .foregroundStyle(accent.opacity(0.95))
    }

    private func arrivalLine(name: String, role: String?) -> some View {
        let extra = (role?.isEmpty == false) ? " \u{2014} \(role ?? "")" : ""
        return Text("\(name) enters the scene\(extra)")
            .font(.caption)
            .foregroundStyle(accent.opacity(0.85))
    }

    private func playerBubble(_ say: String) -> some View {
        HStack {
            Spacer(minLength: 28)
            Text(say)
                .font(.body)
                .foregroundStyle(.white.opacity(0.92))
                .lineSpacing(3)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 14).fill(accent.opacity(0.16)))
                .textSelection(.enabled)
        }
    }

    private func narrationView(_ narration: String) -> some View {
        Text(attributedText(narration))
            .font(.body)
            .foregroundStyle(.white.opacity(0.74))
            .lineSpacing(4)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dialogueBubble(speaker: String, dialogue: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !speaker.isEmpty {
                Text(speaker).font(.footnote.weight(.semibold)).foregroundStyle(accent)
            }
            Text(dialogue)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .lineSpacing(3)
                .textSelection(.enabled)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.07)))
    }

    private func checkResultBadge(_ res: [String: Any]) -> some View {
        HStack(spacing: 6) {
            Text("DICE \(res["roll"] ?? 0)").font(.caption2.weight(.bold)).monospacedDigit()
            Text("\u{00B7} \(storyString(res["trait"])) \(res["target"] ?? 0)+ \u{00B7} \(storyString(res["verdict"]))")
                .font(.caption)
        }
        .foregroundStyle(accent.opacity(0.9))
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(Capsule().fill(.white.opacity(0.05)))
    }

    private func choicesView(_ choices: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUGGESTED ACTIONS")
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.4))
            ForEach(choices, id: \.self) { c in
                Button {
                    actionText = ""
                    player.sendAction(c, using: runner)
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "chevron.right.2")
                            .font(.caption2)
                            .foregroundStyle(accent.opacity(0.8))
                            .padding(.top, 3)
                        Text(c)
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.82))
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 10)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
                }
                .buttonStyle(.plain)
                .disabled(busyNow)
            }
        }
    }

    // MARK: Pending dice check

    private var dicePanel: some View {
        let chk = player.pendingCheck ?? [:]
        let locked = player.lockedRoll
        return VStack(alignment: .leading, spacing: 10) {
            Text("LUCK CHECK").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(lanternAccent.opacity(0.9))
            Text(storyString(chk["reason"]))
                .font(.headline).foregroundStyle(.white)
            Text("\(storyString(chk["trait"]).isEmpty ? "Luck" : storyString(chk["trait"])) \(chk["target"] ?? 0)+ \u{00B7} roll a d6 \u{2014} one try, no re-rolls")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
            if let locked {
                HStack(spacing: 12) {
                    Text(dieFace(locked)).font(.system(size: 46)).foregroundStyle(lanternAccent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You rolled \(locked) of 6").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        Text(verdictHint(locked, target: StoryLogic.intVal(chk["target"]) ?? 0))
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Button {
                    player.resolveCheck(using: runner)
                } label: {
                    Text("See what happens").fontWeight(.semibold)
                        .frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
                .disabled(busyNow)
            } else {
                Button {
                    _ = player.rollDice()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "dice.fill")
                        Text("Roll the dice").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
                .disabled(busyNow)
            }
            if let fail = chk["fail"] as? String, !fail.isEmpty {
                Text("On failure: \(fail)").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(lanternAccent.opacity(0.08)))
    }

    private func dieFace(_ n: Int) -> String {
        switch n {
        case 1: return "\u{2680}"
        case 2: return "\u{2681}"
        case 3: return "\u{2682}"
        case 4: return "\u{2683}"
        case 5: return "\u{2684}"
        default: return "\u{2685}"
        }
    }

    private func verdictHint(_ roll: Int, target: Int) -> String {
        if roll == 6 { return "Natural 6 \u{2014} critical success" }
        if roll == 1 { return "Natural 1 \u{2014} critical failure" }
        return roll >= target ? "Success" : "Failure"
    }

    // MARK: Composer + actions

    private var composer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("What do you do or say?", text: $actionText, axis: .vertical)
                .lineLimit(1...4)
                .textInputAutocapitalization(.sentences)
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
                .foregroundStyle(.white)
            if trimmedInput.isEmpty {
                Button {
                    player.sendAction("", using: runner, isContinue: true)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "forward.fill").font(.caption2)
                        Text("Continue").font(.footnote.weight(.semibold))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 11)
                    .background(Capsule().fill(accent.opacity(0.2)))
                    .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(busyNow)
            } else {
                Button {
                    let a = trimmedInput
                    actionText = ""
                    player.sendAction(a, using: runner)
                } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 34))
                        .foregroundStyle(accent)
                }
                .buttonStyle(.plain)
                .disabled(busyNow)
                .accessibilityLabel("Send action")
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 10) {
            Button {
                player.undo()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward").font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered).tint(.white.opacity(0.65))
            .disabled(busyNow || player.turns.count <= 1)

            Button {
                player.regenerate(using: runner)
            } label: {
                Label("Regenerate", systemImage: "arrow.clockwise").font(.footnote.weight(.medium))
            }
            .buttonStyle(.bordered).tint(.white.opacity(0.65))
            .disabled(busyNow || player.turns.count < 2)

            Spacer()
        }
    }

    private var writingPill: some View {
        HStack(spacing: 8) {
            ProgressView()
            Text("Writing the next beat on your phone… (~20\u{2013}40 s)")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
        }
    }

    private var openingButton: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                player.writeOpening(using: runner)
            } label: {
                HStack {
                    if player.busy { ProgressView().tint(.black) }
                    Text(player.busy ? "Writing the opening beat…" : "Write the opening beat").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
            .disabled(busyNow)
            Text("The 9B model is writing the Lantern prompt on your phone \u{2014} this takes a bit.")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
        }
    }

    private var errorArea: some View {
        Group {
            if let err = player.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
            }
        }
    }

    private var statsArea: some View {
        Group {
            if let raw = player.rawOutput, player.beat == nil || player.error != nil {
                DisclosureGroup("Raw model output") {
                    Text(raw).font(.caption.monospaced()).foregroundStyle(.white.opacity(0.65))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.caption)
                .tint(.white.opacity(0.6))
            }
            if !player.lastStats.isEmpty {
                Text(player.lastStats).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.5))
            }
        }
    }

    /// Renders *italic* / **bold** like the site (minimal markdown).
    private func attributedText(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

// MARK: - Backlog

struct BacklogView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(player.turns.enumerated()), id: \.offset) { item in
                            turnBlock(index: item.offset + 1, turn: item.element)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Story log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func turnBlock(index: Int, turn: [String: Any]) -> some View {
        let scene = storyString(turn["scene_name"])
        let cal = StoryLogic.calendarPhrase(turn["calendar"] as? [String: Any])
        let say = storyString(turn["player_say"])
        let narr = storyString(turn["narration"])
        let speaker = storyString(turn["speaker"])
        let dlg = storyString(turn["dialogue"])
        let res = StoryLogic.resolvedCheck(turn)
        return VStack(alignment: .leading, spacing: 6) {
            Text("#\(index) \u{00B7} \(scene)\(cal.isEmpty ? "" : " \u{00B7} \(cal)")")
                .font(.caption2.weight(.semibold)).foregroundStyle(lanternAccent.opacity(0.8))
            if !say.isEmpty {
                Text(say).font(.subheadline).foregroundStyle(.white.opacity(0.9))
            }
            if !narr.isEmpty {
                Text(narr).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineSpacing(3)
            }
            if !dlg.isEmpty {
                Text("\(speaker.isEmpty ? "" : speaker + ": ")\(dlg)")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            }
            if let res {
                Text("Dice \(res["roll"] ?? 0) \u{00B7} \(storyString(res["trait"])) \(res["target"] ?? 0)+ \u{00B7} \(storyString(res["verdict"]))")
                    .font(.caption).foregroundStyle(lanternAccent.opacity(0.85))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
    }
}

// MARK: - Phone

struct PhoneView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""

    private var messages: [[String: Any]] { player.phoneMessages }
    private var charName: String { storyString(player.story["character_name"]) }

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                VStack(spacing: 0) {
                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(spacing: 8) {
                                if messages.isEmpty {
                                    Text("No messages yet. \(charName) may text you as the story goes on.")
                                        .font(.footnote).foregroundStyle(.white.opacity(0.5))
                                        .padding(.top, 30)
                                }
                                ForEach(Array(messages.enumerated()), id: \.offset) { item in
                                    bubble(item.element).id(item.offset)
                                }
                                if player.phoneBusy {
                                    HStack {
                                        ProgressView()
                                        Text("\(charName) is typing…").font(.caption).foregroundStyle(.white.opacity(0.5))
                                        Spacer()
                                    }.padding(.horizontal, 4)
                                }
                            }
                            .padding(14)
                        }
                        .onChange(of: messages.count) { _, newValue in
                            if newValue > 0 {
                                withAnimation { proxy.scrollTo(newValue - 1, anchor: .bottom) }
                            }
                        }
                    }
                    Divider().background(.white.opacity(0.1))
                    HStack(spacing: 8) {
                        TextField("Text \(charName)…", text: $draft, axis: .vertical)
                            .lineLimit(1...4)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
                            .foregroundStyle(.white)
                        Button {
                            let t = draft
                            draft = ""
                            player.sendPhone(t, using: runner)
                        } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                                .foregroundStyle(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .white.opacity(0.2) : lanternAccent)
                        }
                        .buttonStyle(.plain)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || player.phoneBusy || runner.generating)
                    }
                    .padding(12)
                }
            }
            .navigationTitle(charName.isEmpty ? "Phone" : charName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func bubble(_ m: [String: Any]) -> some View {
        let mine = storyString(m["from"]) == "me"
        return HStack {
            if mine { Spacer(minLength: 40) }
            Text(storyString(m["text"]))
                .font(.subheadline)
                .foregroundStyle(.white.opacity(mine ? 0.95 : 0.88))
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 14).fill(mine ? lanternAccent.opacity(0.22) : Color.white.opacity(0.08)))
            if !mine { Spacer(minLength: 40) }
        }
    }
}

// MARK: - Saves

struct SavesView: View {
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss
    @State private var label = ""
    @State private var pendingDelete: String?

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 8) {
                            TextField("Save label (optional)", text: $label)
                                .padding(10)
                                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.08)))
                                .foregroundStyle(.white)
                            Button {
                                player.createSave(label: label)
                                label = ""
                            } label: {
                                Text("Save").font(.footnote.weight(.semibold))
                                    .padding(.horizontal, 14).padding(.vertical, 10)
                                    .background(Capsule().fill(lanternAccent.opacity(0.25)))
                                    .foregroundStyle(lanternAccent)
                            }
                            .buttonStyle(.plain)
                            .disabled(player.busy)
                        }
                        Text("\(player.saves.count) / \(StoryLogic.saveLimit) save points")
                            .font(.caption).foregroundStyle(.white.opacity(0.45))
                        if let err = player.error {
                            Text(err).font(.caption).foregroundStyle(lanternRed)
                        }
                        ForEach(Array(player.saves.reversed().enumerated()), id: \.offset) { item in
                            saveRow(item.element)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Save points")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func saveRow(_ s: [String: Any]) -> some View {
        let id = storyString(s["id"])
        let created = StoryLogic.intVal(s["created"]) ?? 0
        let date = Date(timeIntervalSince1970: TimeInterval(created))
        let df = DateFormatter()
        df.dateStyle = .short
        df.timeStyle = .short
        let confirming = pendingDelete == id
        return VStack(alignment: .leading, spacing: 8) {
            Text(storyString(s["label"])).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
            Text("\(storyString(s["scene_name"])) \u{00B7} beat \(s["turn_count"] ?? 0) \u{00B7} \(df.string(from: date))")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
            HStack(spacing: 10) {
                Button {
                    player.loadSave(id)
                    dismiss()
                } label: {
                    Text("Load").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(lanternAccent.opacity(0.22)))
                        .foregroundStyle(lanternAccent)
                }
                .buttonStyle(.plain).disabled(player.busy)
                Button {
                    if confirming {
                        player.deleteSave(id)
                        pendingDelete = nil
                    } else {
                        pendingDelete = id
                    }
                } label: {
                    Text(confirming ? "Sure? Delete" : "Delete").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Capsule().fill(Color.red.opacity(confirming ? 0.3 : 0.12)))
                        .foregroundStyle(lanternRed)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.05)))
    }
}

// MARK: - Story settings (meta + features + input assist)

struct StorySettingsView: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var runner: LlamaRunner
    @Binding var inStory: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var desc = ""
    @State private var dice = true
    @State private var phone = false
    @State private var status = false
    @State private var assist = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        section("STORY") {
                            field("Title") {
                                TextField("Title", text: $title)
                            }
                            field("Description") {
                                TextField("Short description", text: $desc, axis: .vertical).lineLimit(1...3)
                            }
                        }
                        section("FEATURES") {
                            toggleRow("Dice luck checks", isOn: $dice)
                            toggleRow("Phone messages", isOn: $phone)
                            toggleRow("Status HUD (location, weather, money, condition)", isOn: $status)
                        }
                        section("INPUT") {
                            toggleRow("AI input assist (model rephrases your typed line)", isOn: $assist)
                                .onChange(of: assist) { _, v in player.setInputAssist(v) }
                        }
                        Button {
                            player.updateMeta(title: title, description: desc, features: ["dice": dice, "phone": phone, "status": status])
                            dismiss()
                        } label: {
                            Text("Save changes").fontWeight(.semibold).frame(maxWidth: .infinity).padding(.vertical, 11)
                        }
                        .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)

                        section("DANGER ZONE") {
                            Button(role: .destructive) {
                                dismiss()
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                    player.writeOpening(using: runner, rewrite: true)
                                }
                            } label: {
                                Text("Start over (rewrite opening)").font(.footnote.weight(.semibold))
                                    .frame(maxWidth: .infinity).padding(.vertical, 9)
                            }
                            .buttonStyle(.bordered).tint(lanternRed)
                            .disabled(player.busy || runner.generating)
                        }
                        if let err = player.error {
                            Text(err).font(.caption).foregroundStyle(lanternRed)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Story settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                title = storyString(player.story["title"])
                desc = storyString(player.story["description"])
                let f = player.features
                dice = f["dice"] ?? true
                phone = f["phone"] ?? false
                status = f["status"] ?? false
                assist = player.inputAssist
            }
        }
        .preferredColorScheme(.dark)
    }

    private func section<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            content()
                .padding(9)
                .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.06)))
                .foregroundStyle(.white)
        }
    }

    private func toggleRow(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(label).font(.footnote).foregroundStyle(.white.opacity(0.85))
        }
        .tint(lanternAccent)
    }
}
