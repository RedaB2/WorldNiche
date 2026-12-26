import XCTest

final class PostVisitUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    private enum Entry { case settings, cancelOffer, snoozeOffer, explore }

    @MainActor private func launch(_ mode: String, account: Bool = false, entry: Entry = .settings) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               "-worldniche-post-visits", mode] +
            (account ? ["-worldniche-social-fixture", "quiz"] : ["-worldniche-journal-fixture", "reading-reset"])
        if entry == .explore {
            app.launchArguments.removeAll { $0 == "-worldniche-skip-intro" }
            app.launchArguments += ["-worldniche-intro-fixture", "fresh"]
        }
        app.launch()
        if entry == .explore {
            XCTAssertTrue(app.buttons["introSkip"].waitForExistence(timeout: 15))
            XCTAssertFalse(app.buttons["postVisitOffer"].exists)
            app.buttons["introSkip"].tap()
        }
        let profile = app.buttons["Profile"].firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        if entry != .settings {
            let passport = app.buttons["Passport"].firstMatch
            let offer = app.buttons["postVisitOffer"].firstMatch
            XCTAssertTrue(offer.waitForExistence(timeout: 8))
            XCTAssertFalse(app.buttons["postVisitBackgroundOffer"].exists)
            let later = app.buttons["postVisitLater"].firstMatch
            XCTAssertEqual(later.label, "Not now")
            XCTAssertFalse(app.buttons["No thanks"].exists)
            let action = entry == .snoozeOffer ? later : offer
            if !action.isHittable { app.swipeUp() }
            capture("Post-visit setup offer", app)
            action.tap()
            if entry == .explore { return app }
            if entry == .cancelOffer {
                let cancel = app.buttons["postVisitCancel"]
                XCTAssertTrue(cancel.waitForExistence(timeout: 6))
                XCTAssertFalse(app.buttons["postVisitEnable"].isEnabled)
                cancel.tap()
            }
            XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
            assertOfferDismissed(app)
            XCTAssertTrue(passport.wait(for: \.isHittable, toEqual: true, timeout: 5))
            passport.tap()
            XCTAssertFalse(offer.waitForExistence(timeout: 1))
            XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        }
        openSettings(app)
        return app
    }

    @MainActor private func assertOfferDismissed(_ app: XCUIApplication) {
        XCTAssertFalse(app.buttons["postVisitLater"].exists)
        XCTAssertFalse(app.buttons["postVisitBackgroundLater"].exists)
        XCTAssertFalse(app.buttons["postVisitOfferSettings"].exists)
        XCTAssertFalse(app.buttons["postVisitLocationSettings"].exists)
        XCTAssertFalse(app.staticTexts["Post-visit reminders are on"].exists)
        XCTAssertFalse(app.staticTexts["Finish setting up reminders"].exists)
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        let profile = app.buttons["Profile"].firstMatch
        if !profile.exists { app.buttons["Passport"].firstMatch.tap() }
        XCTAssertTrue(profile.wait(for: \.isHittable, toEqual: true, timeout: 5))
        profile.tap()
        app.buttons["profileSettings"].tap()
        XCTAssertTrue(app.switches["postVisitReminders"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor private func backgroundApp(_ app: XCUIApplication) {
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            // Home can target the cover screen while the unfolded app stays active.
            XCUIApplication(bundleIdentifier: "com.apple.Preferences").activate()
        } else {
            XCUIDevice.shared.press(.home)
        }
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 3) || app.state == .runningBackgroundSuspended)
    }

    @MainActor private func toggle(_ element: XCUIElement) {
        let control = element.switches.firstMatch
        if control.exists { control.tap() } else { element.tap() }
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor private func selectHome(_ app: XCUIApplication) {
        let choose = app.buttons["chooseHomeCountry"]
        XCTAssertTrue(choose.wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(app.buttons["postVisitEnable"].isEnabled)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        choose.tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 6))
        search.tap()
        search.typeText("Germany")
        app.buttons["home_DE"].tap()
        let enable = app.buttons["postVisitEnable"]
        XCTAssertTrue(enable.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertTrue(enable.isEnabled)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
        capture("Home excluded before any request", app)
        enable.tap()
    }

    @MainActor func testDeniedKeepsQuizIndependent() {
        let app = launch("denied", account: true)
        // The simulated denial is discovered only after the person opts in.
        // Visiting Settings for the quiz must leave the location service idle.
        let postVisit = app.switches["postVisitReminders"].firstMatch
        XCTAssertTrue(postVisit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(postVisit.isEnabled)
        XCTAssertFalse(app.buttons["postVisitLocationSettings"].exists)
        toggle(postVisit)
        selectHome(app)
        XCTAssertTrue(app.buttons["postVisitLocationSettings"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.switches["postVisitReminders"].firstMatch.isEnabled)
        let quiz = app.switches["quizReminderToggle"].firstMatch
        XCTAssertTrue(quiz.isEnabled)
        XCTAssertEqual(quiz.value as? String, "0")
        XCTAssertFalse(app.switches["postVisitBackground"].firstMatch.exists)
    }

    @MainActor func testCancelBeforePermissions() {
        let app = launch("unsupported")
        let postVisit = app.switches["postVisitReminders"].firstMatch
        // The sheet can expose this switch while it's still sliding into place.
        XCTAssertTrue(postVisit.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(postVisit.isEnabled)
        XCTAssertEqual(postVisit.value as? String, "0")
        toggle(postVisit)
        let cancel = app.buttons["postVisitCancel"]
        XCTAssertTrue(cancel.waitForExistence(timeout: 5))
        app.buttons["chooseHomeCountry"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("zzzzz")
        XCTAssertTrue(app.staticTexts["No countries found"].waitForExistence(timeout: 5))
        capture("Empty home search", app)
        app.buttons["clearHomeSearch"].tap()
        search.tap()
        search.typeText("Germany")
        app.buttons["home_DE"].tap()
        XCTAssertTrue(cancel.wait(for: \.isHittable, toEqual: true, timeout: 5))
        cancel.tap()
        XCTAssertEqual(postVisit.value as? String, "0")
        XCTAssertFalse(app.buttons["changeHome"].exists)
        XCTAssertFalse(app.switches["postVisitBackground"].firstMatch.exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
    }

    @MainActor private func checkBackgroundOffer(_ app: XCUIApplication, run: String, system: XCUIElement) {
        let offer = app.buttons["postVisitBackgroundOffer"].firstMatch
        XCTAssertTrue(offer.waitForExistence(timeout: 8))
        let request = run == "nudge" || run == "nudge-keep"
        let later = app.buttons["postVisitBackgroundLater"].firstMatch
        XCTAssertEqual(later.label, "Not now")
        XCTAssertFalse(app.buttons["No thanks"].exists)
        let action = request ? offer : later
        if !action.isHittable { app.swipeUp() }
        XCTAssertTrue(action.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertFalse(system.exists)
        capture("Optional background checks", app)
        action.tap()
        if request {
            let choice = run == "nudge" ? "Always" : "Using"
            let answer = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] %@", choice)).firstMatch
            XCTAssertTrue(answer.waitForExistence(timeout: 8))
            answer.tap()
            XCTAssertTrue(system.waitForNonExistence(timeout: 5))
            if run == "nudge-keep" {
                XCTAssertTrue(app.buttons["postVisitLocationSettings"].waitForExistence(timeout: 5))
            }
        }
        XCTAssertTrue(offer.waitForNonExistence(timeout: 5))
        XCTAssertFalse(system.exists)
        if !request {
            assertOfferDismissed(app)
            capture("Background offer dismissed", app)
        }
        openSettings(app)
        XCTAssertEqual(app.switches["postVisitReminders"].firstMatch.value as? String, "1")
        XCTAssertEqual(app.switches["postVisitBackground"].firstMatch.value as? String, request ? "1" : "0")
        XCTAssertEqual(app.buttons["postVisitLocationSettings"].exists, run == "nudge-keep")
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Passport"].firstMatch.tap()
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        XCTAssertFalse(offer.waitForExistence(timeout: 1))
        XCTAssertFalse(system.exists)
    }

    // Dedicated synthetic simulators only. This test intentionally responds to
    // system permission dialogs and must never run on the developer's library.
    @MainActor func testSystemPostVisit() throws {
        let environment = ProcessInfo.processInfo.environment
        let run = environment["WORLDNICHE_POST_VISIT_TEST"] ?? ""
        let usesLocation = run == "live"
        let nudge = ["nudge", "nudge-keep", "nudge-later", "nudge-explore-later"].contains(run)
        try XCTSkipUnless(nudge || ["background", "cold", "deny", "deny-notifications", "cancel", "off", "live"].contains(run),
                          "Select an isolated post-visit scenario.")
        try XCTSkipUnless(environment["SIMULATOR_UDID"] != nil, "Use a fresh disposable simulator with a simulated location.")
        let entry: Entry = switch run {
        case "cold", "cancel": .cancelOffer
        case "nudge-later": .snoozeOffer
        case "nudge", "nudge-keep", "nudge-explore-later": .explore
        default: .settings
        }
        let app = launch(usesLocation ? run : (run == "cold" ? "simulated-cold" : "simulated"), entry: entry)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let system = springboard.alerts.firstMatch
        let postVisit = app.switches["postVisitReminders"].firstMatch
        NSLog("DEMO_BEGIN")
        if entry != .explore {
            XCTAssertEqual(postVisit.value as? String, "0")
            Thread.sleep(forTimeInterval: 1.3)
            toggle(postVisit)
        }
        selectHome(app)
        XCTAssertTrue(system.waitForExistence(timeout: 10))
        let deny = system.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don'")).firstMatch
        if run == "deny" {
            deny.tap()
            XCTAssertTrue(app.buttons["postVisitLocationSettings"].waitForExistence(timeout: 6))
            XCTAssertEqual(postVisit.value as? String, "0")
            return
        }
        let allow = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Using'")).firstMatch
        XCTAssertTrue(allow.waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 0.8)
        allow.tap()
        let notifications = system.buttons["Allow"].firstMatch
        if run == "deny-notifications" {
            XCTAssertTrue(notifications.waitForExistence(timeout: 10))
            deny.tap()
            XCTAssertTrue(app.buttons["postVisitNotificationSettings"].waitForExistence(timeout: 6))
            XCTAssertEqual(postVisit.value as? String, "0")
            XCTAssertFalse(app.switches["postVisitBackground"].firstMatch.exists)
            XCTAssertEqual(app.switches["quizReminderToggle"].firstMatch.value as? String, "0")
            return
        }
        if notifications.waitForExistence(timeout: 6) { notifications.tap() }
        let background = app.switches["postVisitBackground"].firstMatch
        if entry != .explore {
            let enabled = expectation(for: NSPredicate(format: "value == '1'"), evaluatedWith: postVisit)
            wait(for: [enabled], timeout: 7)
            XCTAssertEqual(app.switches["quizReminderToggle"].firstMatch.value as? String, "0")
            if nudge {
                XCTAssertEqual(background.value as? String, "0")
                app.buttons["Done"].firstMatch.tap()
                app.buttons["Passport"].firstMatch.tap()
            }
        }
        if nudge {
            checkBackgroundOffer(app, run: run, system: system)
            return
        }
        if background.waitForExistence(timeout: 3) {
            toggle(background)
            app.alerts.firstMatch.buttons["Continue"].firstMatch.tap()
            let always = system.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'Always'")).firstMatch
            if always.waitForExistence(timeout: 5) { always.tap() }
        }
        capture("Post-visit settings", app)
        if usesLocation {
            XCTAssertEqual(background.value as? String, "1")
            app.buttons["Done"].firstMatch.tap()
            app.buttons["Passport"].firstMatch.tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            NSLog("BASELINE_READY")
            Thread.sleep(forTimeInterval: 6)
            backgroundApp(app)
            NSLog("BACKGROUND_CHANGE")
            XCTAssertFalse(springboard.staticTexts["Did you visit Germany?"].exists)
        } else {
            let action = app.buttons["simulatePostVisit"]
            if !action.isHittable { app.swipeUp() }
            action.tap()
            Thread.sleep(forTimeInterval: 1)
            if run == "off" { toggle(postVisit) }
            app.buttons["Done"].firstMatch.tap()
            app.buttons["Passport"].firstMatch.tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            backgroundApp(app)
            if run == "cold" { app.terminate() }
        }
        let departed = usesLocation ? "France" : "United Kingdom"
        let banner = springboard.staticTexts[usesLocation ? "Did you visit France?" : "Did you visit the United Kingdom?"].firstMatch
        if run == "off" {
            XCTAssertFalse(banner.waitForExistence(timeout: 10))
            app.activate()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            return
        }
        XCTAssertTrue(banner.waitForExistence(timeout: usesLocation ? 75 : 14))
        if usesLocation {
            XCTAssertNotEqual(app.state, .runningForeground)
            NSLog("BANNER_WHILE_BACKGROUND")
        }
        capture("System post-visit notification", springboard)
        banner.tap()
        XCTAssertTrue(app.staticTexts[departed].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(app.buttons["saveVisit"].exists)
        XCTAssertFalse(app.staticTexts[usesLocation ? "Germany" : "France"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["visitPrecision"].exists)
        capture("Departed country before saving", app)
        if run == "cancel" {
            // A reminder opens its own hosting controller. Its picker needs the same journal and facts as Passport.
            app.buttons["Change"].tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 6))
            search.tap()
            search.typeText("Tokyo")
            let japan = app.buttons["countryRow_JP"]
            XCTAssertTrue(japan.waitForExistence(timeout: 6))
            japan.tap()
            XCTAssertTrue(app.staticTexts["Japan"].firstMatch.waitForExistence(timeout: 6))
            capture("Changed suggestion before saving", app)
            app.buttons["cancelVisit"].tap()
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            return
        }
        Thread.sleep(forTimeInterval: 1)
        app.buttons["saveVisit"].tap()
        if app.buttons["Done"].firstMatch.exists { app.buttons["Done"].firstMatch.tap() }
        if app.buttons["introSkip"].exists { app.buttons["introSkip"].tap() }
        app.buttons["Passport"].firstMatch.tap()
        XCTAssertTrue(app.buttons[usesLocation ? "stamp_FR" : "stamp_GB"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons[usesLocation ? "stamp_DE" : "stamp_FR"].exists)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
        capture("After explicit save", app)
        Thread.sleep(forTimeInterval: 2)
        NSLog("DEMO_END")
        backgroundApp(app)
        Thread.sleep(forTimeInterval: 2)
        app.activate()
        Thread.sleep(forTimeInterval: 3)
        XCTAssertFalse(banner.exists)
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
    }
}
