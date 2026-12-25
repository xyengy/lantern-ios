import SwiftUI

struct ContentView: View {
    @StateObject private var store = ModelStore()
    @StateObject private var runner = LlamaRunner()

    @AppStorage("lantern.serverURL") private var serverURL = "http://192.168.1.186:7777"
    @State private var passcode = ""
    @State private var prompt = "Write one short, atmospheric sentence that opens a story in a rain-soaked lantern-lit tavern at night."
    @State private var showDeleteConfirm = false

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
                Text("On-device local AI · v0.2").font(.caption).foregroundStyle(.white.opacity(0.45))
            }
        }
        .padding(.top, 8)
    }

    // MARK: - Step 1: get the model from the PC

    private var setupView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("First, bring the model over from your PC")
                .font(.headline).foregroundStyle(.white)
            Text("Your PC's Lantern server sends the exact `qwen35rp:q4` GGUF (about 5.4 GB) over Wi-Fi once. It is saved inside this app; after that Lantern Lite runs fully offline.")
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
                ProgressView(value: p)
                    .tint(accent)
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

    // MARK: - Step 2: generate on-device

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
            } else {
                field("Prompt") {
                    TextEditor(text: $prompt)
                        .frame(minHeight: 80)
                        .scrollContentBackground(.hidden)
                        .textInputAutocapitalization(.sentences)
                }
                Button {
                    runner.generate(system: "You are a vivid storyteller. Answer in one or two sentences.", user: prompt, maxTokens: 120)
                } label: {
                    HStack {
                        if runner.generating { ProgressView().tint(.black) }
                        Text(runner.generating ? "Generating…" : "Generate on-device").fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.black)
                .disabled(runner.generating)
            }

            if let err = runner.error {
                Text(err).font(.caption).foregroundStyle(Color(red: 0.95, green: 0.5, blue: 0.5))
            }
            if !runner.output.isEmpty {
                Text(runner.output)
                    .font(.body)
                    .foregroundStyle(.white)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.07)))
            }
            if !runner.stats.isEmpty {
                Text(runner.stats).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.05)))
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
