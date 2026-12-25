import SwiftUI
import UIKit

extension Color {
    init(hex: String, fallback: Color = Color(red: 0.94, green: 0.65, blue: 0.35)) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        guard s.count == 6, let v = UInt64(s, radix: 16) else {
            self = fallback
            return
        }
        self = Color(red: Double((v >> 16) & 0xFF) / 255.0, green: Double((v >> 8) & 0xFF) / 255.0, blue: Double(v & 0xFF) / 255.0)
    }
}

let lanternBg = Color(red: 0.06, green: 0.06, blue: 0.09)
let lanternAccent = Color(red: 0.94, green: 0.65, blue: 0.35)
let lanternRed = Color(red: 0.95, green: 0.5, blue: 0.5)

func storyString(_ v: Any?) -> String {
    if let s = v as? String { return s }
    if let v, !(v is NSNull) { return "\(v)" }
    return ""
}

struct ContentView: View {
    @StateObject private var store = ModelStore()
    @StateObject private var runner = LlamaRunner()
    @StateObject private var player = StoryPlayer()
    @StateObject private var library = LibraryStore()

    @AppStorage("lantern.serverURL") private var serverURL = "http://192.168.1.186:7777"
    @State private var passcode = ""
    @State private var showDeleteConfirm = false
    @State private var inStory = false
    @State private var showNewStory = false
    @State private var showProfile = false

    private var storyActive: Bool {
        store.modelURL != nil && runner.loaded && inStory && player.hasStory
    }

    var body: some View {
        ZStack {
            lanternBg.ignoresSafeArea()
            if storyActive {
                StoryScreenView(player: player, runner: runner, inStory: $inStory)
                    .transition(.opacity)
            } else {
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
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showNewStory) {
            NewStoryView(library: library) { story in
                player.open(story)
                inStory = true
                library.storeStory(story)
                if (story["turns"] as? [Any])?.isEmpty ?? true {
                    player.writeOpening(using: runner)
                }
            }
        }
        .sheet(isPresented: $showProfile) {
            ProfileView(library: library)
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").font(.title2.weight(.semibold)).foregroundStyle(lanternAccent)
            VStack(alignment: .leading, spacing: 1) {
                Text("Lantern Lite").font(.title2.weight(.bold)).foregroundStyle(.white)
                Text("On-device local AI \u{00B7} v0.7").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            Button {
                showProfile = true
            } label: {
                Image(systemName: "person.crop.circle").font(.title2)
                    .foregroundStyle(.white.opacity(0.8))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile and appearance")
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
            .tint(lanternAccent)
            .foregroundStyle(.black)
            .disabled(store.busy || passcode.isEmpty)

            if let p = store.progress {
                ProgressView(value: p).tint(lanternAccent)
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
                Text(err).font(.caption).foregroundStyle(lanternRed)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
    }

    // MARK: - Step 2: model controls + library

    private var modelView: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text(store.modelURL?.lastPathComponent ?? "model").font(.subheadline.monospaced()).foregroundStyle(.white).lineLimit(1)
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
                .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
                .disabled(runner.loading)
                if !runner.stats.isEmpty {
                    Text(runner.stats).font(.caption).foregroundStyle(.white.opacity(0.55))
                }
                if let err = runner.error {
                    Text(err).font(.caption).foregroundStyle(lanternRed)
                }
            } else {
                LibraryView(library: library, showNewStory: $showNewStory) { story in
                    player.open(story)
                    inStory = true
                    library.storeStory(story)
                    if (story["turns"] as? [Any])?.isEmpty ?? true {
                        player.writeOpening(using: runner)
                    }
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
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

#Preview {
    ContentView()
}
