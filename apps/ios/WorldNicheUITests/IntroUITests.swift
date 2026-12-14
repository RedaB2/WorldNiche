import XCTest

final class IntroUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testSkipIntroAfterSignInStaysDismissed() {
        let app = launchIntro()
        XCTAssertTrue(app.staticTexts["introTitle0"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["introSkip"].isHittable)
        app.buttons["introSkip"].tap()
        assertDiscovery(app)
        app.terminate()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-fixture", "resume"]
        app.launch()
        assertDiscovery(app)
        XCTAssertFalse(app.buttons["introSkip"].exists)
    }

    @MainActor
    func testIntroExplainsDiscoveryWithoutRequiringAProfile() {
        let app = launchIntro()
        XCTAssertTrue(app.buttons["introContinue"].waitForExistence(timeout: 8))
        app.buttons["introContinue"].tap()
        XCTAssertTrue(app.staticTexts["introTitle1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["introSkip"].isHittable)
        app.buttons["introBack"].tap()
        XCTAssertTrue(app.staticTexts["introTitle0"].waitForExistence(timeout: 5))
        app.buttons["introContinue"].tap()
        app.buttons["introContinue"].tap()
        XCTAssertTrue(app.staticTexts["introTitle2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["introAccountEntry"].isHittable)
        XCTAssertTrue(app.buttons["introContinueExploring"].isHittable)
        app.buttons["introContinueExploring"].tap()
        XCTAssertTrue(app.buttons["tourSkip"].waitForExistence(timeout: 8))
        app.buttons["tourSkip"].tap()
        assertDiscovery(app)
    }

    @MainActor
    func testIntroOpensOptionalProfileWithoutReauthentication() {
        let app = launchIntro()
        XCTAssertTrue(app.buttons["introContinue"].waitForExistence(timeout: 8))
        app.buttons["introContinue"].tap()
        app.buttons["introContinue"].tap()
        XCTAssertTrue(app.buttons["introAccountEntry"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons["introAccountEntry"].label, "Set up profile")
        app.buttons["introAccountEntry"].tap()
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["accountApple"].exists)
        XCTAssertFalse(app.buttons["introSkip"].exists)
        discoveryDestination(app).tap()
        assertDiscovery(app)
    }

    @MainActor
    func testIntroLargeTextKeepsSkipAndExploreReachable() {
        let app = launchIntro(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        XCTAssertTrue(app.buttons["introSkip"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["introSkip"].isHittable)
        app.buttons["introContinue"].tap()
        app.buttons["introContinue"].tap()
        XCTAssertTrue(app.buttons["introContinueExploring"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["introContinueExploring"].isHittable)
        app.buttons["introContinueExploring"].tap()
        XCTAssertTrue(app.buttons["tourSkip"].waitForExistence(timeout: 8))
        app.buttons["tourSkip"].tap()
        assertDiscovery(app)
    }

    @MainActor
    func testWelcomeAndGuidedTour() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "gate", "-worldniche-intro-fixture", "fresh",
                               "-worldniche-reading-fixture", "ready", "-worldniche-intro-previews-fixture", "ready"]
        app.launch()
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo")
        }
        let next = app.buttons["welcomeNext"]
        let title = app.staticTexts["welcomeTitle"]
        XCTAssertTrue(next.wait(for: \.isHittable, toEqual: true, timeout: 12))
        next.tap()
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Fill your Passport", timeout: 3))
        next.tap()
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Rank your travels", timeout: 3))
        XCTAssertFalse(app.buttons["spinButton"].exists)
        let apple = app.buttons.matching(NSPredicate(format: "identifier == 'accountApple' AND value == 'simulated'")).firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        apple.tap()
        let photos = app.buttons["introFindVisits"]
        XCTAssertTrue(photos.waitForExistence(timeout: 12))
        XCTAssertLessThan(photos.frame.midY, app.buttons["introContinue"].frame.midY)
        XCTAssertTrue(photos.isHittable)
        app.buttons["introContinue"].tap()
        app.buttons["introContinue"].tap()
        app.buttons["introContinueExploring"].tap()
        for title in ["Start anywhere", "Let the globe choose", "Collect your stamps", "Rank your trips", "Find your people"] {
            let heading = app.staticTexts["tourTitle"]
            XCTAssertTrue(heading.waitForExistence(timeout: 8))
            XCTAssertTrue(heading.wait(for: \.label, toEqual: title, timeout: 6))
            app.buttons["tourNext"].tap()
        }
        XCTAssertTrue(app.buttons["tourNext"].waitForNonExistence(timeout: 5))
        assertDiscovery(app)
        app.buttons["Profile"].firstMatch.tap()
        let setup = app.buttons["setupSettings"]
        let gear = setup.waitForExistence(timeout: 3) ? setup : app.buttons["profileSettings"]
        gear.tap()
        let replay = app.buttons["replayTour"]
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6))
        // On an unfolded Duo the app frame uses portrait coordinates. Drag
        // within the visible Settings form so the sheet receives the gesture.
        for _ in 0..<8 where !replay.exists || !replay.isHittable {
            let form = app.collectionViews.allElementsBoundByIndex.first { $0.isHittable }
                ?? app.scrollViews.allElementsBoundByIndex.first { $0.isHittable }
                ?? app
            let start = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = form.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(replay.wait(for: \.isHittable, toEqual: true, timeout: 5))
        replay.tap()
        XCTAssertTrue(app.buttons["tourSkip"].waitForExistence(timeout: 8))
        app.buttons["tourSkip"].tap()
        assertDiscovery(app)
    }

    @MainActor
    private func launchIntro(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-fixture", "fresh",
                               "-worldniche-intro-previews-fixture", "ready"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func assertDiscovery(_ app: XCUIApplication) {
        XCTAssertTrue(discoveryDestination(app).waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["discoverHeadline"].exists)
        XCTAssertFalse(app.buttons["accountApple"].exists)
    }

    @MainActor
    private func discoveryDestination(_ app: XCUIApplication) -> XCUIElement {
        let tab = app.tabBars.buttons["Explore"]
        return tab.exists ? tab : app.buttons["Explore"].firstMatch
    }
}
