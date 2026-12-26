import XCTest

final class IntroUITests: XCTestCase {
    private let passportEvent = URL(string: "worldniche-event://passport")!

    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testSkipIntroAfterSignInStaysDismissed() {
        let app = launchIntro()
        XCTAssertTrue(app.buttons["introSkip"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        app.buttons["introSkip"].tap()
        assertDiscovery(app)
        app.terminate()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-fixture", "resume"]
        app.launch()
        assertDiscovery(app)
        XCTAssertFalse(app.buttons["introSkip"].exists)
    }

    @MainActor
    func testFirstProfileWithoutTripsOffersTheTour() {
        let app = launchIntro()
        let field = app.textFields["profileNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Explorer")
        let warning = app.staticTexts["profileNameError"]
        XCTAssertTrue(warning.waitForExistence(timeout: 4))
        XCTAssertTrue(warning.label.contains("reserved"))
        XCTAssertFalse(app.buttons["introContinue"].isEnabled)
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8))
        XCTAssertFalse(warning.exists)
        nameProfile("Mira Sun", in: app)
        // Without two countries there is nothing to choose from.
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'favorite_'")).firstMatch.exists)
        XCTAssertTrue(app.staticTexts["signupProfileConsent"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["signupProfileConsent"].label.contains("OpenAI"))
        app.buttons["introBack"].tap()
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["profileNameField"].value as? String, "Mira Sun")
        app.buttons["introContinue"].tap()
        app.buttons["completeProfileWithoutChecks"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["profileReady"].firstMatch.waitForExistence(timeout: 10))
        // There is no replay to share without a trip.
        XCTAssertFalse(app.buttons["introShareReplay"].exists)
        XCTAssertTrue(app.buttons["introExplore"].isHittable)
        app.buttons["introContinueExploring"].tap()
        XCTAssertTrue(app.buttons["tourSkip"].waitForExistence(timeout: 8))
        app.buttons["tourSkip"].tap()
        assertDiscovery(app)
        app.buttons["Profile"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["profileName"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["profileName"].label, "Mira Sun")
    }

    @MainActor
    func testInterruptedFirstProfileResumesWithoutReauthentication() {
        let app = launchIntro()
        nameProfile("Mira", in: app)
        app.terminate()
        app.launchArguments = ["-worldniche-social-fixture", "resume", "-worldniche-intro-fixture", "resume"]
        app.launch()
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["accountApple"].exists)
        app.buttons["introSkip"].tap()
        assertDiscovery(app)
    }

