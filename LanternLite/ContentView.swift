import SwiftUI

struct ContentView: View {
    @StateObject private var store = ModelStore()
    @StateObject private var runner = LlamaRunner()
    @StateObject private var player = StoryPlayer()
    @StateObject private var library = LibraryStore()

    @AppStorage("lantern.serverURL") private var serverURL = "http://192.168.1.186:7777"
    @State private var passcode = ""
    @State private var showDeleteConfirm = false
    @State private var actionText = ""
    @State private var inStory = false

    private let bg = Color(red: 0.06, green: 0.06, blue: 0.09)
    private let accent = Color(red: 0.94, green: 0.65, blue: 0.35)

    var body: some View {
        ZStack {
            bg.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    if store.modelURL == nil {
                        setupView
                    } else {
                        modelView
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Lantern Lite").font(.title2.weight(.bold)).foregroundStyle(.white)
                Text("On-device local AI · v0.5").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Step 1: get the model from the PC

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("First, bring the model over from your PC")
                .font(.headline).foregroundStyle(.white)
            Text("Your PC's Lantern server sends the exact qwen35rp:q4 GGUF (about 5.4 GB) over Wi-Fi once. It is saved inside this app; after that Lantern Lite runs fully offline.")
                .font(.footnote).foregroundStyle(.white.opacity(0.6))

            field("Lantern server on your Wi-Fi") {
                TextField("http://192.168.1.186:7777", text: $serverURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            field("Passcode") {
                SecureField("Your Lantern passcode", text: $passcode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }

            Button {
                Task { await store.download(baseURL: serverURL, passcode: passcode) }
            } label: {
                HStack {
                    if store.busy { ProgressView().tint(.black) }
                    Text(store.busy ? "Working…" : "Download qwen35rp:q4 (5.4 GB)").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .foregroundStyle(.black)
            .disabled(store.busy || passcode.isEmpty)

            if let p = store.progress {
                ProgressView(value: p).tint(accent)
                HStack {
                    Text(String(format: "%.0f%%", p * 100)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.7))
                    Spacer()
                    Text(String(format: "%.1f / 5.4 GB", p * 5.4)).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.45))
                }
            }
            if !store.status.isEmpty {
                Text(store.status).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            if let err = store.error {
                Text(err).font(.caption).foregroundStyle(Color(red: 0.95, green: 0.5, blue: 0.5))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
    }

    // MARK: - Step 2: load + story

    private var modelView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(store.modelURL?.lastPathComponent ?? "model").font(.subheadline.monospaced()).foregroundStyle(.white)
                Spacer()
                Button("Remove") { showDeleteConfirm = true }
                    .font(.caption).foregroundStyle(.red.opacity(0.85))
            }
            .confirmationDialog("Delete the downloaded model from the phone?", isPresented: $showDeleteConfirm) {
                Button("Delete model", role: .destructive) { runner.loaded = false; store.deleteModel() }
                Button("Cancel", role: .cancel) {}
            }

            if !runner.loaded {
                Button {
                    if let url = store.modelURL { runner.load(path: url.path) }
                } label: {
                    HStack {
                        if runner.loading { ProgressView().tint(.black) }
                        Text(runner.loading ? "Loading model…" : "Load qwen35rp:q4").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                .disabled(runner.loading)
                if !runner.stats.isEmpty {
                    Text(runner.stats).font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                if let err = runner.error {
                    Text(err).font(.caption).foregroundStyle(Color(red: 0.95, green: 0.5, blue: 0.5))
                }
            } else if inStory && player.hasStory {
                storyView
            } else {
                libraryView
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
    }

    // MARK: - Library + PC sync

    private var libraryView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your stories").font(.headline).foregroundStyle(.white)
            if library.stories.isEmpty {
                Text("No stories on the phone yet. Sync from your PC to bring your saved stories over.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.55))
            } else {
                VStack(spacing: 8) {
                    ForEach(library.stories) { s in
                        storyRow(s)
                    }
                }
            }
            syncCard
        }
    }

    private func storyRow(_ s: StorySummary) -> some View {
        Button {
            if let d = library.storyDict(id: s.id) {
                player.open(d)
                inStory = true
            }
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                    Text([s.character_name, "\(s.turns ?? 0) beat\(s.turns == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.white.opacity(0.35))
            }
            .padding(11)
            .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
        }
        .buttonStyle(.plain)
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SYNC FROM YOUR PC").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("Pulls your saved stories (same story files as the PC) over Wi-Fi. Passcode = your Lantern passcode.")
                .font(.caption).foregroundStyle(.white.opacity(0.5))
            field("PC address") {
                TextField("http://192.168.1.186:7777", text: $serverURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            field("Passcode") {
                SecureField("Lantern passcode", text: $passcode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button {
                Task { await library.sync(baseURL: serverURL, passcode: passcode) }
            } label: {
                HStack {
                    if library.busy { ProgressView().tint(.black) }
                    Text(library.busy ? "Syncing…" : "Sync from PC").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
            .disabled(library.busy || passcode.isEmpty)
            if !library.status.isEmpty {
                Text(library.status).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            if let err = library.error {
                Text(err).font(.caption).foregroundStyle(Color(red: 0.95, green: 0.5, blue: 0.5))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.04)))
    }

    // MARK: - The Lantern beat

    private var storyView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button {
                inStory = false
                library.reload()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left").font(.caption2)
                    Text("Library").font(.footnote.weight(.medium))
                }
                .foregroundStyle(accent.opacity(0.9))
            }
            .buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 3) {
                Text((player.story["title"] as? String) ?? "Lantern story")
                    .font(.title3.weight(.bold)).foregroundStyle(.white)
                if let p = player.story["premise"] as? String, !p.isEmpty {
                    Text(p).font(.footnote).foregroundStyle(.white.opacity(0.5)).lineLimit(3)
                }
                Text("You are \(player.story["player_name"] as? String ?? "you") · with \(player.story["character_name"] as? String ?? "them")")
                    .font(.caption).foregroundStyle(.white.opacity(0.4))
            }

            if let beat = player.beat {
                beatView(beat)
                if !player.busy {
                    actionComposer
                }
                if player.busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Writing the next beat on your phone… (~20–40 s)")
                            .font(.caption).foregroundStyle(.white.opacity(0.55))
                    }
                }
                Button {
                    actionText = ""
                    player.writeOpening(using: runner, rewrite: true)
                } label: {
                    Text("Start over (rewrite opening)")
                        .font(.footnote.weight(.medium))
                }
                .buttonStyle(.bordered)
                .tint(.white.opacity(0.7))
                .disabled(player.busy || runner.generating)
            } else {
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
                .disabled(player.busy || runner.generating)
                if player.busy {
                    Text("The 9B model is writing the Lantern prompt on your phone — this takes a bit.")
                        .font(.caption).foregroundStyle(.white.opacity(0.5))
                }
            }

            if let err = player.error {
                Text(err).font(.caption).foregroundStyle(Color(red: 0.95, green: 0.5, blue: 0.5))
            }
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

    private func sendCurrentAction() {
        let a = actionText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !player.busy, !runner.generating else { return }
        actionText = ""
        player.sendAction(a, using: runner)
    }

    private var actionComposer: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("What do you do or say?", text: $actionText, axis: .vertical)
                .lineLimit(1...4)
                .textInputAutocapitalization(.sentences)
                .padding(11)
                .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.08)))
                .foregroundStyle(.white)
                .onSubmit { sendCurrentAction() }
            Button {
                sendCurrentAction()
            } label: {
                Image(systemName: "arrow.up.circle.fill")
                    .font(.system(size: 34))
                    .foregroundStyle(actionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .white.opacity(0.2) : accent)
            }
            .disabled(actionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || player.busy || runner.generating)
            .accessibilityLabel("Send action")
        }
    }

    private func beatView(_ beat: [String: Any]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let scene = stringOf(beat["scene_name"]), !scene.isEmpty {
                sceneChip(scene: scene, mood: stringOf(beat["mood"]))
            }
            if let say = stringOf(beat["player_say"]), !say.isEmpty {
                playerBubble(say)
            }
            if let narration = stringOf(beat["narration"]), !narration.isEmpty {
                narrationView(narration)
            }
            if let dialogue = stringOf(beat["dialogue"]), !dialogue.isEmpty {
                dialogueBubble(speaker: stringOf(beat["speaker"]) ?? "", dialogue: dialogue)
            }
            if let choices = beat["choices"] as? [String], !choices.isEmpty, !player.busy {
                choicesView(choices)
            }
            if let arr = beat["arrive"] as? [String: Any], let name = stringOf(arr["name"]), !name.isEmpty {
                arrivalLine(name: name, role: stringOf(arr["role"]))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.04)))
    }

    private func stringOf(_ v: Any?) -> String? {
        v as? String
    }

    private func sceneChip(scene: String, mood: String?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "mappin.and.ellipse").font(.caption2)
            Text(scene).font(.caption.weight(.medium))
            if let mood, !mood.isEmpty {
                Text("· \(mood)").font(.caption).foregroundStyle(.white.opacity(0.4))
            }
        }
        .foregroundStyle(accent.opacity(0.95))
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
        Text(attributed(narration))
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

    private func choicesView(_ choices: [String]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SUGGESTED ACTIONS")
                .font(.caption2.weight(.semibold))
                .tracking(0.8)
                .foregroundStyle(.white.opacity(0.4))
            ForEach(choices, id: \.self) { c in
                choiceButton(c)
            }
        }
    }

    private func choiceButton(_ c: String) -> some View {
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
        .disabled(player.busy || runner.generating)
    }

    private func arrivalLine(name: String, role: String?) -> some View {
        let extra = (role?.isEmpty == false) ? " — \(role ?? "")" : ""
        return Text("\(name) enters the scene\(extra)")
            .font(.caption)
            .foregroundStyle(accent.opacity(0.85))
    }

    /// Renders *italic* / **bold** like the site (minimal markdown).
    private func attributed(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    // MARK: - Helpers

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
                .foregroundStyle(.white)
        }
    }
}

#Preview {
    ContentView()
}
