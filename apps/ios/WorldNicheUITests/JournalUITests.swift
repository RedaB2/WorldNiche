import XCTest

extension XCUIApplication {
    // The keyboard can still be laying out when typeText returns. Check the
    // actual draft, then target Save in this country's visible navigation bar.
    @MainActor func journalSaveButton(country: String, draft: String,
                                      file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let editor = textViews.matching(identifier: "journalNoteEditor")
            .matching(NSPredicate(format: "value == %@", draft)).firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 12), file: file, line: line)
        let save = navigationBars[country].buttons["saveJournalNote"]
        XCTAssertTrue(save.waitForExistence(timeout: 6), file: file, line: line)
        XCTAssertTrue(save.wait(for: \.isEnabled, toEqual: true, timeout: 6), file: file, line: line)
        XCTAssertTrue(save.wait(for: \.isHittable, toEqual: true, timeout: 10), file: file, line: line)
        return save
    }
}

final class JournalUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testMarketingJournalShowsSeveralSavedPlacesAndNotes() {
        let app = launch(mode: "marketing")
        openJournal(app)
        XCTAssertTrue(app.buttons["journalNote_BR"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["journalNote_FR"].exists)
        XCTAssertTrue(app.buttons["journalNote_IN"].exists)
        XCTAssertTrue(app.staticTexts["Build a playlist of the songs I discover."].exists)
        app.buttons["journalNote_BR"].tap()
        XCTAssertEqual(app.textViews["journalNoteEditor"].value as? String, "Build a playlist of the songs I discover.")
        app.buttons["cancelJournalNote"].tap()
        capture("Populated marketing journal", app)
    }

    @MainActor
    func testMarketingProfileLoadsOwnerAndFriend() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "marketing"]
        app.launch()
        let tab = app.tabBars.buttons["Profile"]
        (tab.exists ? tab : app.buttons["Profile"].firstMatch).tap()
        XCTAssertTrue(app.staticTexts["Mira"].waitForExistence(timeout: 8))
        let cover = app.buttons["friend-33333333-3333-4333-8333-333333333333"]
        XCTAssertTrue(cover.waitForExistence(timeout: 8))
        XCTAssertTrue(cover.label.contains("Jun"))
        XCTAssertTrue(app.staticTexts["20"].exists)
        XCTAssertTrue(app.staticTexts["10"].exists)
        capture("Marketing profile with illustrated photo", app)
    }

    @MainActor
    func testNoteSaveRelaunchEditCancelAndErase() {
        let app = launch(mode: "reset")
        openJournal(app)
        let note = app.buttons["journalNote_MA"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        let editor = app.textViews["journalNoteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        let original = "Ask about the music in Marrakech."
        editor.typeText(original)
        XCUIDevice.shared.system.open(URL(string: "worldniche-event://test-quiz-reminder")!)
        app.journalSaveButton(country: "Morocco", draft: original).tap()
        XCTAssertTrue(app.staticTexts["Ask about the music in Marrakech."].waitForExistence(timeout: 5))
        app.buttons["closeLibrary"].tap()
        XCTAssertTrue(app.buttons["resumeQuizReminder"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", "resume"]
        app.launch()
        openJournal(app)
        XCTAssertTrue(app.staticTexts["Ask about the music in Marrakech."].waitForExistence(timeout: 5))
        app.buttons["journalNote_MA"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        XCTAssertEqual(editor.value as? String, "Ask about the music in Marrakech.")
        editor.tap()
        editor.typeText(" This edit should be cancelled.")
        app.buttons["cancelJournalNote"].tap()
        XCTAssertTrue(app.staticTexts["Ask about the music in Marrakech."].waitForExistence(timeout: 5))
        app.buttons["journalNote_MA"].tap()
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        app.buttons["clearJournalNote"].tap()
        XCTAssertEqual(editor.value as? String, "")
        app.journalSaveButton(country: "Morocco", draft: "").tap()
        XCTAssertTrue(app.staticTexts["Add a note"].waitForExistence(timeout: 5))
        capture("Journal note removed", app)
    }

    @MainActor
    func testNoteEditorAndJournalWorkWithLargeText() {
        let app = launch(mode: "reset", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        openJournal(app)
        let button = app.buttons["journalNote_MA"]
        for _ in 0..<8 where !button.isHittable { app.scrollViews["journalScroll"].swipeUp() }
        if !button.isHittable { print(app.debugDescription); capture("Journal scroll diagnostic", app) }
        XCTAssertTrue(button.isHittable)
        button.tap()
        let editor = app.textViews["journalNoteEditor"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        editor.tap()
        let note = "Try the local radio."
        editor.typeText(note)
        let save = app.journalSaveButton(country: "Morocco", draft: note)
        XCTAssertTrue(app.buttons["cancelJournalNote"].isHittable)
        capture("Private journal note at large text", app)
        save.tap()
        XCTAssertTrue(app.staticTexts["Try the local radio."].waitForExistence(timeout: 5))
    }

    @MainActor
    private func launch(mode: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", mode] + extra
        app.launch()
        return app
    }

    @MainActor
    private func openJournal(_ app: XCUIApplication) {
        let button = app.buttons["openSaved"]
        XCTAssertTrue(button.waitForExistence(timeout: 8))
        button.tap()
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }
}
