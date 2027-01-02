import SwiftUI
import PhotosUI
import UIKit
import Combine

/// Story Studio — Zeta-style create-a-story editor for Lantern (Content / Intro / About / Play settings).
struct NewStoryView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var runner: LlamaRunner
    @StateObject private var studio: StudioController
    let onClose: () -> Void
    let onCreated: ([String: Any]) -> Void
    let onSaved: (([String: Any]) -> Void)?
    var embedded: Bool = false

    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.playerName") private var profilePlayerName = "Traveler"
    @AppStorage("lantern.textEngine") private var textEngine = "phone"
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var creating = false

    init(library: LibraryStore, runner: LlamaRunner, editingStory: [String: Any]? = nil,
         onClose: @escaping () -> Void, onCreated: @escaping ([String: Any]) -> Void,
         onSaved: (([String: Any]) -> Void)? = nil, embedded: Bool = false) {
        self.library = library
        self.runner = runner
        self.onClose = onClose
        self.onCreated = onCreated
        self.onSaved = onSaved
        self.embedded = embedded
        _studio = StateObject(wrappedValue: StudioController(library: library, runner: runner, editingStory: editingStory))
    }

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }

    var body: some View {
        Group {
            if embedded {
                studioBody
            } else {
                ZStack {
                    LanternBackdrop(blobs: true, blobAccent: accent)
                    studioBody
                }
            }
        }
        .preferredColorScheme(.dark)
        .photosPicker(isPresented: coverPickerShown, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            let target: StudioPhotoTarget = studio.photoTarget ?? .cover
            pickedPhoto = nil
            Task { await studio.handlePickedPhoto(item, target: target) }
        }
        .fullScreenCover(item: $studio.charEditor) { _ in
            StudioCharacterEditorView(studio: studio)
        }
        .sheet(item: bgSheetItem) { _ in
            StudioBackgroundEditorView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .sheet(item: $studio.introEditor) { _ in
            StudioIntroEditorView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: npcSheetShown) {
            StudioPickNPCView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .onReceive(NotificationCenter.default.publisher(for: .lanternDraftSynced)) { _ in
            studio.reloadDraftFromSync()
        }
    }

    private var coverPickerShown: Binding<Bool> {
        Binding(get: { studio.photoTarget == .cover }, set: { if !$0 { studio.photoTarget = nil } })
    }

    // The Create intro sheet owns its own background editor / NPC picker sheets; keep the
    // workspace's outer sheets inactive while it is open so they don't double-present.
    private var bgSheetItem: Binding<StudioBgEditor?> {
        Binding(get: { studio.introEditor == nil ? studio.bgEditor : nil },
                set: { studio.bgEditor = $0 })
    }

    private var npcSheetShown: Binding<Bool> {
        Binding(get: { studio.introEditor == nil && studio.showPickNPC },
                set: { studio.showPickNPC = $0 })
    }

    private var studioBody: some View {
        VStack(spacing: 0) {
            topBar
            tabBar
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        StudioChipsView(studio: studio)
                        Text(studioNote)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                            .frame(maxWidth: .infinity, alignment: .center)
                            .multilineTextAlignment(.center)
                        if let flash = studio.flash {
                            Text(flash)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white.opacity(0.92))
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.10)))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        }
                        tabContent
                        if !embedded {
                            Color.clear.frame(height: 1).id("newstory-features")
                        }
                        bottomControls
                            .id("newstory-bottom")
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 4)
                    .padding(.bottom, 28)
                    .dismissKeyboardOnTap()
                }
                .scrollDismissesKeyboard(.immediately)
                .onAppear { uitestScrollNewStory(proxy) }
            }
        }
        .lanternSwipe(enabled: !studio.draggingSlider, onBack: { swipeBack() }, onForward: { swipeForward() })
    }

    private func uitestScrollNewStory(_ proxy: ScrollViewProxy) {
        let spec = uitestArg("lantern.uitest.newstory")
        guard !spec.isEmpty else { return }
        let id = spec == "bottom" ? "newstory-bottom" : "newstory-features"
        for delay in [0.4, 0.9, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                withoutAnimation { proxy.scrollTo(id, anchor: spec == "bottom" ? .bottom : .top) }
            }
        }
    }

    private var studioNote: String {
        if studio.isEditing {
            return studio.coreValid
                ? "Changes save to this story only; its saved beats and progress stay untouched."
                : "Fill in the required Story Studio sections to save changes."
        }
        return studio.coreValid
            ? "Everything required for Play test is ready. About text and cover image are optional."
            : "Complete everything except about text and cover image to test play."
    }

    // MARK: Top bar

    private var topBar: some View {
        HStack(spacing: 8) {
            Button {
                if !studio.busy.isEmpty { return }
                onClose()
            } label: {
                if embedded {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.left").font(.footnote.weight(.bold))
                        Text(studio.isEditing ? "Back" : "Create").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.white.opacity(0.9))
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(Capsule().fill(Color.white.opacity(0.14)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                } else {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).foregroundStyle(.white)
                        .glassCircle(size: 32, tintOpacity: 0.34)
                }
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier(embedded ? "newstory-back" : "newstory-close")
            Spacer(minLength: 4)
            Text("Saved")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.55))
            Menu {
                Button(role: .destructive) {
                    studio.resetDraft()
                } label: { Label(studio.isEditing ? "Reset changes" : "Reset draft", systemImage: "arrow.counterclockwise") }
                Button {
                    studio.draft.playSettings = StudioPlaySettings()
                    studio.show("Play settings reset.")
                } label: { Label("Reset play settings", systemImage: "slider.horizontal.3") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.82))
                    .frame(width: 28, height: 30)
                    .contentShape(Rectangle())
            }
            if !studio.isEditing {
                Button { playTest() } label: {
                    Text("Play test")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(studio.coreValid ? 0.9 : 0.4))
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.14)))
                }
                .buttonStyle(PressableButtonStyle())
                .disabled(!studio.coreValid || creating || !studio.busy.isEmpty)
            }
            Button { beginStory() } label: {
                Text(studio.isEditing ? "Save changes" : "Create story")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white.opacity(studio.coreValid ? 0.95 : 0.4))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 10).fill(accent.opacity(studio.coreValid ? 0.85 : 0.35)))
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(!studio.coreValid || creating || !studio.busy.isEmpty)
            .accessibilityIdentifier(studio.isEditing ? "newstory-save" : "newstory-begin")
        }
        .padding(.horizontal, 12)
        .padding(.top, embedded ? 4 : 8)
        .padding(.bottom, 8)
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(StudioTab.allCases) { tab in
                Button {
                    studio.go(tab)
                } label: {
                    VStack(spacing: 6) {
                        Text(tab.rawValue)
                            .font(.caption.weight(studio.tab == tab ? .bold : .semibold))
                            .foregroundStyle(studio.tab == tab ? .white : .white.opacity(0.5))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Rectangle()
                            .fill(studio.tab == tab ? accent : Color.clear)
                            .frame(height: 2)
                    }
                    .padding(.top, 10)
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .bottom)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("studio-tab-\(tab.rawValue)")
            }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder
    private var tabContent: some View {
        switch studio.tab {
        case .content: StudioContentTabView(studio: studio, accent: accent)
        case .intro: StudioIntroTabView(studio: studio, accent: accent)
        case .about: StudioAboutTabView(studio: studio, accent: accent)
        case .settings: StudioSettingsTabView(studio: studio, accent: accent, textEngine: $textEngine)
        }
    }

    private var bottomControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if studio.tab != .content {
                    Button { step(-1) } label: {
                        Text("\u{2039} Back")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.86))
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.12)))
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                if studio.tab != .settings {
                    Button { step(1) } label: {
                        Text("Next \u{203A}")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white.opacity(0.92))
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.15)))
                    }
                    .buttonStyle(PressableButtonStyle())
                } else {
                    Button { beginStory() } label: {
                        Text(studio.isEditing ? "Save changes \u{2192}" : "Create story \u{2192}")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                            .frame(maxWidth: .infinity).padding(.vertical, 11)
                            .background(RoundedRectangle(cornerRadius: 12).fill(accent))
                            .shadow(color: accent.opacity(0.28), radius: 10, x: 0, y: 5)
                    }
                    .buttonStyle(PressableButtonStyle())
                    .disabled(!studio.coreValid || creating || !studio.busy.isEmpty)
                    .opacity(studio.coreValid ? 1 : 0.45)
                }
            }
            Text(studio.isEditing
                 ? "Changes save to this story only. Saved beats and progress stay untouched."
                 : "Drafts save automatically on this device. Your characters, images and ideas stay private on your machine.")
                .font(.caption2)
                .foregroundStyle(.white.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            if !embedded {
                Button { onClose() } label: {
                    Text("Cancel")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(Color.white.opacity(0.09)))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("newstory-cancel")
            }
        }
        .padding(.top, 2)
    }

    private func step(_ dir: Int) {
        let all = StudioTab.allCases
        guard let idx = all.firstIndex(of: studio.tab) else { return }
        let next = max(0, min(all.count - 1, idx + dir))
        studio.go(all[next])
    }

    /// Swipe right: previous tab (or back to the Create page from the first tab).
    private func swipeBack() {
        let all = StudioTab.allCases
        guard let idx = all.firstIndex(of: studio.tab) else { return }
        if idx > 0 { studio.go(all[idx - 1]) }
        else if studio.busy.isEmpty { onClose() }
    }

    /// Swipe left: next tab.
    private func swipeForward() {
        let all = StudioTab.allCases
        guard let idx = all.firstIndex(of: studio.tab), idx < all.count - 1 else { return }
        studio.go(all[idx + 1])
    }

    private func playTest() { beginStory() }

    private func beginStory() {
        guard !creating, studio.busy.isEmpty else { return }
        if studio.isEditing {
            guard let updated = studio.makeEditedStory() else { return }
            creating = true
            onSaved?(updated)
            creating = false
            onClose()
            return
        }
        guard let story = studio.makeStory() else { return }
        creating = true
        studio.clearAfterCreate()
        onCreated(story)
        creating = false
        onClose()
    }
}

