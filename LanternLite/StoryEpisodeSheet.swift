import SwiftUI

/// New episode in the same world/cast (PC `/api/story/episode` writes the opening with the PC's
/// local model; the original story is untouched). The new story is stored locally and opened.
struct StoryEpisodeSheet: View {
    @ObservedObject var player: StoryPlayer
    @ObservedObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss

    @State private var title = ""
    @State private var desc = ""
    @State private var brief = ""
    @State private var busy = false
    @State private var status = ""

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Start a fresh episode in the same world and cast. Your original story is never changed.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        field("Episode title", $title, "e.g. A New Chapter", multiline: false)
                        field("Short description", $desc, "Optional \u{2014} defaults to the original description", multiline: true)
                        field("Opening brief", $brief, "Optional \u{2014} how this episode begins", multiline: true)
                        if !status.isEmpty {
                            Text(status).font(.caption).foregroundStyle(busy ? Color.white.opacity(0.7) : lanternRed)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Button {
                            create()
                        } label: {
                            HStack(spacing: 8) {
                                if busy { ProgressView().controlSize(.mini).tint(.white) }
                                Text(busy ? "Writing the episode\u{2026}" : "Create episode").fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                        }
                        .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.white)
                        .disabled(busy)
                        .accessibilityIdentifier("episode-create")
                    }
                    .padding(16)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("New episode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Cancel") { dismiss() }.disabled(busy).accessibilityIdentifier("episode-cancel")
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func field(_ label: String, _ text: Binding<String>, _ placeholder: String, multiline: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            if multiline {
                TextField(placeholder, text: text, axis: .vertical).lineLimit(2...4)
                    .padding(9).glassField(radius: 10).foregroundStyle(.white)
            } else {
                TextField(placeholder, text: text)
                    .padding(9).glassField(radius: 10).foregroundStyle(.white)
            }
        }
    }

    private func clean(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func create() {
        guard !busy else { return }
        if player.busy {
            status = "Finish the current beat first."
            return
        }
        let sid = player.storyID
        let snapshot = player.story
        busy = true
        status = "Sending your story to the PC and writing the opening\u{2026}"
        let payloadTitle = clean(title)
        let payloadDesc = clean(desc)
        let payloadBrief = clean(brief)
        Task { @MainActor in
            _ = await library.pushStoryNow(snapshot)
            var body: [String: Any] = ["story_id": sid]
            if !payloadTitle.isEmpty { body["title"] = payloadTitle }
            if !payloadDesc.isEmpty { body["description"] = payloadDesc }
            if !payloadBrief.isEmpty { body["opening_brief"] = payloadBrief }
            do {
                let res = try await ImageStore.shared.pcPost("api/story/episode", body, timeout: 640)
                guard let story = res["story"] as? [String: Any], !story.isEmpty,
                      let newID = story["id"] as? String, !newID.isEmpty else {
                    busy = false
                    status = StoryLogic.str(res["error"]).isEmpty ? "The PC couldn't create the episode." : StoryLogic.str(res["error"])
                    return
                }
                library.storeStory(story)
                player.switchToStory(story)
                busy = false
                dismiss()
            } catch {
                busy = false
                status = "Couldn't reach your PC to create the episode. Check that Lantern is running and you're on the same Wi-Fi."
            }
        }
    }
}
