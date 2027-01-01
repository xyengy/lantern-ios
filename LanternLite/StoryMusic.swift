import Foundation
import SwiftUI
import AVFoundation

/// Story BGM playback (local tracks from the PC's data/music folder, downloaded once into
/// Documents/media/music). Follows `story["current_bgm"]` and loops until stopped.
@MainActor
final class StoryMusic: ObservableObject {
    static let shared = StoryMusic()
    @Published private(set) var current: String = ""
    @Published private(set) var playing = false
    @Published private(set) var loading = false
    @Published var enabled: Bool

    private var player: AVPlayer?
    private var requestGen = 0
    private var lastStory: [String: Any]?
    private var endObserver: NSObjectProtocol?

    init() {
        let d = UserDefaults.standard
        enabled = d.object(forKey: "lantern.bgm") == nil ? true : d.bool(forKey: "lantern.bgm")
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime,
                                                              object: nil, queue: .main) { [weak self] note in
            Task { @MainActor in
                guard let self, let item = note.object as? AVPlayerItem,
                      item === self.player?.currentItem else { return }
                self.player?.seek(to: .zero)
                self.player?.play()
                self.playing = self.player?.rate != 0
            }
        }
    }

    deinit {
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    }

    func setEnabled(_ on: Bool) {
        if enabled == on { return }
        enabled = on
        UserDefaults.standard.set(on, forKey: "lantern.bgm")
        if !on {
            stop()
        } else if let s = lastStory {
            stop()
            sync(story: s, force: true)
        }
    }

    /// Follow the story's `current_bgm`. Pass force to restart after manual selection / settings.
    func sync(story: [String: Any], force: Bool = false) {
        lastStory = story
        let want = enabled ? StoryLogic.str(story["current_bgm"]).trimmingCharacters(in: .whitespacesAndNewlines) : ""
        if !force && want == current { return }
        if want.isEmpty { stop(); return }
        current = want
        requestGen += 1
        let gen = requestGen
        if let url = Self.localURL(want) {
            start(url: url)
            return
        }
        loading = true
        playing = false
        Task { @MainActor in
            let url = await ImageStore.shared.downloadMusic(name: want)
            guard gen == self.requestGen, self.current == want, self.enabled else { return }
            self.loading = false
            if let url {
                self.start(url: url)
            } else {
                self.playing = false
            }
        }
    }

    func stop() {
        requestGen += 1
        player?.pause()
        player = nil
        current = ""
        playing = false
        loading = false
    }

    func stopIfTrack(_ name: String) {
        if current == name { stop() }
    }

    private func start(url: URL) {
        loading = false
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
        } catch { /* keep playing even if the session tweak fails */ }
        let item = AVPlayerItem(url: url)
        let p = AVPlayer(playerItem: item)
        player = p
        p.play()
        playing = true
    }

    private static func localURL(_ name: String) -> URL? {
        guard !name.isEmpty, !name.contains("/"), !name.contains("\\"), !name.contains("..") else { return nil }
        let u = ImageStore.mediaDir.appendingPathComponent("music", isDirectory: true).appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
}

/// Sheet listing the PC's local tracks (plus already-downloaded local ones) and the BGM switch.
struct StoryMusicSheet: View {
    @ObservedObject var music: StoryMusic
    @ObservedObject var player: StoryPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var tracks: [[String: Any]] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ZStack {
                GlassSheetBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: Binding(get: { music.enabled }, set: { music.setEnabled($0) })) {
                            Text("Play story music").font(.footnote.weight(.semibold)).foregroundStyle(.white)
                        }
                        .tint(lanternAccent)
                        Text("Local tracks from data/music on your PC, downloaded once to this phone. Nothing leaves your devices.")
                            .font(.caption2).foregroundStyle(.white.opacity(0.55))
                            .fixedSize(horizontal: false, vertical: true)
                        if music.loading {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.mini).tint(lanternAccent)
                                Text("Loading \(music.current)\u{2026}").font(.caption).foregroundStyle(.white.opacity(0.75))
                            }
                        }
                        Button { select("") } label: {
                            trackRow(title: "No music", sub: "Turn the story track off", current: music.current.isEmpty)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("music-none")
                        ForEach(Array(tracks.enumerated()), id: \.offset) { item in
                            let name = StoryLogic.str(item.element["name"])
                            Button { select(name) } label: {
                                trackRow(title: name, sub: sizeText(item.element["size"]), current: music.current == name)
                            }
                            .buttonStyle(.plain)
                        }
                        if !loading && tracks.isEmpty {
                            Text("No music files found. Put .mp3, .ogg, .wav, .m4a or .flac tracks in data/music on your PC, then reopen this window.")
                                .font(.caption).foregroundStyle(.white.opacity(0.55))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Story music")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("music-done")
                }
            }
            .task { await load() }
        }
        .preferredColorScheme(.dark)
    }

    private func load() async {
        let remote = await ImageStore.shared.musicTracks()
        var merged: [[String: Any]] = remote.filter { !StoryLogic.str($0["name"]).isEmpty }
        var names = Set(merged.map { StoryLogic.str($0["name"]) })
        for n in ImageStore.shared.localMusicNames() where !names.contains(n) {
            names.insert(n)
            merged.append(["name": n])
        }
        tracks = merged
        loading = false
    }

    private func select(_ name: String) {
        if !name.isEmpty && !music.enabled { music.setEnabled(true) }
        player.setMusicTrack(name)
        if name.isEmpty {
            music.setEnabled(false)
        } else {
            music.sync(story: player.story, force: true)
        }
    }

    private func sizeText(_ raw: Any?) -> String {
        let n = StoryLogic.intVal(raw) ?? 0
        return n > 0 ? String(format: "%.1f MB \u{00B7} local file", Double(n) / 1_048_576.0) : "local file"
    }

    private func trackRow(title: String, sub: String, current: Bool) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(current ? lanternAccent : .white).lineLimit(1)
                Text(sub).font(.caption2).foregroundStyle(.white.opacity(0.5)).lineLimit(1)
            }
            Spacer(minLength: 4)
            if current {
                Image(systemName: "speaker.wave.2.fill").font(.caption).foregroundStyle(lanternAccent)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.white.opacity(current ? 0.10 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(current ? lanternAccent.opacity(0.45) : Color.white.opacity(0.08), lineWidth: 1))
    }
}
