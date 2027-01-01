import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Clear the remembered custom-story draft (used after a story is created or when discarded).
func clearNewStoryDraft() {
    let keys = ["title", "desc", "tone", "style", "playerName", "playerPronouns", "playerSeeded",
                "playerRole", "charName", "charRole", "charLook",
                "setting", "opening", "dice", "phone", "status", "cover", "bg", "char",
                "rpPov", "rpTense", "rpLength", "rpEmphasis", "rpPacing", "rpDifficulty", "rpGenre", "rpVoice"]
    for key in keys { UserDefaults.standard.removeObject(forKey: "lantern.draft." + key) }
    UserDefaults.standard.removeObject(forKey: "lantern.draft.studio")
}

/// Start screen — port of the PC site: hero, status pills, search, purple accordion panels
/// (Choose a story / Create your own story / Saved stories), sync, footer.
struct LibraryView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var store: ModelStore
    @ObservedObject var runner: LlamaRunner
    /// Story details page, presented as an overlay at the app root (ContentView).
    @Binding var detailTarget: StoryDetailTarget?
    let onOpenStory: ([String: Any]) -> Void

    enum StartTab: String, CaseIterable, Hashable {
        case choose, create, saved, profile
        var title: String {
            switch self {
            case .choose: return "Choose"
            case .create: return "Create"
            case .saved: return "Saved"
            case .profile: return "Profile"
            }
        }
        var icon: String {
            switch self {
            case .choose: return "books.vertical.fill"
            case .create: return "square.and.pencil"
            case .saved: return "bookmark.fill"
            case .profile: return "person.crop.circle.fill"
            }
        }
    }

    @AppStorage("lantern.serverURL") private var serverURL = ""
    @AppStorage("lantern.mood") private var backdropMood = "dusk"
    @AppStorage("lantern.playerName") private var playerName = "Traveler"
    @AppStorage("lantern.accentHex") private var accentHex = "#f0a75a"
    @AppStorage("lantern.selectedEngine") private var selectedEngine = "anima"
    @ObservedObject private var images = ImageStore.shared
    @State private var tab: StartTab = .choose
    @State private var passcode = ""
    @State private var search = ""
    @State private var savedSearch = ""
    @State private var showImporter = false
    @State private var importMsg = ""
    @State private var showSyncCard = false
    @State private var ollamaModels: [String] = []
    @State private var comfyReady = false
    @State private var pendingDelete: StorySummary?
    @State private var confirmDeleteAll = false
    @State private var findingPC = false
    @State private var discoverMsg = ""
    @State private var discoveryCandidates: [String] = []
    @State private var exportBusyKey = ""
    @State private var exportMsg = ""
    @State private var exportedFile: ExportedFile?
    @State private var importBusy = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var createEditorOpen = false
    @State private var showDiscardDraft = false
    @State private var draftRevision = 0

    private var accent: Color { accentHex.isEmpty ? lanternAccent : Color(hex: accentHex) }
    private var q: String { search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
    private var sq: String { savedSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    /// PC search: every word must appear somewhere in the haystack.
    private func matchesAll(_ hay: String, _ query: String) -> Bool {
        let words = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !words.isEmpty else { return true }
        let low = hay.lowercased()
        return words.allSatisfy { low.contains($0.lowercased()) }
    }

    private var filteredStories: [StorySummary] {
        guard !sq.isEmpty else { return library.stories }
        return library.stories.filter { s in
            let hay = library.searchHay[s.id] ?? [s.title, s.character_name ?? "", s.description ?? ""].joined(separator: " ")
            return matchesAll(hay, sq)
        }
    }

    private var filteredPresets: [[String: Any]] {
        guard !q.isEmpty else { return library.presets }
        return library.presets.filter { p in
            let ch = (p["character"] as? [String: Any]) ?? [:]
            var hay = [storyString(p["title"]), storyString(p["tagline"]), storyString(p["premise"]),
                       storyString(p["player_role"]), storyString(ch["name"]), storyString(ch["role"])].joined(separator: " ")
            // Presets store the art style PROMPT in "art_style" (not the style id): match either.
            if let st = library.artStyles.first(where: {
                storyString($0["prompt"]) == storyString(p["art_style"]) || storyString($0["id"]) == storyString(p["art_style"])
            }) {
                hay += " " + storyString(st["label"]) + " " + storyString(st["prompt"])
            }
            return matchesAll(hay, q)
        }
    }

    /// PC `lastStory`: the story most recently opened, else the newest one with beats.
    private var continueStory: StorySummary? {
        let lastID = UserDefaults.standard.string(forKey: "lantern.lastStoryID") ?? ""
        if !lastID.isEmpty, let s = library.stories.first(where: { $0.id == lastID }) { return s }
        return library.stories.first(where: { ($0.turns ?? 0) > 0 })
    }

    var body: some View {
        // Native system TabView: on iOS 26/27 this gets the real system Liquid Glass tab bar
        // (same component Instagram and other system apps use), including scroll-edge behavior.
        TabView(selection: $tab) {
            withPageBackdrop(choosePage)
                .tag(StartTab.choose)
                .tabItem { Label(StartTab.choose.title, systemImage: StartTab.choose.icon) }
            withPageBackdrop(createRoot)
                .toolbar(createEditorOpen ? Visibility.hidden : Visibility.visible, for: .tabBar)
                .tag(StartTab.create)
                .tabItem { Label(StartTab.create.title, systemImage: StartTab.create.icon) }
            withPageBackdrop(savedPage)
                .tag(StartTab.saved)
                .tabItem { Label(StartTab.saved.title, systemImage: StartTab.saved.icon) }
                .badge(library.stories.count)
            withPageBackdrop(profileRoot)
                .tag(StartTab.profile)
                .tabItem { Label(StartTab.profile.title, systemImage: StartTab.profile.icon) }
        }
        .tint(accent)
        .confirmationDialog(
            pendingDelete.map { "Delete \u{201C}\($0.title)\u{201D} from this phone and your PC?" } ?? "",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete story", role: .destructive) {
                if let s = pendingDelete { library.deleteStory(id: s.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .zip]) { result in
            importPicked(result)
        }
        .sheet(item: $exportedFile) { file in
            ExportShareSheet(file: file)
        }
        .onAppear {
            tab = .choose
            if library.savedToken.isEmpty || library.syncNeedsRepair { showSyncCard = true }
            if passcode.isEmpty, let stored = SyncKeychain.read(), !stored.isEmpty { passcode = stored }
            applyTabBadgeColor()
        }
        .onChange(of: accentHex) { _, _ in applyTabBadgeColor() }
        .onChange(of: library.stories.count) { _, _ in applyTabBadgeColor() }
        .task { refreshStatus() }
    }

    /// Native TabView badges are always system red; recolour the Saved badge to the current accent.
    private func applyTabBadgeColor() {
        let fill = UIColor(accent)
        let text = UIColor(red: 0.09, green: 0.07, blue: 0.04, alpha: 1)
        UITabBarItem.appearance().badgeColor = fill
        UITabBarItem.appearance().setBadgeTextAttributes([.foregroundColor: text], for: .normal)
        let apply = {
            if let tbc = Self.findTabBarController() {
                tbc.tabBar.items?.forEach {
                    $0.badgeColor = fill
                    $0.setBadgeTextAttributes([.foregroundColor: text], for: .normal)
                }
            }
        }
        DispatchQueue.main.async(execute: apply)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: apply)
    }

    private static func findTabBarController() -> UITabBarController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first
        for window in scene?.windows ?? [] {
            if let found = findTabBar(in: window.rootViewController) { return found }
        }
        return nil
    }

    private static func findTabBar(in vc: UIViewController?) -> UITabBarController? {
        guard let vc else { return nil }
        if let tbc = vc as? UITabBarController { return tbc }
        for child in vc.children {
            if let found = findTabBar(in: child) { return found }
        }
        return findTabBar(in: vc.presentedViewController)
    }

    private func setCreateEditor(_ open: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.30)) {
            createEditorOpen = open
        }
    }

    /// Native TabView on iOS 26 gives its own opaque host background; paint the dusk backdrop inside
    /// each tab so the gradient (and the glass tab bar's blur) see it instead of black.
    private func withPageBackdrop<Content: View>(_ content: Content) -> some View {
        ZStack {
            LanternBackdrop(mood: backdropMood, blobs: true, blobAccent: accent, motion: true)
                .ignoresSafeArea()
            content
        }
    }

    @ViewBuilder
    private var createRoot: some View {
        ZStack {
            if createEditorOpen {
                NewStoryView(library: library, runner: runner, onClose: {
                    setCreateEditor(false)
                }, onCreated: { story in
                    library.storeStory(story)
                    onOpenStory(story)
                }, embedded: true)
                .toolbar(.hidden, for: .tabBar)
                .transition(.asymmetric(
                    insertion: .move(edge: .trailing).combined(with: .opacity),
                    removal: .move(edge: .trailing).combined(with: .opacity)))
                .zIndex(1)
            } else {
                createPage
                    .transition(.asymmetric(
                        insertion: .move(edge: .leading).combined(with: .opacity),
                        removal: .move(edge: .leading).combined(with: .opacity)))
                    .zIndex(0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var profileRoot: some View {
        ProfileView(library: library, store: store, runner: runner, onClose: {
            withoutAnimation { tab = .choose }
        }, embedded: true)
    }

    @ViewBuilder
    private var pageContent: some View {
        switch tab {
        case .choose:
            choosePage
        case .create:
            if createEditorOpen {
                NewStoryView(library: library, runner: runner, onClose: {
                    setCreateEditor(false)
                }, onCreated: { story in
                    library.storeStory(story)
                    onOpenStory(story)
                }, embedded: true)
                .toolbar(.hidden, for: .tabBar)
            } else {
                createPage
            }
        case .saved:
            savedPage
        case .profile:
            ProfileView(library: library, store: store, runner: runner, onClose: {
                withoutAnimation { tab = .choose }
            }, embedded: true)
        }
    }

    private var tabBar: some View {
        // iOS 26/27-style floating Liquid Glass tab bar: translucent material, bright specular rim,
        // and a glass capsule highlight behind the active tab.
        HStack(spacing: 4) {
            ForEach(StartTab.allCases, id: \.self) { t in
                Button {
                    guard tab != t else { return }
                    withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.22)) { tab = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.icon)
                            .font(.system(size: 21, weight: .semibold))
                            .foregroundStyle(tab == t ? accent : Color.white.opacity(0.82))
                            .shadow(color: tab == t ? accent.opacity(0.45) : .clear, radius: 7)
                            .overlay(alignment: .topTrailing) {
                                if t == .saved && !library.stories.isEmpty {
                                    Text("\(library.stories.count)")
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                                        .padding(.horizontal, 4).padding(.vertical, 1)
                                        .background(Capsule().fill(accent))
                                        .offset(x: 10, y: -5)
                                }
                            }
                        Text(t.title)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tab == t ? Color.white : Color.white.opacity(0.80))
                    }
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background {
                        if tab == t {
                            ZStack {
                                if lanternLiquidGlassOn() {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.ultraThinMaterial)
                                } else {
                                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.white.opacity(0.15))
                                }
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(LinearGradient(colors: [accent.opacity(0.36), accent.opacity(0.15)],
                                                         startPoint: .top, endPoint: .bottom))
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .fill(LinearGradient(colors: [Color.white.opacity(0.21), .clear],
                                                         startPoint: .top, endPoint: .center))
                            }
                            .shadow(color: accent.opacity(0.22), radius: 10, x: 0, y: 4)
                        }
                    }
                    .overlay {
                        if tab == t {
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(LinearGradient(colors: [Color.white.opacity(0.58), accent.opacity(0.48)],
                                                             startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                }
                .buttonStyle(PressableButtonStyle(scale: 0.98))
                .accessibilityIdentifier("tab-\(t.rawValue)")
            }
        }
        .padding(6)
        .background {
            ZStack {
                if lanternLiquidGlassOn() {
                    Capsule().fill(.ultraThinMaterial)
                } else {
                    Capsule().fill(Color(red: 42.0 / 255.0, green: 39.0 / 255.0, blue: 58.0 / 255.0))
                }
                Capsule().fill(LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.05)],
                                              startPoint: .top, endPoint: .bottom))
                Capsule().fill(accent.opacity(0.07))
            }
            .overlay(
                Capsule().strokeBorder(
                    LinearGradient(colors: [Color.white.opacity(0.52), Color.white.opacity(0.14)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.42), radius: 24, x: 0, y: 14)
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 6)
    }

    // MARK: Pages

    private var choosePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LanternTopBar(accent: accent)
                hero
                pillsRow
                searchBar
                choosePanel.id("sec-starters")
            }
            .padding(.horizontal, 18)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var savedPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LanternTopBar(accent: accent)
                pageHeading("SAVED STORIES", "Saved stories",
                            "Continue or manage stories you\u{2019}ve started \u{2014} \(library.stories.count) saved")
                savedSearchBar
                savedListContent
                importRow.id("sec-import")
                if !library.hasSyncCredentials {
                    syncToggle.id("sec-sync")
                    if showSyncCard || library.syncNeedsRepair { syncCard }
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    // MARK: Create page (simple landing + drafts + created stories)

    private var draftHasContent: Bool {
        _ = draftRevision
        let sd = StudioStore.load()
        if !sd.title.trimmingCharacters(in: .whitespaces).isEmpty || !sd.worldSetting.trimmingCharacters(in: .whitespaces).isEmpty
            || !sd.characters.isEmpty || !sd.playerCharacters.isEmpty || !sd.backgrounds.isEmpty || !sd.introTurns.isEmpty {
            return true
        }
        let ud = UserDefaults.standard
        let textKeys = ["title", "desc", "tone", "style", "playerRole", "charName", "charRole", "charLook", "setting", "opening"]
        for k in textKeys {
            if !(ud.string(forKey: "lantern.draft." + k) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return true
            }
        }
        for k in ["cover", "bg", "char"] {
            if !(ud.string(forKey: "lantern.draft." + k) ?? "").isEmpty { return true }
        }
        let draftName = (ud.string(forKey: "lantern.draft.playerName") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let profileName = (ud.string(forKey: "lantern.playerName") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let draftPronouns = ud.string(forKey: "lantern.draft.playerPronouns") ?? ""
        let profilePronouns = ud.string(forKey: "lantern.pronouns") ?? ""
        if draftName != profileName || draftPronouns != profilePronouns { return true }
        if ud.object(forKey: "lantern.draft.dice") != nil, !ud.bool(forKey: "lantern.draft.dice") { return true }
        if ud.bool(forKey: "lantern.draft.phone") || ud.bool(forKey: "lantern.draft.status") { return true }
        return false
    }

    private var draftInfo: (title: String, charName: String, cover: String) {
        _ = draftRevision
        let sd = StudioStore.load()
        if !sd.title.isEmpty || !sd.characters.isEmpty || !sd.coverImage.isEmpty {
            return (sd.title, sd.characters.first?.name ?? "", sd.coverImage)
        }
        let ud = UserDefaults.standard
        let title = (ud.string(forKey: "lantern.draft.title") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let char = (ud.string(forKey: "lantern.draft.charName") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cover = ud.string(forKey: "lantern.draft.cover") ?? ""
        return (title, char, cover)
    }

    private var customStories: [StorySummary] {
        library.stories.filter { ($0.preset_id ?? "") == "custom" }
    }

    private var createPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                LanternTopBar(accent: accent)
                pageHeading("CREATE A STORY", "Create your own story", "Bring your own characters, setting and opening scene.")
                createCTA
                if draftHasContent { draftSection }
                if !customStories.isEmpty { createdStoriesSection }
            }
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var createCTA: some View {
        VStack(spacing: 15) {
            Text("Want to make your own story?")
                .font(.system(size: 21, weight: .heavy))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Button {
                setCreateEditor(true)
            } label: {
                Text("Create a story")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(Color(red: 0.09, green: 0.07, blue: 0.04))
                    .padding(.horizontal, 24).padding(.vertical, 11)
                    .background(Capsule().fill(accent))
                    .shadow(color: accent.opacity(0.3), radius: 12, x: 0, y: 6)
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("create-story-button")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32).padding(.horizontal, 16)
        .staticGlass(radius: 24, tintOpacity: 0.3, border: Color.white.opacity(0.18),
                      shadowOpacity: 0.2, shadowRadius: 16, shadowY: 8, topHighlight: true)
    }

    private var draftSection: some View {
        let d = draftInfo
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Drafts").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Spacer(minLength: 8)
                Text("1").font(.caption).foregroundStyle(.white.opacity(0.67))
            }
            HStack(spacing: 10) {
                Button {
                    setCreateEditor(true)
                } label: {
                    HStack(spacing: 10) {
                        Group {
                            if let img = ImageStore.uiImage(ref: d.cover, maxPixel: 160) {
                                Image(uiImage: img).resizable().scaledToFill()
                            } else {
                                Text(String((d.title.isEmpty ? (d.charName.isEmpty ? "D" : d.charName) : d.title).prefix(1)).uppercased())
                                    .font(.headline.weight(.bold)).foregroundStyle(.white.opacity(0.9))
                            }
                        }
                        .frame(width: 42, height: 42)
                        .background(Color.white.opacity(0.17))
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.title.isEmpty ? (d.charName.isEmpty ? "Untitled draft" : d.charName) : d.title)
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                            Text((d.charName.isEmpty ? "No character yet" : d.charName) + " \u{00B7} Draft \u{00B7} not started")
                                .font(.caption2).foregroundStyle(.white.opacity(0.67)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("draft-row")
                Button {
                    showDiscardDraft = true
                } label: {
                    Image(systemName: "trash").font(.footnote).foregroundStyle(.white.opacity(0.7))
                        .staticGlassCircle(size: 32, tintOpacity: 0.3)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Discard draft")
            }
            .padding(10)
            .innerCard(radius: 16)
        }
        .confirmationDialog("Discard this draft?", isPresented: $showDiscardDraft, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) {
                clearNewStoryDraft()
                draftRevision += 1
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var createdStoriesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Your stories").font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Spacer(minLength: 8)
                Text("\(customStories.count)").font(.caption).foregroundStyle(.white.opacity(0.67))
            }
            ForEach(customStories) { s in storyRow(s) }
        }
        .padding(.top, 2)
    }

    private func pageHeading(_ kicker: String, _ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(kicker).font(.caption2.weight(.bold)).tracking(1.8).foregroundStyle(accent.opacity(0.9))
            Text(title).font(.system(size: 28, weight: .heavy)).foregroundStyle(.white)
            Text(subtitle).font(.footnote).foregroundStyle(.white.opacity(0.7))
        }
        .padding(.top, 2)
    }

    @ViewBuilder
    private var savedListContent: some View {
        if filteredStories.isEmpty {
            Text(sq.isEmpty ? "No stories on this phone yet. Start one from the Choose tab."
                            : "No saved stories match \u{201C}\(savedSearch)\u{201D}.")
                .font(.footnote).foregroundStyle(.white.opacity(0.73))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 12)
        } else {
            if sq.isEmpty, let latest = library.stories.first {
                continueCard(latest)
            }
            ForEach(sq.isEmpty ? Array(filteredStories.dropFirst()) : filteredStories) { s in
                storyRow(s)
            }
            if !exportMsg.isEmpty {
                Text(exportMsg).font(.caption).foregroundStyle(.white.opacity(0.68))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if sq.isEmpty && !library.stories.isEmpty {
                Button(role: .destructive) {
                    confirmDeleteAll = true
                } label: {
                    Text("Delete all saved stories").font(.caption.weight(.semibold))
                        .foregroundStyle(lanternRed.opacity(0.9))
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(Capsule().fill(Color.red.opacity(0.1)))
                        .overlay(Capsule().strokeBorder(lanternRed.opacity(0.25), lineWidth: 1))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("delete-all-stories")
                .padding(.top, 4)
                .confirmationDialog("Delete all saved stories from this phone and your PC?",
                                    isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                    Button("Delete all", role: .destructive) { library.deleteAllStories() }
                    Button("Cancel", role: .cancel) {}
                } message: {
                    Text("When sync is on, this also deletes every saved story on your PC. Starter stories are not affected.")
                }
            }
        }
    }

    private var savedSearchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.footnote).foregroundStyle(.white.opacity(0.62))
            TextField("Search saved stories\u{2026}", text: $savedSearch)
                .font(.footnote)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
                .accessibilityIdentifier("saved-search")
            if !savedSearch.isEmpty {
                Button { savedSearch = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.footnote).foregroundStyle(.white.opacity(0.57))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .staticGlass(radius: 16, tintOpacity: 0.3, border: Color.white.opacity(0.18),
                      shadowOpacity: 0.16, shadowRadius: 12, shadowY: 5)
    }

    private func presentDetail(_ target: StoryDetailTarget) {
        guard detailTarget == nil else { return }
        withAnimation(.easeInOut(duration: 0.32)) { detailTarget = target }
    }

    private func closeDetail() {
        withAnimation(.easeInOut(duration: 0.26)) { detailTarget = nil }
    }

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("CHOOSE A STORY")
                .font(.caption2.weight(.bold)).tracking(1.6).foregroundStyle(accent.opacity(0.9))
            Text("Stories painted on your\nown machine.")
                .font(.system(size: 34, weight: .heavy))
                .foregroundStyle(.white)
                .lineSpacing(-2)
                .minimumScaleFactor(0.8)
                .lineLimit(2)
            Text("A local model writes every beat. A local image model paints the scene. Nothing leaves your PC.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.74))
                .lineSpacing(2)
        }
        .padding(.top, 4)
    }

    private var pillsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if let latest = continueStory {
                    Button {
                        if let d = library.storyDict(id: latest.id) { onOpenStory(d) }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill").font(.system(size: 10, weight: .bold)).foregroundStyle(accent)
                            Text("Continue: \(latest.title)").font(.caption.weight(.semibold)).lineLimit(1).foregroundStyle(.white)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .staticGlassCapsule(tint: accent, tintOpacity: 0.16, border: accent.opacity(0.45),
                                      shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                statusPill(dot: .green, text: ollamaPillText)
                statusPill(dot: comfyReady ? .green : .orange, text: comfyPillText)
                Button {
                    refreshStatus(forceProfile: true)
                } label: {
                    Image(systemName: "arrow.clockwise").font(.footnote.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.86))
                        .staticGlassCircle(size: 32, tintOpacity: 0.36)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityLabel("Refresh")
                .accessibilityIdentifier("refresh-status")
            }
        }
        .scrollClipDisabled()
    }

    private var ollamaPillText: String {
        if !ollamaModels.isEmpty {
            return "Ollama ready \u{00B7} \(ollamaModels.count) model\(ollamaModels.count == 1 ? "" : "s")"
        }
        return "On-device model ready"
    }
    private var comfyPillText: String {
        let eng = selectedEngine == "noobai" ? "NoobAI" : "Anima"
        if comfyReady { return "ComfyUI ready \u{00B7} \(eng) backgrounds on" }
        if images.canPaint { return "ComfyUI offline \u{00B7} text still works" }
        return "PC art: sync first"
    }

    private func refreshStatus(forceProfile: Bool = false) {
        library.reload()
        library.ensureCovers()
        Task {
            await library.fetchProfile(force: forceProfile)
            guard images.canPaint else {
                comfyReady = false
                ollamaModels = []
                return
            }
            if let r = try? await images.pcGet("api/ollama/models", timeout: 8),
               let list = r["models"] as? [[String: Any]] {
                ollamaModels = list.compactMap { $0["name"] as? String }
            } else {
                ollamaModels = []
            }
            await images.fetchImageOptions()
            comfyReady = StoryLogic.boolVal(images.imageOptions["ok"])
        }
    }

    private func statusPill(dot: Color, text: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(text).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.93)).lineLimit(1)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .staticGlassCapsule(tintOpacity: 0.36, border: Color.white.opacity(0.18),
                      shadowOpacity: 0.18, shadowRadius: 10, shadowY: 4)
        .fixedSize()
    }

    // MARK: Search

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.footnote).foregroundStyle(.white.opacity(0.62))
            TextField("Search stories \u{2014} title, character, setting\u{2026}", text: $search)
                .font(.footnote)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .foregroundStyle(.white)
                .accessibilityIdentifier("library-search")
            if !search.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.footnote).foregroundStyle(.white.opacity(0.57))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .staticGlass(radius: 16, tintOpacity: 0.3, border: Color.white.opacity(0.18),
                      shadowOpacity: 0.16, shadowRadius: 12, shadowY: 5)
    }

    // MARK: Purple accordion panels (screenshot 2)

    private func panelHeader(_ title: String, _ subtitle: String, open: Bool?, chevron: String? = nil) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white)
                Text(subtitle).font(.caption).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 8)
            if let open {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.83))
                    .rotationEffect(.degrees(open ? 90 : 0))
            } else if let chevron {
                Image(systemName: chevron).font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.83))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    private func panelBg() -> some View {
        // PC `.start-acc`: a light frosted veil over the backdrop. A live blur material desaturates
        // and darkens the colour underneath, so use clear translucent white glass instead: the
        // backdrop's hue stays the same and only lifts slightly in brightness.
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return ZStack {
            shape.fill(Color.white.opacity(0.15))
            shape.fill(LinearGradient(colors: [Color.white.opacity(0.15), Color.clear],
                                      startPoint: .top, endPoint: .center))
        }
        .overlay(shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
        .compositingGroup()
        .shadow(color: .black.opacity(0.22), radius: 18, x: 0, y: 10)
    }

    private var choosePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            if filteredPresets.isEmpty {
                Text(q.isEmpty ? "Sync from your PC to bring the 25 painted starter cards over."
                               : "No starter stories match \u{201C}\(search)\u{201D}.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.68))
                    .padding(.vertical, 10)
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
        let tagline = storyString(p["tagline"])
        let tint = Color(hex: storyString(p["accent"]), fallback: accent)
        return Button {
            // Like the PC: a starter card opens the story details page first. When that starter
            // already has its one saved story, open it directly so starting never makes a duplicate.
            if let sid = library.savedStoryID(forPreset: pid) {
                presentDetail(.story(sid))
            } else {
                presentDetail(.preset(p))
            }
        } label: {
            starterCardLabel(pid: pid, title: title, tagline: tagline, tint: tint)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .accessibilityIdentifier("starter-\(pid)")
    }

    // Split into small typed pieces: one giant ZStack expression hit the SwiftUI type-checker timeout.
    private func starterCardLabel(pid: String, title: String, tagline: String, tint: Color) -> some View {
        let count = library.stories.filter { $0.preset_id == pid }.reduce(0) { $0 + ($1.turns ?? 0) }
        return ZStack(alignment: .bottomLeading) {
            starterCardCover(pid: pid, tint: tint)
            starterCardScrim
            starterCardText(title: title, tagline: tagline)
        }
        .frame(height: 118)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 1))
        .overlay(alignment: .topLeading) { starterCardBadge(count) }
    }

    @ViewBuilder
    private func starterCardCover(pid: String, tint: Color) -> some View {
        if let coverPath = library.coverFile(pid)?.path, let img = ImageStore.decodedImage(path: coverPath, maxPixel: 260) {
            Color.clear.overlay(Image(uiImage: img).resizable().scaledToFill()).clipped()
        } else {
            LinearGradient(colors: [tint.opacity(0.45), Color(red: 0.10, green: 0.09, blue: 0.20)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "sparkles").font(.title2).foregroundStyle(tint.opacity(0.55))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var starterCardScrim: some View {
        LinearGradient(stops: [
            .init(color: Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.0), location: 0.0),
            .init(color: Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.14), location: 0.30),
            .init(color: Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.50), location: 0.52),
            .init(color: Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.84), location: 0.76),
            .init(color: Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.95), location: 1.0),
        ], startPoint: .top, endPoint: .bottom)
    }

    private func starterCardText(title: String, tagline: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote.weight(.bold)).foregroundStyle(.white).lineLimit(1)
            if !tagline.isEmpty {
                Text(tagline).font(.caption2).foregroundStyle(.white.opacity(0.86)).lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(10)
    }

    /// Lightweight badge over the cover: a full material blur per card made grid scrolling stutter.
    private func starterCardBadge(_ count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "bubble.left").font(.system(size: 8, weight: .semibold))
            Text("\(count)").font(.caption2.weight(.semibold))
        }
        .foregroundStyle(.white.opacity(1))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Capsule().fill(Color(red: 8.0 / 255.0, green: 8.0 / 255.0, blue: 16.0 / 255.0).opacity(0.55)))
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.19), lineWidth: 1))
        .padding(7)
    }

    private func continueCard(_ s: StorySummary) -> some View {
        let tint = Color(hex: s.accent ?? "", fallback: accent)
        return Button {
            presentDetail(.story(s.id))
        } label: {
            HStack(spacing: 12) {
                storyThumb(s, accent: tint, size: 54, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text("CONTINUE").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(accent)
                    Text(s.title).font(.headline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text([s.character_name, "\(s.turns ?? 0) beat\(s.turns == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                        .font(.caption).foregroundStyle(.white.opacity(0.68))
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(tint)
            }
            .padding(11)
            .staticGlass(radius: 18, tint: tint, tintOpacity: 0.14, border: tint.opacity(0.36),
                          shadowOpacity: 0.22, shadowRadius: 14, shadowY: 7, topHighlight: true)
        }
        .buttonStyle(PressableButtonStyle(scale: 0.985))
        .accessibilityIdentifier("continue-card")
    }

    private func storyRow(_ s: StorySummary) -> some View {
        let fileURL = LibraryStore.storiesDir.appendingPathComponent(s.id + ".json")
        let tint = Color(hex: s.accent ?? "", fallback: accent)
        return HStack(spacing: 10) {
            Button {
                presentDetail(.story(s.id))
            } label: {
                HStack(spacing: 10) {
                    storyThumb(s, accent: tint, size: 42, radius: 9)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                        if let desc = s.description, !desc.isEmpty {
                            Text(desc).font(.caption2).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                        }
                        Text([s.character_name, "\(s.turns ?? 0) beat\(s.turns == 1 ? "" : "s")", savedDateText(s)].compactMap { $0 }.joined(separator: " \u{00B7} "))
                            .font(.caption).foregroundStyle(.white.opacity(0.67)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("saved-row-\(s.id)")
            ShareLink(item: fileURL) {
                Image(systemName: "square.and.arrow.up").font(.footnote).foregroundStyle(.white.opacity(0.8))
                    .staticGlassCircle(size: 32, tintOpacity: 0.3)
            }
            .accessibilityLabel("Export story JSON")
            Menu {
                Button {
                    exportStory(s, format: "html")
                } label: {
                    Label("Export HTML reading copy", systemImage: "doc.richtext")
                }
                Button {
                    exportStory(s, format: "pack")
                } label: {
                    Label("Export story pack (.zip)", systemImage: "shippingbox")
                }
            } label: {
                if exportBusyKey.hasPrefix(s.id + ":") {
                    ProgressView().controlSize(.small).frame(width: 32, height: 32)
                } else {
                    Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        .staticGlassCircle(size: 32, tintOpacity: 0.3)
                }
            }
            .accessibilityLabel("Export story")
            Button {
                pendingDelete = s
            } label: {
                Image(systemName: "trash").font(.footnote).foregroundStyle(.white.opacity(0.7))
                    .staticGlassCircle(size: 32, tintOpacity: 0.3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Delete story")
        }
        .padding(10)
        .innerCard(radius: 16)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous).fill(tint)
                .frame(width: 3).padding(.vertical, 7)
        }
    }

    private static let savedDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MMM d"
        return df
    }()

    private func savedDateText(_ s: StorySummary) -> String? {
        guard let u = s.updated, u > 0 else { return nil }
        return Self.savedDateFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(u)))
    }

    /// Cover for a saved story: its own cover_image (custom upload / AI cover) first, then the starter cover.
    private func storyImage(_ s: StorySummary) -> UIImage? {
        let own = s.cover_image ?? ""
        if !own.isEmpty, let img = ImageStore.uiImage(ref: own, maxPixel: 260) { return img }
        if let pid = s.preset_id {
            if let path = library.coverFile(pid)?.path, let img = ImageStore.decodedImage(path: path, maxPixel: 260) { return img }
        }
        return nil
    }

    @ViewBuilder
    private func storyThumb(_ s: StorySummary, accent tint: Color, size: CGFloat, radius: CGFloat) -> some View {
        if let img = storyImage(s) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint.opacity(0.25))
                .frame(width: size, height: size)
                .overlay(Image(systemName: "sparkles").foregroundStyle(tint))
        }
    }

    // MARK: Import / sync

    private var importRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showImporter = true
            } label: {
                HStack(spacing: 6) {
                    if importBusy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "square.and.arrow.down").font(.footnote)
                    }
                    Text(importBusy ? "Importing story pack\u{2026}" : "Import story (JSON or .zip pack)").font(.footnote.weight(.medium))
                }
                .foregroundStyle(.white.opacity(0.88))
                .padding(.horizontal, 13).padding(.vertical, 8)
                .staticGlassCapsule(tintOpacity: 0.3, border: Color.white.opacity(0.18),
                              shadowOpacity: 0.16, shadowRadius: 8, shadowY: 3)
            }
            .buttonStyle(PressableButtonStyle())
            .disabled(importBusy)
            .accessibilityIdentifier("import-json")
            if !importMsg.isEmpty {
                Text(importMsg).font(.caption).foregroundStyle(.white.opacity(0.68))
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
            guard let data = try? Data(contentsOf: url) else {
                importMsg = "Couldn't read that file."
                return
            }
            // ZIP magic "PK" (or a .zip extension) = story pack: unpacked and imported by the PC,
            // which already owns the media folders and the story library.
            let isZip = (data.count >= 2 && data[data.startIndex] == 0x50 && data[data.startIndex + 1] == 0x4B)
                || url.pathExtension.lowercased() == "zip"
            if isZip {
                guard !importBusy else { return }
                importBusy = true
                importMsg = "Importing story pack on your PC\u{2026}"
                Task {
                    let r = await library.importStoryPack(data)
                    importBusy = false
                    importMsg = r.message
                }
                return
            }
            guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = d["id"] as? String, !id.isEmpty,
                  (d["system_prompt"] as? String)?.isEmpty == false else {
                importMsg = "That file isn't a Lantern story JSON or story pack."
                return
            }
            // Only a safe filename-like id, and never silently overwrite an existing saved story.
            let safe = id.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
            guard safe == id, safe.count <= 64 else {
                importMsg = "That story has an unusable id."
                return
            }
            let dest = LibraryStore.storiesDir.appendingPathComponent(safe + ".json")
            guard !FileManager.default.fileExists(atPath: dest.path) else {
                importMsg = "A story with this id already exists on this phone \u{2014} delete it first to re-import."
                return
            }
            do {
                var storyToWrite = d
                library.avoidImportedPresetCollision(&storyToWrite, id: safe)
                let outgoing = try JSONSerialization.data(withJSONObject: storyToWrite, options: [.prettyPrinted])
                try outgoing.write(to: dest, options: .atomic)
                library.reload()
                importMsg = "Imported \u{201C}\(storyString(d["title"]))\u{201D}."
            } catch {
                importMsg = "Import failed: \(error.localizedDescription)"
            }
        }
    }

    private var syncToggle: some View {
        Button {
            withoutAnimation { showSyncCard.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: library.savedToken.isEmpty ? "wifi" : "checkmark.circle.fill")
                    .font(.caption)
                Text(library.savedToken.isEmpty ? "Connect to your PC (sync stories, covers, profile)" : "Sync from PC")
                    .font(.footnote.weight(.medium))
                Spacer()
                Image(systemName: showSyncCard ? "chevron.up" : "chevron.down").font(.caption2)
            }
            .foregroundStyle(.white.opacity(0.88))
            .padding(.horizontal, 13).padding(.vertical, 10)
            .innerCard(radius: 14)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("toggle-sync")
    }

    private var syncCard: some View {
        syncCardContent
            .padding(16)
            .background(StaticGlassSurface(radius: 20, tintOpacity: 0.44, border: Color.white.opacity(0.18),
                                           shadowOpacity: 0.22, shadowRadius: 16, shadowY: 8, topHighlight: true))
            .appearRise()
    }

    private var syncCardContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pulls your saved stories, presets, painted covers and profile (name, accent, fonts) over Wi-Fi. Passcode = your Lantern passcode.")
                .font(.caption).foregroundStyle(.white.opacity(0.67))
            field("PC address") {
                TextField("http://192.168.1.x:7777", text: $serverURL)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            field("Passcode") {
                SecureField("Lantern passcode", text: $passcode)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            Button {
                Task { await findPC() }
            } label: {
                HStack(spacing: 6) {
                    if findingPC {
                        ProgressView().tint(accent)
                    } else {
                        Image(systemName: "wifi")
                    }
                    Text(findingPC ? "Searching your Wi-Fi\u{2026}" : "Find my PC automatically").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 9)
            }
            .buttonStyle(.bordered).tint(accent)
            .disabled(findingPC || library.busy)
            .accessibilityIdentifier("find-pc")
            if !discoverMsg.isEmpty {
                Text(discoverMsg).font(.caption).foregroundStyle(.white.opacity(0.68))
            }
            if discoveryCandidates.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(discoveryCandidates, id: \.self) { url in
                            Button {
                                serverURL = url
                            } label: {
                                Text(url.replacingOccurrences(of: "http://", with: ""))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(serverURL == url ? Color.white : Color.white.opacity(0.83))
                                    .padding(.horizontal, 10).padding(.vertical, 6)
                                    .background(Capsule().fill(serverURL == url ? accent.opacity(0.5) : Color.white.opacity(0.17)))
                                    .overlay(Capsule().stroke(Color.white.opacity(0.21), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Button {
                Task {
                    await library.sync(baseURL: serverURL, passcode: passcode)
                    refreshStatus()
                }
            } label: {
                HStack {
                    if library.busy { ProgressView().tint(.white) }
                    Text(library.busy ? "Syncing…" : "Sync from PC").fontWeight(.semibold)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent).tint(accent).foregroundStyle(.white)
            // No passcode required up front: a PC without a passcode syncs with `open`, and a
            // protected PC reports "enter its passcode" from sync().
            .disabled(library.busy)
            if !library.status.isEmpty {
                Text(library.status).font(.caption).foregroundStyle(.white.opacity(0.68))
            }
            if let err = library.error {
                Text(err).font(.caption).foregroundStyle(lanternRed)
            }
        }
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label.uppercased()).font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.57))
            content()
                .padding(11)
                .glassField(radius: 12)
                .foregroundStyle(.white)
        }
    }

    // MARK: LAN auto-discovery + exports

    /// "Find my PC automatically": UDP-broadcast discovery on the local Wi-Fi, then fill the PC
    /// address field with the first PC that answered (extra PCs appear as pick-one chips).
    private func findPC() async {
        guard !findingPC else { return }
        findingPC = true
        discoverMsg = "Looking for Lantern on your Wi-Fi\u{2026}"
        discoveryCandidates = []
        let found = await library.discoverPC()
        findingPC = false
        discoveryCandidates = found
        if let first = found.first {
            serverURL = first
            discoverMsg = found.count == 1
                ? "Found your PC at \(first). Tap Sync from PC to pair."
                : "Found \(found.count) Lantern PCs \u{2014} pick yours below, then tap Sync from PC."
        } else {
            discoverMsg = "No PC answered. Make sure Lantern is running on your PC and both are on the same Wi-Fi. If iOS asked to allow Local Network access for Lantern Lite, turn it on in Settings \u{203A} Privacy & Security \u{203A} Local Network."
        }
    }

    /// Ask the PC for an HTML reading copy or a `.lanternpack.zip`, save it to a temp file and
    /// present a ShareLink sheet for it.
    private func exportStory(_ s: StorySummary, format: String) {
        guard exportBusyKey.isEmpty else { return }
        exportBusyKey = s.id + ":" + format
        exportMsg = format == "html" ? "Preparing a self-contained reading copy\u{2026}" : "Packing story, images and gallery\u{2026}"
        Task {
            do {
                let data = try await library.exportStory(id: s.id, format: format)
                guard !data.isEmpty else {
                    exportBusyKey = ""
                    exportMsg = "Export failed: your PC sent an empty file."
                    return
                }
                let isHTML = format == "html"
                let ext = isHTML ? "html" : "lanternpack.zip"
                let cleaned = s.title.lowercased().map { ($0.isLetter || $0.isNumber) ? $0 : "-" }
                let slug = String(cleaned).split(separator: "-").joined(separator: "-")
                let base = slug.isEmpty ? "story" : String(slug.prefix(40))
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lantern-exports", isDirectory: true)
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                let url = dir.appendingPathComponent(base + "." + ext)
                try data.write(to: url, options: .atomic)
                exportBusyKey = ""
                exportMsg = ""
                exportedFile = ExportedFile(url: url,
                                            title: isHTML ? "HTML reading copy \u{2014} \(s.title)" : "Story pack \u{2014} \(s.title)")
            } catch {
                exportBusyKey = ""
                exportMsg = "Export failed: \(error.localizedDescription)"
            }
        }
    }
}

/// A prepared export file waiting to be shared from the export sheet.
private struct ExportedFile: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
}

/// Small sheet showing a ShareLink for the exported HTML / story pack file.
private struct ExportShareSheet: View {
    let file: ExportedFile
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Image(systemName: file.url.pathExtension.lowercased() == "html" ? "doc.richtext" : "shippingbox")
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(lanternAccent)
                Text(file.title).font(.headline).multilineTextAlignment(.center)
                Text(file.url.lastPathComponent).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                ShareLink(item: file.url) {
                    Label("Share export", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity).padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent).tint(lanternAccent).foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(24)
            .navigationTitle("Export ready")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
