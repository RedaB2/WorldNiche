import XCTest

final class LocalShareUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func launch(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        let quiz = mode == "quiz"
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               quiz ? "-worldniche-social-fixture" : "-worldniche-journal-fixture", mode]
        if quiz {
            app.launchArguments += ["-worldniche-reminder-fixture", "off", "-worldniche-completed-quiz",
                                    "-studio.palette", "dusk", "-studio.format", "story"]
        } else if mode == "reading-reset" {
            app.launchArguments += ["-studio.palette", "clay", "-studio.format", "square"]
        } else {
            app.launchArguments += ["-studio.palette", "paper", "-studio.format", "portrait"]
        }
        app.launch()
        XCTAssertTrue(app.buttons["landingCountry"].waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        return app
    }

    @MainActor private func proof(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func toggle(_ id: String, in app: XCUIApplication) {
        let row = app.switches[id]
        XCTAssertTrue(row.waitForExistence(timeout: 6))
        let control = row.switches.firstMatch
        (control.exists ? control : row).tap()
    }

    @MainActor func testCountryCardKeepsSourceAndCanHideReading() {
        let app = launch("reading-reset")
        app.buttons["landingCountry"].tap()
        XCTAssertTrue(app.buttons["shareCountry"].waitForExistence(timeout: 6))
        let title = app.staticTexts["historicalFactTitle"].label
        app.buttons["shareCountry"].tap()
        let preview = app.images["countryPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains(title))
        XCTAssertTrue(preview.label.contains("https://"))
        XCTAssertTrue(app.buttons["shareCountryText"].exists)
        proof("Country reading and source", app)
        toggle("includeReading", in: app)
        XCTAssertFalse(preview.label.contains(title))
        XCTAssertFalse(preview.label.contains("https://"))
        XCTAssertTrue(app.buttons["shareCountryImage"].isEnabled)
    }

    @MainActor func testQuizChallengeKeepsStreakOptionalAndAnswerPrivate() {
        let app = launch("quiz")
        app.buttons["quizStreak"].tap()
        XCTAssertTrue(app.buttons["shareQuiz"].waitForExistence(timeout: 6))
        app.buttons["shareQuiz"].tap()
        let preview = app.images["quizPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains("Vienna"))
        XCTAssertFalse(preview.label.contains("streak"))
        XCTAssertFalse(preview.label.contains("Jun"))
        XCTAssertFalse(preview.label.contains("correct"))
        toggle("includeStreak", in: app)
        XCTAssertTrue(preview.label.contains("2-day streak"))
        XCTAssertTrue(app.buttons["shareQuizImage"].isEnabled)
        proof("Challenge with optional streak", app)
    }

    @MainActor func testPostcardUsesOnlySelectedMemoryText() {
        let app = launch("travel")
        app.buttons["Journal"].firstMatch.tap()
        app.buttons["visitShare_JP"].tap()
        app.buttons["makePostcard"].tap()
        let preview = app.images["postcardPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains("0 photos"))
        XCTAssertFalse(preview.label.contains("Kyoto"))
        XCTAssertFalse(preview.label.contains("2026"))
        let original = preview.label
        proof("Postcard with only the country", app)
        app.buttons["chooseExcerpt"].tap()
        let add = app.buttons["addExcerpt"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        XCTAssertFalse(add.isEnabled)
        let memory = app.descendants(matching: .any)["journalSelection"].firstMatch
        let start = memory.coordinate(withNormalizedOffset: .zero)
        start.withOffset(CGVector(dx: 38, dy: 26)).press(forDuration: 0.9)
        XCTAssertTrue(app.staticTexts["selectedExcerpt"].waitForExistence(timeout: 4))
        XCTAssertEqual(app.staticTexts["selectedExcerpt"].label, "Kyoto")
        add.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertTrue(preview.label.contains("Kyoto"))
        XCTAssertFalse(preview.label.contains("sunrise"))
        XCTAssertFalse(preview.label.contains("2026"))
        XCTAssertTrue(app.buttons["sharePostcardImage"].isEnabled)
        app.buttons["removeExcerpt"].tap()
        XCTAssertTrue(preview.wait(for: \.label, toEqual: original, timeout: 4))
    }
}