extension StudioController {
    func resetDraft() {
        if isEditing {
            resetEditingDraft()
            show("Changes reset.")
            return
        }
        clearAfterCreate()
        show("Draft reset.")
    }
}

// MARK: - Shared studio chips

struct StudioChipsView: View {
    @ObservedObject var studio: StudioController

    private let items: [(key: String, label: String, tab: StudioTab)] = [
        ("world", "World setting", .content), ("characters", "Characters", .content),
        ("players", "Player character", .content), ("bg", "Background", .content),
        ("intro", "Intro", .intro), ("choices", "Choices", .intro),
        ("about", "About", .about), ("cover", "Cover image", .about), ("settings", "Settings", .settings),
    ]

    var body: some View {
        let c = studio.checklist()
        StudioFlowLayout(spacing: 6, lineSpacing: 6) {
            ForEach(items, id: \.key) { item in
                let ok = c[item.key] ?? false
                Button {
                    studio.go(item.tab)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                            .font(.system(size: 10, weight: .bold))
                        Text(item.label)
                            .font(.system(size: 10.5, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(ok ? Color(red: 0.56, green: 0.93, blue: 0.72) : Color(red: 1.0, green: 0.56, blue: 0.56))
                    .padding(.horizontal, 9).padding(.vertical, 5.5)
                    .background(Capsule().fill((ok ? Color.green : Color.red).opacity(0.13)))
                    .overlay(Capsule().strokeBorder((ok ? Color.green : Color.red).opacity(0.22), lineWidth: 1))
                    .fixedSize()
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity, alignment: .center)
    }
}

/// Centered wrapping flow for the checklist pills: natural pill widths, even gaps, each row
/// centered horizontally like the Zeta completion chips.
struct StudioFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxWidth == .infinity ? widest : maxWidth), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let maxWidth = bounds.width
        var rows: [[(Int, CGSize)]] = [[]]
        var x: CGFloat = 0, rowHeight: CGFloat = 0
        for (i, view) in subviews.enumerated() {
            let size = view.sizeThatFits(.unspecified)
            if !rows[rows.count - 1].isEmpty && x + size.width > maxWidth {
                rows.append([])
                x = 0
                rowHeight = 0
            }
            rows[rows.count - 1].append((i, size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        var y = bounds.minY
        for row in rows where !row.isEmpty {
            let rowWidth = row.reduce(0) { $0 + $1.1.width } + spacing * CGFloat(max(0, row.count - 1))
            let h = row.map { $0.1.height }.max() ?? 0
            var rx = bounds.minX + max(0, (maxWidth - rowWidth) / 2)
            for (i, size) in row {
                subviews[i].place(at: CGPoint(x: rx, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
                rx += size.width + spacing
            }
            y += h + lineSpacing
        }
    }
}

// MARK: - Reusable style pieces

struct StudioCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassSurface(radius: 20, tintOpacity: 0.34, border: Color.white.opacity(0.16),
                          shadowOpacity: 0.18, shadowRadius: 14, shadowY: 7, topHighlight: true)
    }
}

struct StudioHeader: View {
    let title: String
    var trailing: String = ""
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
            if !trailing.isEmpty {
                Text(trailing).font(.caption2).foregroundStyle(.white.opacity(0.54))
            }
            Spacer(minLength: 0)
        }
    }
}

struct StudioSmallButton: View {
    let title: String
    var icon: String = ""
    var filled: Bool = true
    var accent: Color = lanternAccent
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if !icon.isEmpty { Image(systemName: icon).font(.caption2.weight(.bold)) }
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.78)
            }
            .foregroundStyle(filled ? Color.white.opacity(disabled ? 0.4 : 0.94) : Color.white.opacity(disabled ? 0.35 : 0.72))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(filled ? Color.white.opacity(0.13) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(filled ? Color.white.opacity(0.10) : Color.white.opacity(0.09), lineWidth: 1))
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(disabled)
    }
}

struct StudioCounterField: View {
    let placeholder: String
    @Binding var text: String
    var maxChars: Int
    var lines: Int = 1
    var keyboard: UIKeyboardType = .default

    var body: some View {
        VStack(alignment: .trailing, spacing: 3) {
            Group {
                if lines > 1 {
                    TextField(placeholder, text: $text, axis: .vertical)
                        .lineLimit(lines...max(lines + 4, 6))
                } else {
                    TextField(placeholder, text: $text)
                }
            }
            .font(.footnote)
            .foregroundStyle(.white)
            .keyboardType(keyboard)
            .padding(.horizontal, 11).padding(.vertical, 10)
            .padding(.trailing, 38)
            .glassField(radius: 11)
            .onChange(of: text) { _, v in if v.count > maxChars { text = String(v.prefix(maxChars)) } }
            .overlay(alignment: .trailing) {
                Text("\(text.count)/\(maxChars)")
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.trailing, 10)
            }
        }
    }
}

struct StudioLabel: View {
    let text: String
    var hint: String = ""
    var body: some View {
        HStack(spacing: 4) {
            Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.75))
            if !hint.isEmpty { Text(hint).font(.caption2).foregroundStyle(.white.opacity(0.48)).lineLimit(1) }
        }
    }
}
