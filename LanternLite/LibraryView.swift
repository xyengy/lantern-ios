import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct LibraryView: View {
    @ObservedObject var library: LibraryStore
    @Binding var showNewStory: Bool
    let onOpenStory: ([String: Any]) -> Void

    @AppStorage("lantern.serverURL") private var serverURL = "http://192.168.1.186:7777"
    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @State private var passcode = ""
    @State private var search = ""
    @State private var showImporter = false
    @State private var importMsg = ""

    private var q: String { search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private var filteredStories: [StorySummary] {
        guard !q.isEmpty else { return library.stories }
        return library.stories.filter {
            $0.title.lowercased().contains(q) || ($0.character_name ?? "").lowercased().contains(q) || ($0.description ?? "").lowercased().contains(q)
        }
    }

    private var filteredPresets: [[String: Any]] {
        guard !q.isEmpty else { return library.presets }
        return library.presets.filter {
            storyString($0["title"]).lowercased().contains(q) || storyString($0["tagline"]).lowercased().contains(q)
                || storyString(($0["character"] as? [String: Any])?["name"]).lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let latest = library.stories.first {
                continueCard(latest)
            }
            searchBar
            if !filteredStories.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SAVED ON THIS PHONE").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
                    ForEach(filteredStories) { s in
                        storyRow(s)
                    }
                }
            } else if !q.isEmpty {
                Text("No saved stories match \u{201C}\(search)\u{201D}.").font(.footnote).foregroundStyle(.white.opacity(0.5))
            }
            starterSection
            importRow
            syncCard
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            importPicked(result)
        }
    }

    // MARK: Continue chip

    private func continueCard(_ s: StorySummary) -> some View {
        Button {
            if let d = library.storyDict(id: s.id) { onOpenStory(d) }
        } label: {
            HStack(spacing: 12) {
                storyThumb(presetID: s.preset_id, accent: Color(hex: s.accent ?? ""), size: 64, radius: 14)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CONTINUE").font(.caption2.weight(.bold)).tracking(1.0).foregroundStyle(lanternAccent)
                    Text(s.title).font(.headline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text([s.character_name, "\(s.turns ?? 0) beat\(s.turns == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(lanternAccent)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18).fill(Color(hex: s.accent ?? "", fallback: lanternAccent).opacity(0.14)))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color(hex: s.accent ?? "", fallback: lanternAccent).opacity(0.3), lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.footnote).foregroundStyle(.white.opacity(0.4))
            TextField("Search stories and characters", text: $search)
                .font(.footnote)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.footnote).foregroundStyle(.white.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.07)))
    }

    // MARK: Starter presets

    private var starterSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("STARTER STORIES").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
                Spacer()
                Button {
                    showNewStory = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus").font(.caption2.weight(.bold))
                        Text("Custom story").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(lanternAccent)
                }
                .buttonStyle(.plain)
            }
            if filteredPresets.isEmpty {
                Text("Sync from your PC to load the 25 starter stories, or create a custom story.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.5))
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(Array(filteredPresets.enumerated()), id: \.offset) { item in
                        starterCard(item.element)
                    }
                }
            }
        }
    }

    private func starterCard(_ p: [String: Any]) -> some View {
        let pid = storyString(p["id"])
        let title = storyString(p["title"])
        let char = storyString((p["character"] as? [String: Any])?["name"])
        let accent = Color(hex: storyString(p["accent"]))
        return Button {
            openPreset(p)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                storyThumb(presetID: pid, accent: accent, size: 120, radius: 12, fullWidth: true)
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                if !char.isEmpty {
                    Text("with \(char)").font(.caption2).foregroundStyle(accent.opacity(0.95)).lineLimit(1)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func storyThumb(presetID: String?, accent: Color, size: CGFloat, radius: CGFloat, fullWidth: Bool = false) -> some View {
        let path = presetID.flatMap { library.coverFile($0)?.path }
        if let path, let img = UIImage(contentsOfFile: path) {
            if fullWidth {
                Image(uiImage: img).resizable().scaledToFill().frame(maxWidth: .infinity).frame(height: size * 0.62)
                    .clipShape(RoundedRectangle(cornerRadius: radius))
            } else {
                Image(uiImage: img).resizable().scaledToFill().frame(width: size, height: size)
                    .clipShape(RoundedRectangle(cornerRadius: radius))
            }
        } else {
            if fullWidth {
                RoundedRectangle(cornerRadius: radius).fill(accent.opacity(0.22))
                    .frame(maxWidth: .infinity).frame(height: size * 0.62)
                    .overlay(Image(systemName: "sparkles").foregroundStyle(accent))
            } else {
                RoundedRectangle(cornerRadius: radius).fill(accent.opacity(0.22))
                    .frame(width: size, height: size)
                    .overlay(Image(systemName: "sparkles").foregroundStyle(accent))
            }
        }
    }

    private func openPreset(_ p: [String: Any]) {
        let pid = storyString(p["id"])
        let intro = library.introFor(presetID: pid, playerName: playerName)
        let imgs = library.cachedPresetCharacter(presetID: pid)
        guard let story = StoryLogic.makePresetStory(preset: p, playerName: playerName,
                                                     introTurn: intro?.turn, introBg: intro?.bg ?? "",
                                                     characterImages: imgs) else { return }
        library.storeStory(story)
        onOpenStory(story)
        let sid = storyString(story["id"])
        // Ask the PC for the starter character sprite in the background (cached locally for next open).
        Task {
            if let url = await ImageStore.shared.paintPresetCharacter(presetID: pid),
               var saved = library.storyDict(id: sid) {
                saved["character_images"] = ["calm": url]
                saved["character_image"] = url
                saved["character_mood"] = "calm"
                library.storeStory(saved)
            }
        }
    }

    // MARK: Saved story rows (open + export)

    private func storyRow(_ s: StorySummary) -> some View {
        let fileURL = LibraryStore.storiesDir.appendingPathComponent(s.id + ".json")
        let accent = Color(hex: s.accent ?? "")
        return HStack(spacing: 10) {
            Button {
                if let d = library.storyDict(id: s.id) { onOpenStory(d) }
            } label: {
                HStack(spacing: 10) {
                    storyThumb(presetID: s.preset_id, accent: accent, size: 46, radius: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        Text([s.character_name, "\(s.turns ?? 0) beat\(s.turns == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.caption).foregroundStyle(.white.opacity(0.5))
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            ShareLink(item: fileURL) {
                Image(systemName: "square.and.arrow.up").font(.footnote).foregroundStyle(.white.opacity(0.6))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(.white.opacity(0.07)))
            }
            .accessibilityLabel("Export story JSON")
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(0.06)))
    }

    // MARK: Import / export (P10)

    private var importRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showImporter = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.down").font(.footnote)
                    Text("Import story JSON (from PC or Files)").font(.footnote.weight(.medium))
                }
                .foregroundStyle(.white.opacity(0.75))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Capsule().fill(.white.opacity(0.07)))
            }
            .buttonStyle(.plain)
            if !importMsg.isEmpty {
                Text(importMsg).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    private func importPicked(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let e):
            importMsg = "Import failed: \(e.localizedDescription)"
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = d["id"] as? String, !id.isEmpty,
                  (d["system_prompt"] as? String)?.isEmpty == false else {
                importMsg = "That file isn't a Lantern story JSON."
                return
            }
            let dest = LibraryStore.storiesDir.appendingPathComponent(id + ".json")
            do {
                try data.write(to: dest, options: .atomic)
                library.reload()
                importMsg = "Imported \u{201C}\(storyString(d["title"]))\u{201D}."
            } catch {
                importMsg = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    // MARK: Sync from PC

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SYNC FROM YOUR PC").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            Text("Pulls your saved stories, presets and painted covers over Wi-Fi. Passcode = your Lantern passcode.")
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
            .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
            .disabled(library.busy || passcode.isEmpty)
            if !library.status.isEmpty {
                Text(library.status).font(.caption).foregroundStyle(.white.opacity(0.6))
            }
            if let err = library.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.04)))
    }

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
