import SwiftUI

struct ProfileView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject private var images = ImageStore.shared
    @StateObject private var onDevice = OnDeviceImageEngine.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("lantern.theme") private var theme = "glass"
    @AppStorage("lantern.accentHex") private var accentHex = ""
    @AppStorage("lantern.fontSize") private var fontSize = 16.0
    @AppStorage("lantern.boxOpacity") private var boxOpacity = 0.72
    @AppStorage("lantern.fontDesign") private var fontDesign = "default"
    @AppStorage("lantern.inputAssist") private var inputAssist = false
    @AppStorage("lantern.autoBackgrounds") private var autoBackgrounds = true
    @AppStorage("lantern.autoCharacters") private var autoCharacters = true
    @AppStorage("lantern.autoAdvancedBg") private var autoAdvancedBg = true

    @State private var engineMsg = ""
    @State private var showClearConfirm = false

    private let swatches = ["#f0a75a", "#ff7a9c", "#9fd67a", "#a99bff", "#6fc3ff", "#ffd166"]

    var body: some View {
        NavigationStack {
            ZStack {
                lanternBg.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        appearanceCard
                        readingCard
                        imageCard
                        dataCard
                        aboutCard
                    }
                    .padding(16)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: Appearance

    private var previewAccent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }

    private var appearanceCard: some View {
        card("APPEARANCE") {
            Picker("Theme", selection: $theme) {
                Text("Glass").tag("glass")
                Text("Gray flat").tag("gray")
                Text("Black flat").tag("black")
            }
            .pickerStyle(.segmented)

            Text("ACCENT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            HStack(spacing: 8) {
                swatchButton("", color: lanternAccent, label: "Story")
                ForEach(swatches, id: \.self) { hex in
                    swatchButton(hex, color: Color(hex: hex), label: hex)
                }
            }

            Text("READING FONT").font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.white.opacity(0.4))
            Picker("Font", selection: $fontDesign) {
                Text("Default").tag("default")
                Text("Serif").tag("serif")
                Text("Rounded").tag("rounded")
            }
            .pickerStyle(.segmented)

            sliderRow("Text size", value: $fontSize, range: 13...21, label: "\(Int(fontSize)) pt")
            sliderRow("Box opacity", value: $boxOpacity, range: 0.35...0.95, label: "\(Int(boxOpacity * 100))%")

            Text("Preview: the rain drums on the tavern roof while Maren slides a chipped cup across the bar.")
                .font(previewFont)
                .foregroundStyle(.white)
                .lineSpacing(4)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 14).fill(cardColor))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(previewAccent.opacity(0.35), lineWidth: 1))
        }
    }

    private var previewFont: Font {
        let size = CGFloat(fontSize)
        switch fontDesign {
        case "serif": return .system(size: size, design: .serif)
        case "rounded": return .system(size: size, design: .rounded)
        default: return .system(size: size)
        }
    }

    private var cardColor: Color {
        if theme == "gray" { return Color(white: 0.2).opacity(0.9) }
        if theme == "black" { return Color.black.opacity(0.85) }
        return Color.white.opacity(boxOpacity * 0.12)
    }

    private func swatchButton(_ hex: String, color: Color, label: String) -> some View {
        Button {
            accentHex = hex
        } label: {
            Circle().fill(color)
                .frame(width: 26, height: 26)
                .overlay(Circle().stroke(.white.opacity(accentHex == hex ? 0.95 : 0.15), lineWidth: accentHex == hex ? 2 : 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Accent \(label)")
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title).font(.footnote).foregroundStyle(.white.opacity(0.85))
                Spacer()
                Text(label).font(.caption.monospacedDigit()).foregroundStyle(.white.opacity(0.55))
            }
            Slider(value: value, in: range).tint(previewAccent)
        }
    }

    // MARK: Reading behaviour

    private var readingCard: some View {
        card("READING & IMAGES") {
            toggle("AI input assist (model rephrases your typed line)", isOn: $inputAssist)
            toggle("Paint scene backgrounds", isOn: $autoBackgrounds)
            toggle("Auto high-detail backgrounds (PC)", isOn: $autoAdvancedBg)
            toggle("Show full-body character sprites", isOn: $autoCharacters)
            Text("Images use your PC's ComfyUI when it is reachable on Wi-Fi, then the on-device model, then a plain backdrop.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    // MARK: Image engine

    private var imageCard: some View {
        card("IMAGE ENGINE") {
            HStack(spacing: 8) {
                Circle().fill(images.canPaint ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(images.canPaint ? "PC painting ready (\(images.base))" : "PC painting: sync from your PC first")
                    .font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            HStack(spacing: 8) {
                Circle().fill(onDevice.isInstalled ? Color.green : Color.gray).frame(width: 8, height: 8)
                Text(onDevice.isInstalled ? "On-device Core ML image model installed" : "On-device image model: not installed")
                    .font(.footnote).foregroundStyle(.white.opacity(0.8))
            }
            Button {
                Task {
                    engineMsg = await onDevice.downloadFromPC()
                }
            } label: {
                HStack {
                    if onDevice.busy { ProgressView().tint(.black) }
                    Text(onDevice.busy ? "Downloading…" : "Download image model from PC").font(.footnote.weight(.semibold))
                }
                .frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.black)
            .disabled(onDevice.busy || !images.canPaint)
            if onDevice.busy {
                ProgressView(value: onDevice.progress).tint(lanternAccent)
            }
            if !onDevice.status.isEmpty {
                Text(onDevice.status).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            if !engineMsg.isEmpty {
                Text(engineMsg).font(.caption).foregroundStyle(.white.opacity(0.55))
            }
            Text("Core ML Stable Diffusion (512 px). Put the Core ML resources in the PC's data/ios_imgmodel folder once; the phone copies them over Wi-Fi for offline fallback art.")
                .font(.caption).foregroundStyle(.white.opacity(0.4))
        }
    }

    // MARK: Data

    private var dataCard: some View {
        card("DATA") {
            Text("\(library.stories.count) stories on this phone \u{00B7} \(library.presets.count) starter presets")
                .font(.footnote).foregroundStyle(.white.opacity(0.8))
            Button(role: .destructive) {
                showClearConfirm = true
            } label: {
                Text("Clear cached images").font(.footnote.weight(.semibold))
            }
            .confirmationDialog("Delete cached background/character images on the phone?", isPresented: $showClearConfirm) {
                Button("Clear images", role: .destructive) { clearMediaCache() }
                Button("Cancel", role: .cancel) {}
            }
            Text("Export any story as JSON from its share button in the library. Stories sync back to the PC by copying the JSON into data/stories.")
                .font(.caption).foregroundStyle(.white.opacity(0.45))
        }
    }

    private func clearMediaCache() {
        let fm = FileManager.default
        if let items = try? fm.contentsOfDirectory(at: ImageStore.mediaDir, includingPropertiesForKeys: nil) {
            for u in items {
                let name = u.lastPathComponent
                if name == "covers" || name == "characters" { continue }
                try? fm.removeItem(at: u)
            }
        }
        images.version += 1
    }

    // MARK: About

    private var aboutCard: some View {
        card("ABOUT") {
            Text("Lantern Lite \u{00B7} v0.7").font(.footnote.weight(.semibold)).foregroundStyle(.white)
            Text("100% local AI visual novel on your iPhone \u{2014} no accounts, no ads, no subscriptions. Stories are written by the GGUF model on-device; painted art comes from your own PC's Lantern + ComfyUI or the on-device Core ML fallback.")
                .font(.caption).foregroundStyle(.white.opacity(0.55))
        }
    }

    // MARK: Helpers

    private func card<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(label).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.45))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(.white.opacity(0.05)))
    }

    private func toggle(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(label).font(.footnote).foregroundStyle(.white.opacity(0.85))
        }
        .tint(lanternAccent)
    }
}