    @MainActor
    func testIntroLargeTextKeepsSkipAndExploreReachable() {
        let app = launchIntro(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        XCTAssertTrue(app.buttons["introSkip"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        nameProfile("Mira", in: app)
        let disclosure = app.staticTexts["signupProfileConsent"]
        reveal(disclosure, in: app)
        XCTAssertTrue(disclosure.label.contains("OpenAI"))
        XCTAssertTrue(disclosure.label.contains("Change anytime in Settings."))
        let allow = app.buttons["completeProfileSetup"]
        let decline = app.buttons["completeProfileWithoutChecks"]
        reveal(allow, in: app)
        XCTAssertEqual(allow.label, "Allow automatic checks")
        reveal(decline, in: app)
        XCTAssertEqual(decline.label, "Continue without automatic checks")
        decline.tap()
        let explore = app.buttons["introExplore"]
        reveal(explore, in: app)
        reveal(app.buttons["introContinueExploring"], in: app)
        explore.tap()
        assertDiscovery(app)
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        XCTAssertTrue(element.waitForExistence(timeout: 10))
        for _ in 0..<14 where !element.isHittable {
            let scroll = app.scrollViews.allElementsBoundByIndex.first { $0.isHittable } ?? app
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.isHittable)
    }

    @MainActor
    func testUpgradeTourReviewsRemindersAndEndsInPassportOnce() {
        let app = launchUpgrade()
        XCTAssertTrue(app.staticTexts["upgradeTitle"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["introSkip"].exists)
        app.buttons["upgradeReminders"].tap()
        for id in ["postVisitReminders", "quizReminderToggle"] {
            let toggle = app.switches[id].firstMatch
            XCTAssertTrue(toggle.waitForExistence(timeout: 6))
            XCTAssertEqual(toggle.value as? String, "0")
        }
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        app.buttons["upgradeRemindersDone"].tap()
        let tour = app.buttons["upgradeTour"]
        XCTAssertTrue(tour.wait(for: \.isHittable, toEqual: true, timeout: 6))
        tour.tap()
        finishGuidedTour(app)
        XCTAssertTrue(app.buttons["passportLogVisit"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["passportFindVisits"].exists)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        app.terminate()
        assertDiscovery(launchUpgrade(resume: true))
    }

    @MainActor
    func testReturningAppleProfileResumesInterruptedTour() {
        let app = launchUpgrade(account: "gate")
        let apple = app.buttons.matching(NSPredicate(format: "identifier == 'accountApple' AND value == 'simulated'")).firstMatch
        XCTAssertTrue(apple.wait(for: \.isHittable, toEqual: true, timeout: 12))
        apple.tap()
        XCTAssertTrue(app.staticTexts["upgradeTitle"].wait(for: \.label, toEqual: "Welcome back, Mira.", timeout: 10))
        app.buttons["upgradeTour"].tap()
        XCTAssertTrue(app.buttons["tourSkip"].waitForExistence(timeout: 8))
        app.terminate()

        let resumed = launchUpgrade(account: "gate-resume", resume: true)
        XCTAssertTrue(resumed.buttons["upgradeTour"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        resumed.buttons["upgradeTour"].tap()
        XCTAssertTrue(resumed.buttons["tourSkip"].waitForExistence(timeout: 8))
        resumed.buttons["tourSkip"].tap()
        assertDiscovery(resumed)
        resumed.terminate()
        assertDiscovery(launchUpgrade(account: "gate-resume", resume: true))
    }

    @MainActor
    func testUpgradeLargeTextSkipStaysDismissed() {
        let app = launchUpgrade(extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        let skip = app.buttons["upgradeSkip"]
        XCTAssertTrue(skip.wait(for: \.isHittable, toEqual: true, timeout: 12))
        skip.tap()
        assertDiscovery(app)
        app.terminate()
        assertDiscovery(launchUpgrade(resume: true))
    }

    @MainActor
    func testQuizNotificationDefersUpgradeAndPassportShortcut() {
        let app = launchUpgrade(account: "quiz", extra: ["-worldniche-test-notification"])
        XCTAssertTrue(app.staticTexts["quizQuestion"].waitForExistence(timeout: 12))
        app.navigationBars["Daily country quiz"].buttons["Close"].tap()
        assertDiscovery(app)
        app.terminate()

        let next = launchUpgrade(account: "quiz", resume: true)
        let passport = next.buttons["upgradePassport"]
        XCTAssertTrue(passport.wait(for: \.isHittable, toEqual: true, timeout: 12))
        passport.tap()
        XCTAssertTrue(next.buttons["passportLogVisit"].waitForExistence(timeout: 8))
        XCTAssertFalse(next.buttons["tourNext"].exists)
    }

    @MainActor
    func testColdPassportEventDefersUpgradeAndWarmLinkInterruptsTour() {
        let cold = launchUpgrade(url: passportEvent)
        XCTAssertTrue(cold.buttons["passportLogVisit"].waitForExistence(timeout: 15))
        XCTAssertEqual(cold.staticTexts["passportVisits"].label, "0")
        cold.terminate()

        // XCUIApplication.open relaunches the app. Use system delivery to exercise the running tour.
        let warm = launchUpgrade(resume: true)
        XCTAssertTrue(warm.buttons["upgradeTour"].wait(for: \.isHittable, toEqual: true, timeout: 12))
        XCUIDevice.shared.system.open(URL(string: "worldniche-event://passport?invite=invalid")!)
        XCTAssertTrue(warm.buttons["upgradeTour"].isHittable)
        XCTAssertFalse(warm.navigationBars["Friend invitation"].exists)
        warm.buttons["upgradeTour"].tap()
        XCTAssertTrue(warm.buttons["tourSkip"].waitForExistence(timeout: 8))
        XCUIDevice.shared.system.open(passportEvent)
        XCTAssertTrue(warm.buttons["passportLogVisit"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(warm.buttons["tourSkip"].exists)
        warm.terminate()

        let next = launchUpgrade(resume: true)
        XCTAssertTrue(next.buttons["upgradeSkip"].wait(for: \.isHittable, toEqual: true, timeout: 12))
        next.buttons["upgradeSkip"].tap()
        assertDiscovery(next)
        XCUIDevice.shared.system.open(passportEvent)
        XCTAssertTrue(next.buttons["passportLogVisit"].waitForExistence(timeout: 8))
        next.terminate()
        assertDiscovery(launchUpgrade(resume: true))
    }

    @MainActor
    func testPassportEventYieldsToQuizAndInvitation() {
        let quiz = launchUpgrade(account: "quiz", extra: ["-worldniche-test-notification"], url: passportEvent)
        XCTAssertTrue(quiz.staticTexts["quizQuestion"].waitForExistence(timeout: 15))
        XCUIDevice.shared.system.open(passportEvent)
        quiz.navigationBars["Daily country quiz"].buttons["Close"].tap()
        assertDiscovery(quiz)
        quiz.terminate()

        let invite = launchUpgrade(account: "signup", extra: ["-worldniche-test-invite"], url: passportEvent)
        XCTAssertTrue(invite.buttons["finishProfileForInvitation"].waitForExistence(timeout: 15))
        XCUIDevice.shared.system.open(passportEvent)
        invite.navigationBars["Friend invitation"].buttons["Close"].tap()
        assertDiscovery(invite)
    }

    @MainActor
    func testWelcomeAndGuidedTour() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "gate", "-worldniche-intro-fixture", "fresh",
                               "-worldniche-reading-fixture", "ready"]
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
        XCTAssertTrue(title.wait(for: \.label, toEqual: "Hang up your travels", timeout: 3))
        XCTAssertFalse(app.buttons["spinButton"].exists)
        let apple = app.buttons.matching(NSPredicate(format: "identifier == 'accountApple' AND value == 'simulated'")).firstMatch
        XCTAssertTrue(apple.waitForExistence(timeout: 5))
        apple.tap()
        // This account already chose a name and automatic checks.
        let ready = app.buttons["introContinue"]
        XCTAssertTrue(ready.wait(for: \.isEnabled, toEqual: true, timeout: 12))
        ready.tap()
        app.buttons["completeProfileSetup"].tap()
        XCTAssertTrue(app.buttons["introContinueExploring"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        app.buttons["introContinueExploring"].tap()
        finishGuidedTour(app)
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
    private func finishGuidedTour(_ app: XCUIApplication) {
        for title in ["Start anywhere", "Let the globe choose", "Collect your stamps", "Hang your favorites", "Find your people"] {
            let heading = app.staticTexts["tourTitle"]
            XCTAssertTrue(heading.waitForExistence(timeout: 8))
            XCTAssertTrue(heading.wait(for: \.label, toEqual: title, timeout: 6))
            app.buttons["tourNext"].tap()
        }
        XCTAssertTrue(app.buttons["tourNext"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    private func launchUpgrade(account: String = "existing-private", resume: Bool = false,
                               extra: [String] = [], url: URL? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", account, "-worldniche-reading-fixture", "ready",
                               "-worldniche-intro-fixture", resume ? "upgrade-resume" : "upgrade"] + extra
        if let url {
            app.terminate()
            app.open(url)
        } else {
            app.launch()
        }
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo")
        }
        return app
    }

    @MainActor
    private func launchIntro(extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", "signup", "-worldniche-intro-fixture", "fresh"] + extra
        app.launch()
        return app
    }

    @MainActor
    private func nameProfile(_ name: String, in app: XCUIApplication) {
        let field = app.textFields["profileNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["introContinue"].isEnabled)
        for _ in 0..<5 where !field.isHittable { app.scrollViews.firstMatch.swipeUp() }
        field.tap()
        field.typeText(name + "\n")
        XCTAssertTrue(app.buttons["introContinue"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
        app.buttons["introContinue"].tap()
        XCTAssertTrue(app.buttons["completeProfileSetup"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func assertDiscovery(_ app: XCUIApplication) {
        XCTAssertTrue(discoveryDestination(app).waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["discoverHeadline"].exists)
        XCTAssertFalse(app.buttons["accountApple"].exists)
        XCTAssertFalse(app.buttons["upgradeSkip"].exists)
    }

    @MainActor
    private func discoveryDestination(_ app: XCUIApplication) -> XCUIElement {
        let tab = app.tabBars.buttons["Explore"]
        return tab.exists ? tab : app.buttons["Explore"].firstMatch
    }
}
