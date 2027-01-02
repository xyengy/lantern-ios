import XCTest

/// CI screenshot loop: walks the whole app on the iOS Simulator (offline, fixture story seeded by
/// `-lantern.uitest 1`) and attaches a PNG + accessibility tree for every screen. The workflow
/// exports the attachments into `out/shots/` so UI regressions are visible in the run artifact.
///
/// The test never talks to the PC: the text engine is forced to "pc" (no local GGUF needed) and
/// it avoids any button that would start a generation (Continue / See what happens / Begin on a
/// preset without turns). It also never synthesizes swipe gestures — XCUITest swipes crawl on the
/// CI simulator (minutes each) — and instead uses app-side scroll anchors driven by launch
/// arguments (`-lantern.uitest.anchor|detail|profile|newstory`), so every screen is reached with
/// plain taps and fresh launches.
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func launch(_ extra: [String] = []) {
        app.launchArguments = [
            "-lantern.uitest", "1",
            "-lantern.textEngine", "pc",
            "-lantern.textSpeed", "instant",
            "-lantern.bgMotion", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ] + extra
        app.launch()
    }

    private func relaunch(_ extra: [String] = []) {
        app.terminate()
        pause(0.5)
        launch(extra)
    }

    private func snap(_ name: String, tree: Bool = false) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
        if tree {
            let t = XCTAttachment(string: app.debugDescription)
            t.name = name + "__tree"
            t.lifetime = .keepAlways
            add(t)
        }
    }

    private func wait(_ el: XCUIElement, _ timeout: TimeInterval = 8) -> Bool {
        let ok = el.waitForExistence(timeout: timeout)
        if !ok { print("MISSING element: \(el.identifier)") }
        return ok
    }

    private func pause(_ s: TimeInterval = 0.6) {
        Thread.sleep(forTimeInterval: s)
    }

    private func tapWhenReady(_ el: XCUIElement, _ timeout: TimeInterval = 6) {
        if wait(el, timeout) {
            el.tap()
        }
    }

    private func closeSheet() {
        let done = app.buttons["sheet-done"]
        if wait(done, 6) { done.tap(); pause(0.7) }
    }

    /// Open the seeded fixture story from the saved-stories section of the start screen.
    /// It is the newest story, so it is the accent "CONTINUE" card at the top of that section.
    private func openFixtureStory() {
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "saved-row-")).firstMatch
        guard wait(row, 8) else { return }
        row.tap()
    }

    // MARK: Start screen + search + profile tiles + creator top

    func testStartProfileCreator() {
        launch()
        XCTAssertTrue(wait(app.buttons["open-profile"], 25), "start screen should appear without a local model")
        pause(0.8)
        snap("01-start", tree: true)

        // Search + keyboard
        let search = app.textFields["library-search"]
        if search.waitForExistence(timeout: 4) {
            search.tap()
            search.typeText("lantern")
            pause(0.5)
            snap("02-start-search")
            search.typeText("\n")
            pause(0.8)
            snap("02b-start-after-search")
        }

        // Profile tiles — one fresh launch per tile so the app scrolls itself to the panel.
        for spec in ["character", "ai", "ai:bottom", "interface", "interface:bottom", "image", "data", "data:bottom", "about"] {
            relaunch(["-lantern.uitest.profile", spec])
            XCTAssertTrue(wait(app.buttons["open-profile"], 25), "start screen should appear")
            pause(0.4)
            app.buttons["open-profile"].tap()
            XCTAssertTrue(wait(app.buttons["profile-done"], 8), "profile should open")
            pause(1.9)
            snap("11-profile-" + spec.replacingOccurrences(of: ":", with: "-"), tree: true)
        }

        // Creator: top and bottom
        relaunch(["-lantern.uitest.anchor", "saved"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.0)
        tapWhenReady(app.buttons["create-story"])
        XCTAssertTrue(wait(app.buttons["newstory-close"], 8), "creator should open")
        pause(0.9)
        snap("20-newstory", tree: true)

        relaunch(["-lantern.uitest.anchor", "saved", "-lantern.uitest.newstory", "bottom"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.0)
        tapWhenReady(app.buttons["create-story"])
        XCTAssertTrue(wait(app.buttons["newstory-close"], 8), "creator should open")
        pause(1.9)
        snap("22-newstory-bottom", tree: true)
        tapWhenReady(app.buttons["newstory-cancel"])
        pause(0.8)
    }

    // MARK: Start sections (saved / sync / import), starter + saved detail pages, edit sheet

    func testStartSectionsDetails() {
        // Saved section expanded, detail page scrolled to the bottom
        relaunch(["-lantern.uitest.anchor", "saved", "-lantern.uitest.detail", "bottom"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.9)
        snap("03-start-saved", tree: true)
        openFixtureStory()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "saved story detail should open")
        pause(1.9)
        snap("34-story-detail-bottom", tree: true)
        tapWhenReady(app.buttons["detail-back-footer"])
        pause(0.8)

        // Detail top + Edit details sheet
        relaunch(["-lantern.uitest.anchor", "saved"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.0)
        openFixtureStory()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "saved story detail should open")
        pause(0.9)
        snap("32-story-detail", tree: true)
        tapWhenReady(app.buttons["detail-edit"])
        pause(0.8)
        snap("33-edit-details")
        let cancel = app.buttons["Cancel"].firstMatch
        if cancel.waitForExistence(timeout: 3) { cancel.tap(); pause(0.6) }
        tapWhenReady(app.buttons["detail-back"])

        // Starter card → preset detail page
        relaunch()
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(0.8)
        let starter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'starter-'")).firstMatch
        if starter.waitForExistence(timeout: 4) {
            starter.tap()
            pause(1.0)
            snap("30-preset-detail", tree: true)
            tapWhenReady(app.buttons["detail-back-footer"])
        } else {
            snap("MISSING-starter-card")
        }

        // Sync card + import row at the bottom of the start screen
        relaunch(["-lantern.uitest.anchor", "sync"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.9)
        snap("05-start-sync", tree: true)

        relaunch(["-lantern.uitest.anchor", "import"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.9)
        snap("06-start-import", tree: true)
    }

    /// Undo the newest beat via the in-game hamburger menu (the bottom Undo/Regenerate strip and
    /// top-bar Undo/Regenerate buttons were removed in v3.3).
    private func undoViaMenu() {
        tapWhenReady(app.buttons["story-menu"])
        pause(0.8)
        let item = app.buttons["menu-undo"]
        if item.waitForExistence(timeout: 5) {
            item.tap()
            pause(1.0)
        } else {
            snap("MISSING-menu-undo")
            closeSheet()
        }
    }

    // MARK: In-game screen, dice, typing, phone, menu sheets, history, back home

    func testInGame() {
        launch(["-lantern.uitest.anchor", "saved"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25))
        pause(1.0)
        openFixtureStory()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "detail should open")
        app.buttons["detail-continue"].tap()
        XCTAssertTrue(wait(app.buttons["story-menu"], 8), "in-game screen should open")
        pause(1.6)
        snap("40-story", tree: true)

        // Dice panel: roll (locks the die, no network call)
        let roll = app.buttons["Roll the dice"]
        if roll.waitForExistence(timeout: 3) {
            roll.tap()
            pause(0.8)
            snap("41-story-dice-rolled", tree: true)
        } else {
            snap("41-story-no-dice")
        }

        // Composer focused (keyboard up) — calendar row stays visible like Windows
        let input = app.textFields["story-input"]
        if input.exists {
            input.tap()
            pause(0.8)
            snap("42-story-typing")
            input.typeText("\n")
            pause(0.8)
            if app.keyboards.count > 0 {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.10)).tap()
                pause(0.7)
            }
        }

        // Phone sheet
        if app.buttons["story-phone"].exists {
            app.buttons["story-phone"].tap()
            pause(1.0)
            snap("43-phone", tree: true)
            closeSheet()
        }

        // History paging from the live beat: ‹ › Latest
        let prev = app.buttons["bubble-prev"]
        if prev.exists {
            prev.tap(); pause(0.9)
            snap("49-history-earlier-beat", tree: true)
            let nextB = app.buttons["bubble-next"]
            for _ in 0..<8 {
                if app.textFields["story-input"].exists { break }
                if nextB.exists { nextB.tap(); pause(0.4) } else { break }
            }
            snap("49b-live-again")
        } else {
            snap("MISSING-bubble-prev")
        }

        // Menu + every sub-sheet it opens
        for (row, name) in [("menu-log", "44-log"), ("menu-saves", "45-saves"), ("menu-settings", "46-settings"), ("menu-scene", "47-scene")] {
            tapWhenReady(app.buttons["story-menu"])
            pause(0.8)
            if name == "44-log" { snap("43b-menu", tree: true) }
            let item = app.buttons[row]
            if item.waitForExistence(timeout: 5) {
                item.tap()
                pause(1.0)
                snap(name, tree: true)
                closeSheet()
                pause(0.7)
            } else {
                snap("MISSING-" + row)
                closeSheet()
            }
        }

        // In-game profile pill
        let prof = app.buttons["story-profile"]
        if prof.exists {
            prof.tap()
            pause(0.9)
            snap("48-profile-from-story")
            if app.buttons["profile-done"].waitForExistence(timeout: 5) {
                app.buttons["profile-done"].tap(); pause(0.8)
            }
        }

        // Back home
        let home = app.buttons["story-home"]
        if home.exists {
            home.tap()
            pause(1.0)
            snap("50-back-home", tree: true)
        }
    }

    // MARK: History paging + multiple-choice "Act freely" mode + earlier beats (Undo)

    func testHistoryAndChoices() {
        launch(["-lantern.uitest.anchor", "saved", "-lantern.showChoices", "YES"])
        XCTAssertTrue(wait(app.buttons["open-profile"], 25), "start screen should appear")
        pause(1.0)
        openFixtureStory()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "detail should open")
        app.buttons["detail-continue"].tap()
        XCTAssertTrue(wait(app.buttons["story-menu"], 8), "in-game should open")
        pause(1.3)
        snap("60-turn4-dice-pending", tree: true) // pending check blocks choices; composer visible

        // ‹ › history paging: live (4/4) → 3/4 → 2/4 → Latest
        let prev = app.buttons["bubble-prev"]
        if prev.exists {
            prev.tap(); pause(0.9)
            snap("61-history-turn3-resolved-dice", tree: true)
            prev.tap(); pause(0.9)
            snap("62-history-turn2-guest-arrival", tree: true)
            let nextB = app.buttons["bubble-next"]
            for _ in 0..<8 {
                if app.textFields["story-input"].exists { break }
                if nextB.exists { nextB.tap(); pause(0.4) } else { break }
            }
            snap("63-live-again")
        } else {
            snap("MISSING-bubble-prev")
        }

        // Undo back through earlier live beats (Undo now lives in the game menu only)
        undoViaMenu(); snap("64-turn3-live-resolved-dice", tree: true)
        undoViaMenu(); snap("65-turn2-live-guest-arrival", tree: true)
        undoViaMenu(); snap("66-turn1-live-choices", tree: true)

        // Choices stay listed above the narration box; the composer is visible underneath.
        if app.textFields["story-input"].waitForExistence(timeout: 4) {
            snap("67-turn1-choices-composer", tree: true)
        } else {
            snap("MISSING-story-input")
        }
    }

    // MARK: Story Studio — edit existing custom story + redesigned Create intro workspace

    func testStudioEditAndIntro() {
        launch(["-lantern.uitest.studio", "1"])
        let savedTab = app.buttons["Saved"]
        XCTAssertTrue(wait(savedTab, 25), "start screen should appear")
        pause(0.9)
        savedTab.tap()
        pause(0.9)
        let row = app.buttons["saved-row-uiteststudio1"]
        XCTAssertTrue(wait(row, 8), "seeded Studio fixture should be in Saved")
        row.tap()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "story detail should open")
        pause(1.0)
        snap("70-edit-detail", tree: true)
        XCTAssertFalse(app.buttons["detail-studio-edit"].exists, "Saved/story detail should not expose editing")
        XCTAssertFalse(app.buttons["detail-edit"].exists, "Saved/story detail should not expose edit details")
        if app.buttons["detail-back"].exists { app.buttons["detail-back"].tap(); pause(0.8) }

        // Editing lives only on Create -> Your stories (own stories).
        let createTab = app.buttons["Create"]
        XCTAssertTrue(wait(createTab, 10), "Create tab should exist")
        createTab.tap()
        pause(0.9)
        snap("70b-create-page", tree: true)
        let editBtn = app.buttons["create-edit-uiteststudio1"]
        XCTAssertTrue(wait(editBtn, 8), "Create Your stories edit pencil should exist")
        editBtn.tap()
        XCTAssertTrue(wait(app.buttons["newstory-save"], 10), "Story Studio edit should open")
        pause(1.1)
        snap("71-studio-edit-content", tree: true)

        let introTab = app.buttons["studio-tab-Intro"]
        XCTAssertTrue(wait(introTab, 6), "Intro tab should exist")
        introTab.tap()
        pause(0.9)
        snap("72-studio-edit-intro-tab", tree: true)

        let editIntro = app.buttons["Edit intro"]
        if wait(editIntro, 5) {
            editIntro.tap()
        } else {
            let createIntro = app.buttons["+ Create intro"]
            XCTAssertTrue(wait(createIntro, 4), "Create intro button should exist")
            createIntro.tap()
        }
        XCTAssertTrue(wait(app.buttons["intro-done"], 8), "Create intro editor should open")
        pause(0.7)
        snap("73-create-intro-beat", tree: true)

        // Pick Mira as the speaker: verifies sprite + expression tabs + composer fit inside the card.
        let mira = app.buttons["Mira Voss"].firstMatch
        if mira.waitForExistence(timeout: 4) {
            mira.tap()
            pause(1.2)
            snap("74-create-intro-speaker-mira", tree: true)
        } else {
            snap("74-missing-mira-pill")
        }

        // + n/50 overflow menu
        let addMenu = app.buttons["intro-add-menu"]
        if addMenu.waitForExistence(timeout: 3) {
            addMenu.tap()
            pause(0.7)
            snap("75-create-intro-menu", tree: true)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
            pause(0.5)
        }

        let done = app.buttons["intro-done"]
        if done.waitForExistence(timeout: 3) { done.tap(); pause(0.9) }
        snap("76-studio-edit-after-intro", tree: true)

        // Close the editor without saving: returns to the Create page.
        if app.buttons["newstory-close"].exists {
            app.buttons["newstory-close"].tap()
            pause(0.9)
            snap("77-create-page-after-cancel", tree: true)
        }
    }

    // MARK: Setup (first-run model download) screen - launched without the PC engine override

    func testZSetupScreen() {
        app.launchArguments = [
            "-lantern.uitest", "1",
            "-lantern.textEngine", "phone",
            "-lantern.bgMotion", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        let skip = app.buttons["setup-skip-pc"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "setup screen should appear when no GGUF is on the phone")
        pause(1.0)
        snap("00-setup", tree: true)
        skip.tap()
        pause(1.0)
        snap("00b-setup-skipped-to-start")
    }
}
