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
        Stamps.open("JP", in: app)
        app.buttons["visitShare_JP"].tap()
        app.buttons["makePostcard"].tap()
        let preview = app.images["postcardPreview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        let original = preview.label
        let countryOnly = "Postcard from Japan, 0 photos."
        XCTAssertEqual(original.trimmingCharacters(in: .whitespaces), countryOnly)
        proof("Postcard with only the country", app)

        let add = app.buttons["addExcerpt"]
        let selected = app.staticTexts["selectedExcerpt"]
        let memory = app.descendants(matching: .any)["journalSelection"].firstMatch

        func openPicker() {
            // The button starts under the share bar on an unfolded phone.
            let choose = app.buttons["chooseExcerpt"], bar = app.buttons["copyCard"]
            for _ in 0..<4 where choose.frame.maxY > bar.frame.minY - 8 { app.swipeUp(velocity: .slow) }
            choose.tap()
            XCTAssertTrue(add.waitForExistence(timeout: 6))
            XCTAssertFalse(add.isEnabled)
            XCTAssertFalse(selected.exists)
        }

        func selectKyoto() {
            let start = memory.coordinate(withNormalizedOffset: .zero)
            start.withOffset(CGVector(dx: 38, dy: 26)).press(forDuration: 0.9)
            XCTAssertTrue(selected.waitForExistence(timeout: 4))
            XCTAssertEqual(selected.label, "Kyoto")
            XCTAssertTrue(add.isEnabled)
        }

        openPicker()
        XCTAssertFalse(add.waitForNonExistence(timeout: 3), "The picker must stay open until the user acts.")
        selectKyoto()
        add.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertTrue(preview.wait(for: \.label, toEqual: countryOnly + " Kyoto", timeout: 4))
        XCTAssertTrue(app.buttons["sharePostcardImage"].isEnabled)

        openPicker()
        selectKyoto()
        // Extend the trailing selection handle to the comma in the travel fixture.
        let text = memory.coordinate(withNormalizedOffset: .zero)
        text.withOffset(CGVector(dx: 60, dy: 43)).press(forDuration: 0.15,
            thenDragTo: text.withOffset(CGVector(dx: 136, dy: 43)), withVelocity: .slow, thenHoldForDuration: 0.2)
        let phrase = "Kyoto at sunrise"
        XCTAssertTrue(selected.wait(for: \.label, toEqual: phrase, timeout: 4))
        proof("Only the chosen phrase", app)
        add.tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        let postcard = countryOnly + " " + phrase
        XCTAssertTrue(preview.wait(for: \.label, toEqual: postcard, timeout: 4))
        proof("Postcard with the selected excerpt", app)

        openPicker()
        selectKyoto()
        app.buttons["Cancel"].tap()
        XCTAssertTrue(preview.waitForExistence(timeout: 6))
        XCTAssertEqual(preview.label, postcard)
        app.buttons["removeExcerpt"].tap()
        XCTAssertTrue(preview.wait(for: \.label, toEqual: original, timeout: 4))
    }
}
