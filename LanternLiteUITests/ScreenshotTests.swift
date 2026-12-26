import XCTest

/// CI screenshot loop: walks the whole app on the iOS Simulator (offline, fixture story seeded by
/// `-lantern.uitest 1`) and attaches a PNG + accessibility tree for every screen. The workflow
/// exports the attachments into `out/shots/` so UI regressions are visible in the run artifact.
///
/// The test never talks to the PC: the text engine is forced to "pc" (no local GGUF needed) and
/// it avoids any button that would start a generation (Continue / See what happens / Begin on a
/// preset without turns).
final class ScreenshotTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = true
        app = XCUIApplication()
    }

    // MARK: Helpers

    private func launchDemo() {
        app.launchArguments = [
            "-lantern.uitest", "1",
            "-lantern.textEngine", "pc",
            "-lantern.textSpeed", "instant",
            "-lantern.bgMotion", "NO",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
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
        if !ok { snap("MISSING-" + (el.identifier.isEmpty ? "element" : el.identifier)) }
        return ok
    }

    private func pause(_ s: TimeInterval = 0.6) {
        Thread.sleep(forTimeInterval: s)
    }

    private func scrollTo(_ el: XCUIElement, limit: Int = 18) {
        var n = 0
        while (!el.exists || !el.isHittable) && n < limit {
            app.swipeUp(velocity: 1.1)
            pause(0.25)
            n += 1
        }
    }

    private func scrollToTop() {
        for _ in 0..<7 {
            app.swipeDown(velocity: 1.8)
            pause(0.15)
        }
        pause(0.3)
    }

    private func tapWhenReady(_ el: XCUIElement, _ timeout: TimeInterval = 6) {
        if wait(el, timeout) {
            if !el.isHittable { scrollTo(el) }
            el.tap()
        }
    }

    private func closeSheet() {
        let done = app.buttons["sheet-done"]
        if wait(done, 6) { done.tap(); pause(0.7) }
    }

    // MARK: Full walk

    func testScreens() {
        launchDemo()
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
            // Submit (hides the keyboard) then dismiss any remaining focus before swiping: XCUITest
            // waits for idle and a focused text field's blinking caret can stall synthesized events.
            search.typeText("\n")
            pause(0.8)
            if app.keyboards.count > 0 {
                let title = app.staticTexts["Lantern Lite"].firstMatch
                if title.exists { title.tap() } else { app.tap() }
                pause(0.6)
            }
            if app.keyboards.count > 0 { search.typeText("\n"); pause(0.6) }
            snap("02b-start-after-search")
        }

        // Saved stories panel (scrolled down the start page)
        scrollToTop()
        let savedToggle = app.buttons["toggle-saved"]
        scrollTo(savedToggle)
        snap("03-start-scrolled", tree: true)
        if savedToggle.exists { savedToggle.tap(); pause(0.6) }
        let fixtureRow = app.buttons["saved-row-uitest000001"]
        scrollTo(fixtureRow)
        pause(0.5)
        snap("04-start-saved", tree: true)

        // Sync card (collapsed/expanded)
        let syncToggle = app.buttons["toggle-sync"]
        scrollTo(syncToggle)
        pause(0.4)
        snap("05-start-sync")

        // ---- Profile dialog ----
        scrollToTop()
        tapWhenReady(app.buttons["open-profile"])
        XCTAssertTrue(wait(app.buttons["profile-done"], 8), "profile should open")
        pause(0.8)
        snap("10-profile", tree: true)
        for tile in ["character", "ai", "interface", "image", "data", "about"] {
            scrollToTop()
            let btn = app.buttons["tile-" + tile]
            scrollTo(btn)
            if btn.exists {
                btn.tap()
                pause(0.5)
                scrollToTop()
                snap("11-profile-" + tile, tree: true)
                let collapse = app.buttons["tile-collapse"]
                if collapse.exists { collapse.tap(); pause(0.4) } else { scrollToTop() }
            } else {
                snap("MISSING-tile-" + tile)
            }
        }
        let doneBtn = app.buttons["profile-done"]
        if doneBtn.exists { doneBtn.tap(); pause(0.8) }

        // ---- New story creator ----
        scrollToTop()
        tapWhenReady(app.buttons["create-story"])
        XCTAssertTrue(wait(app.buttons["newstory-close"], 8), "creator should open")
        pause(0.8)
        snap("20-newstory", tree: true)
        app.swipeUp(velocity: 1.0); pause(0.4)
        app.swipeUp(velocity: 1.0); pause(0.4)
        snap("21-newstory-mid", tree: true)
        app.swipeUp(velocity: 1.0); pause(0.4)
        app.swipeUp(velocity: 1.0); pause(0.4)
        snap("22-newstory-bottom", tree: true)
        tapWhenReady(app.buttons["newstory-cancel"])
        pause(0.8)

        // ---- Starter story detail page ----
        scrollToTop()
        let starter = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'starter-'")).firstMatch
        scrollTo(starter)
        if starter.exists {
            starter.tap()
            pause(0.9)
            snap("30-preset-detail", tree: true)
            app.swipeUp(velocity: 1.0); pause(0.4)
            snap("31-preset-detail-bottom")
            tapWhenReady(app.buttons["detail-back-footer"])
            pause(0.8)
        } else {
            snap("MISSING-starter-card")
        }

        // ---- Saved fixture story detail page ----
        scrollToTop()
        scrollTo(savedToggle)
        if savedToggle.exists && !fixtureRow.exists { savedToggle.tap(); pause(0.6) }
        scrollTo(fixtureRow)
        if wait(fixtureRow, 6) {
            fixtureRow.tap()
            XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "saved story detail should open")
            pause(0.9)
            snap("32-story-detail", tree: true)
            let edit = app.buttons["detail-edit"]
            if edit.exists {
                edit.tap()
                pause(0.7)
                snap("33-edit-details")
                let cancel = app.buttons["Cancel"].firstMatch
                if cancel.waitForExistence(timeout: 3) { cancel.tap(); pause(0.6) }
            }
            app.swipeUp(velocity: 1.0); pause(0.4)
            snap("34-story-detail-bottom", tree: true)
            app.swipeUp(velocity: 1.0); pause(0.4)
            snap("35-story-detail-bottom2")

            // ---- In-game ----
            let go = app.buttons["detail-continue"]
            if go.exists { go.tap() }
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

            // Composer focused (keyboard up) — calendar row hides while typing
            let input = app.textFields["story-input"]
            if input.exists {
                input.tap()
                pause(0.8)
                snap("42-story-typing")
                if app.keyboards.count > 0 { input.typeText("\n"); pause(0.8) }
                if app.keyboards.count > 0 {
                    // tapping the top bar area dismisses the keyboard (dismissKeyboardOnTap)
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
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
                    pause(0.6)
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
        } else {
            snap("MISSING-saved-row")
        }
    }

    // MARK: History paging + multiple-choice "Act freely" mode + earlier beats

    func testHistoryAndChoices() {
        app.launchArguments = [
            "-lantern.uitest", "1",
            "-lantern.textEngine", "pc",
            "-lantern.textSpeed", "instant",
            "-lantern.bgMotion", "NO",
            "-lantern.showChoices", "YES",
            "-AppleLanguages", "(en)",
            "-AppleLocale", "en_US",
        ]
        app.launch()
        XCTAssertTrue(wait(app.buttons["open-profile"], 25), "start screen should appear")
        pause(0.6)

        let row = app.buttons["saved-row-uitest000001"]
        let savedToggle = app.buttons["toggle-saved"]
        scrollTo(savedToggle)
        if savedToggle.exists && !row.exists { savedToggle.tap(); pause(0.6) }
        scrollTo(row)
        guard wait(row, 6) else { return }
        row.tap()
        XCTAssertTrue(wait(app.buttons["detail-continue"], 8), "detail should open")
        app.buttons["detail-continue"].tap()
        XCTAssertTrue(wait(app.buttons["story-menu"], 8), "in-game should open")
        pause(1.3)
        snap("60-turn4-dice-pending", tree: true) // pending check blocks choices; composer visible

        // ‹ › history paging: live (4/4) → 3/4 → 2/4 → Latest
        let prev = app.buttons["history-prev"]
        if prev.exists {
            prev.tap(); pause(0.9)
            snap("61-history-turn3-resolved-dice", tree: true)
            prev.tap(); pause(0.9)
            snap("62-history-turn2-guest-arrival", tree: true)
            let back = app.buttons["history-back-latest"]
            if back.exists { back.tap(); pause(0.9) }
            snap("63-live-again")
        } else {
            snap("MISSING-history-prev")
        }

        // Undo back through earlier live beats
        let undo = app.buttons["story-undo"]
        if undo.exists { undo.tap(); pause(1.0); snap("64-turn3-live-resolved-dice", tree: true) }
        if undo.exists { undo.tap(); pause(1.0); snap("65-turn2-live-guest-arrival", tree: true) }
        if undo.exists { undo.tap(); pause(1.0); snap("66-turn1-live-choices", tree: true) }

        // "Act freely" switch replaces the composer while choices are shown
        let free = app.buttons["choices-act-freely"]
        if free.waitForExistence(timeout: 4) {
            free.tap()
            pause(0.9)
            snap("67-turn1-act-freely-composer", tree: true)
        } else {
            snap("MISSING-choices-act-freely")
        }
    }

    // MARK: Setup (first-run model download) screen — launched without the PC engine override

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
