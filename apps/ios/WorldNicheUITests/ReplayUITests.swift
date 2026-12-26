#if DEBUG && targetEnvironment(simulator)
import XCTest

/// Synthetic photos, a synthetic account and no network. The first replay is
/// off in every other suite, so its arguments always say "first".
final class ReplayUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    // MARK: A new traveler

    @MainActor func testReplayFillsTheJournalAndLeadsToAProfile() {
        let app = launch("gate-new")
        watch(app)
        XCTAssertEqual(app.staticTexts["replayKeep"].label, "All 9 trips go straight into your private Journal.")
        assertNothingToShare(app)
        capture("Replay before an account", app)
        signIn(app)
        let packed = app.descendants(matching: .any)["journalPacked"].firstMatch
        XCTAssertTrue(packed.waitForExistence(timeout: 15))
        XCTAssertTrue(packed.label.contains("9 trips, packed."))
        tap(app.buttons["introContinue"])

        name("Mira", in: app)
        capture("Name and portrait", app)
        tap(app.buttons["introContinue"])
        let next = app.buttons["introContinue"]
        XCTAssertTrue(app.buttons["favorite_JP"].waitForExistence(timeout: 6))
        XCTAssertFalse(next.isEnabled)
        for country in ["JP", "FR"] { reveal(app.buttons["favorite_" + country], in: app).tap() }
        XCTAssertTrue(next.wait(for: \.isEnabled, toEqual: true, timeout: 5))
        XCTAssertTrue(app.buttons["favorite_JP"].isSelected)
        XCTAssertTrue(app.buttons["favorite_FR"].isSelected)
        capture("Two favorites", app)
        next.tap()
        tap(app.buttons["completeProfileSetup"])
        let ready = app.descendants(matching: .any)["profileReady"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 12))
        XCTAssertTrue(ready.label.contains("Welcome aboard, Mira."))

        // Sharing opens only now, with the account in place.
        tap(app.buttons["introShareReplay"])
        XCTAssertTrue(app.buttons["replayShare"].waitForExistence(timeout: 20))
        tap(app.buttons["replayClose"])
        tap(app.buttons["introJournal"])
        Stamps.expect("JP", "Not rated yet", in: app)
        Stamps.open("JP", in: app)
        XCTAssertTrue(app.buttons["editVisit_JP"].waitForExistence(timeout: 8))
        Stamps.rate(5, in: app)
        Stamps.expect("JP", "5 stars", in: app)
        Stamps.close(app)
        assertPassport(9, in: app)
        app.terminate()

        let again = launch("gate-resume", photos: nil, extra: ["-worldniche-skip-intro"])
        assertPassport(9, in: again)
        XCTAssertFalse(again.buttons["replayStart"].exists)
    }

    @MainActor func testSkippingGoesToSignInAndTheWelcomeStaysAway() {
        let app = launch("gate-new")
        XCTAssertTrue(app.staticTexts["replayTitle"].waitForExistence(timeout: 12))
        assertNothingToShare(app)
        tap(app.buttons["replaySkip"])
        XCTAssertTrue(app.buttons["accountApple"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.switches["accountKeepTrips"].exists)
        // The gate keeps a way back for someone who changes their mind.
        tap(app.buttons["accountReplay"])
        XCTAssertTrue(app.buttons["replayStart"].waitForExistence(timeout: 8))
        tap(app.buttons["replaySkip"])
        signIn(app)
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.descendants(matching: .any)["journalPacked"].exists)
        tap(app.buttons["introSkip"])
        assertPassport(0, in: app)
        XCTAssertTrue(app.buttons["passportFindVisits"].exists)
        XCTAssertFalse(app.buttons["passportReplay"].exists)
    }

    @MainActor func testTripsCanBeLeftOutOfTheJournal() {
        let app = launch("gate-new")
        watch(app)
        tap(app.buttons["replayClose"])
        let keep = app.switches["accountKeepTrips"].firstMatch
        XCTAssertTrue(keep.waitForExistence(timeout: 8))
        turnOff(keep)
        tap(app.buttons["accountReplay"])
        watch(app)
        XCTAssertEqual(app.staticTexts["replayKeep"].label, "Nothing from this replay will be added to your Journal.")
        signIn(app)
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 12))
        tap(app.buttons["introSkip"])
        assertPassport(0, in: app)
    }

    @MainActor func testEditedTripsAreTheOnlyOnesSaved() {
        let app = launch("gate-new")
        watch(app)
        tap(app.buttons["replayEdit"])
        for country in ["MA", "JP"] {
            let row = app.buttons["replayTrip_" + country]
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            XCTAssertTrue(row.isSelected)
            row.tap()
            XCTAssertFalse(row.isSelected)
        }
        tap(app.buttons["replayEditDone"])
        // A shorter list plays again from the start.
        XCTAssertTrue(app.staticTexts["replayKeep"].waitForNonExistence(timeout: 5))
        skipAhead(app)
        XCTAssertEqual(app.staticTexts["replayKeep"].label, "All 7 trips go straight into your private Journal.")
        tap(app.buttons["replayClose"])
        tap(app.buttons["accountReplay"])
        watch(app)
        XCTAssertEqual(app.staticTexts["replayKeep"].label, "All 7 trips go straight into your private Journal.")
        tap(app.buttons["replayEdit"])
        for country in ["MA", "JP"] {
            let row = app.buttons["replayTrip_" + country]
            XCTAssertTrue(row.waitForExistence(timeout: 6))
            XCTAssertFalse(row.isSelected)
        }
        tap(app.navigationBars.buttons["Cancel"].firstMatch)
        signIn(app)
        XCTAssertTrue(app.descendants(matching: .any)["journalPacked"].firstMatch.waitForExistence(timeout: 15))
        tap(app.buttons["introSkip"])
        assertPassport(7, in: app)
        XCTAssertFalse(app.buttons["stamp_JP"].exists)
        XCTAssertFalse(app.buttons["stamp_MA"].exists)
    }

    @MainActor func testRelaunchBeforeSignInKeepsTheTrips() {
        let app = launch("gate-new")
        watch(app)
        tap(app.buttons["replayClose"])
        XCTAssertTrue(app.switches["accountKeepTrips"].firstMatch.waitForExistence(timeout: 8))
        app.terminate()
        // The same device, still signed out. The welcome does not start over.
        let next = launch("gate-again")
        XCTAssertTrue(next.buttons["accountApple"].waitForExistence(timeout: 12))
        XCTAssertFalse(next.buttons["replayStart"].exists)
        XCTAssertTrue(next.switches["accountKeepTrips"].firstMatch.waitForExistence(timeout: 8))
        signIn(next)
        XCTAssertTrue(next.descendants(matching: .any)["journalPacked"].firstMatch.waitForExistence(timeout: 15))
        tap(next.buttons["introSkip"])
        assertPassport(9, in: next)
    }

    @MainActor func testSearchesWithoutTripsStillReachSignIn() {
        for (mode, title) in [("denied", "Photos are off"), ("restricted", "Photos aren’t available"),
                              ("empty", "Your first stamp is waiting"), ("changed", "That didn’t work"),
                              ("limited-empty", "Your first stamp is waiting")] {
            let app = launch("gate-new", photos: mode, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
            tap(reveal(app.buttons["replayStart"], in: app))
            let message = app.staticTexts["replayMessage"]
            XCTAssertTrue(message.waitForExistence(timeout: 12), mode)
            XCTAssertEqual(message.label, title)
            assertNothingToShare(app)
            if mode == "limited-empty" {
                tap(reveal(app.buttons["replayChoosePhotos"], in: app))
                skipAhead(app)
                XCTAssertTrue(app.buttons["replayApple"].waitForExistence(timeout: 8))
                app.terminate()
                continue
            }
            XCTAssertFalse(app.buttons["replayChoosePhotos"].exists)
            tap(reveal(app.buttons["replayContinue"], in: app))
            XCTAssertTrue(app.buttons["accountApple"].waitForExistence(timeout: 8))
            XCTAssertFalse(app.switches["accountKeepTrips"].exists)
            app.terminate()
        }
    }

    @MainActor func testSkipStopsASlowSearch() {
        let app = launch("gate-new", photos: "slow")
        tap(app.buttons["replayStart"])
        XCTAssertTrue(app.descendants(matching: .any)["replayBuilding"].firstMatch.waitForExistence(timeout: 6))
        tap(app.buttons["replaySkip"])
        XCTAssertTrue(app.buttons["accountApple"].waitForExistence(timeout: 8))
    }

    @MainActor func testFailedSignInStaysOnTheReplay() {
        let app = launch("gate-failure")
        watch(app)
        signIn(app)
        XCTAssertTrue(app.staticTexts["accountError"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["replayApple"].isEnabled)
        assertNothingToShare(app)
    }

    @MainActor func testInvitationComesBeforeTheReplay() {
        let app = launch("gate-new", extra: ["-worldniche-test-invite"])
        XCTAssertTrue(app.switches["accountAcceptInvitation"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["replayStart"].exists)
        XCTAssertFalse(app.buttons["accountReplay"].exists)
    }

    @MainActor func testExistingJournalIsOnlyOfferedMissingTrips() {
        let app = launch("gate-history", extra: ["-worldniche-skip-intro"])
        watch(app)
        signIn(app)
        // Japan 2026 and France 2023 are already there. Kenya is only there.
        let morocco = app.buttons["replayTrip_MA"]
        XCTAssertTrue(morocco.waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["replayTrip_JP"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "replayTrip_FR").count, 1)
        morocco.tap()
        tap(app.buttons["replayEditDone"])
        XCTAssertTrue(morocco.waitForNonExistence(timeout: 6))
        Stamps.expect("FR", "Not rated yet", in: app)
        XCTAssertFalse(Stamps.stamp("MA", in: app).exists)
        assertPassport(9, in: app)
        XCTAssertFalse(app.buttons["stamp_MA"].exists)
    }

    @MainActor func testDeletedAccountLeavesNothingBehind() {
        let app = launch("gate-new")
        watch(app)
        signIn(app)
        XCTAssertTrue(app.descendants(matching: .any)["journalPacked"].firstMatch.waitForExistence(timeout: 15))
        tap(app.buttons["introSkip"])
        tap(app.buttons["Profile"].firstMatch)
        tap(app.buttons["setupSettings"])
        let delete = app.buttons["deleteAccountAndData"]
        for _ in 0..<10 where !delete.exists || !delete.isHittable { app.collectionViews.firstMatch.swipeUp() }
        delete.tap()
        tap(app.buttons.matching(NSPredicate(format:
            "identifier == 'confirmDeleteAccount' OR (label == 'Delete account and all data' AND identifier != 'deleteAccountAndData')"
        )).firstMatch)
        XCTAssertTrue(app.buttons["accountApple"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.switches["accountKeepTrips"].exists)
        XCTAssertFalse(app.buttons["replayStart"].exists)
        XCTAssertEqual(app.buttons["accountReplay"].label, "See my travels come alive")
    }

    // MARK: Lengths and sizes

    @MainActor func testHundredsOfTripsStillFinishOnTime() {
        let app = launch("gate-new", photos: "crowded")
        tap(app.buttons["replayStart"])
        XCTAssertTrue(app.buttons["replaySkipAhead"].waitForExistence(timeout: 20))
        let started = Date.now
        XCTAssertTrue(app.buttons["replayApple"].waitForExistence(timeout: 45))
        XCTAssertLessThan(Date.now.timeIntervalSince(started), 38)
        XCTAssertEqual(app.staticTexts["replayKeep"].label, "All 400 trips go straight into your private Journal.")
        capture("400 trips", app)
        signIn(app)
        XCTAssertTrue(app.descendants(matching: .any)["journalPacked"].firstMatch.waitForExistence(timeout: 20))
        tap(app.buttons["introSkip"])
        assertPassport(400, in: app)
    }

    @MainActor func testLargeTextKeepsEveryStepReachable() {
        let app = launch("gate-new", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        XCTAssertTrue(app.buttons["replaySkip"].wait(for: \.isHittable, toEqual: true, timeout: 12))
        capture("Welcome with large text", app)
        watch(app)
        for id in ["replayApple", "replayEdit", "replayAgain", "replayClose"] { XCTAssertTrue(app.buttons[id].isHittable, id) }
        capture("Finale with large text", app)
        signIn(app)
        tap(app.buttons["introContinue"])
        name("Mira", in: app)
        tap(app.buttons["introContinue"])
        let next = app.buttons["introContinue"]
        for country in ["JP", "FR"] {
            let stamp = app.buttons["favorite_" + country]
            XCTAssertTrue(stamp.waitForExistence(timeout: 8))
            // A stamp behind the buttons at the bottom still reports itself as hittable.
            for _ in 0..<8 where stamp.frame.midY > next.frame.minY - 20 { drag(app) }
            tap(stamp)
            XCTAssertTrue(stamp.wait(for: \.isSelected, toEqual: true, timeout: 5), country)
        }
        capture("Favorites with large text", app)
        tap(app.buttons["introContinue"])
        tap(reveal(app.buttons["completeProfileWithoutChecks"], in: app))
        XCTAssertTrue(app.descendants(matching: .any)["profileReady"].firstMatch.waitForExistence(timeout: 12))
        XCTAssertTrue(reveal(app.buttons["introShareReplay"], in: app).isHittable)
        XCTAssertTrue(reveal(app.buttons["introJournal"], in: app).isHittable)
    }

    // MARK: Someone with a Journal

    @MainActor func testReplayAnyYearAndShareTheVideo() {
        let app = launch("travel", photos: nil, extra: ["-worldniche-skip-intro"])
        tap(app.buttons["Passport"].firstMatch)
        tap(reveal(app.buttons["passportReplay"], in: app))
        skipAhead(app)
        let period = app.buttons["replayPeriod"]
        XCTAssertTrue(period.waitForExistence(timeout: 8))
        XCTAssertTrue(period.label.contains("All time"))
        capture("All time", app)
        period.tap()
        let year = app.buttons.matching(NSPredicate(format: "label MATCHES '20[0-9]{2}'")).firstMatch
        XCTAssertTrue(year.waitForExistence(timeout: 5))
        let label = year.label
        year.tap()
        skipAhead(app)
        XCTAssertTrue(period.waitForExistence(timeout: 8))
        XCTAssertTrue(period.label.contains(label))
        capture("One year", app)

        tap(app.buttons["replayShare"])
        let preview = app.descendants(matching: .any)["replaySharePreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 8))
        XCTAssertTrue(preview.label.contains(label), preview.label)
        if label == "2026" {
            for detail in ["Kyoto, Japan", "May 2026", "Essaouira, Morocco", "February 2026", "2 photos"] {
                XCTAssertTrue(preview.label.contains(detail), preview.label)
            }
            let photos = reveal(app.switches["replaySharePhotos"].firstMatch, in: app)
            turnOff(photos)
            let updated = expectation(for: NSPredicate(format: "label CONTAINS 'No photos'"), evaluatedWith: preview)
            wait(for: [updated], timeout: 6)
            XCTAssertFalse(preview.label.contains("with a photo"), preview.label)
        }
        tap(app.buttons["replayExport"])
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 90))
        capture("Video ready to share", app)
    }

    /// The replay underneath reacts to touches too. A button that only answers
    /// on its symbol loses the rest of its circle to it.
    @MainActor func testButtonsAnswerAcrossTheirWholeShape() {
        let app = launch("travel", photos: nil, extra: ["-worldniche-skip-intro", "-worldniche-replay-hold-for-skip"])
        tap(app.buttons["Passport"].firstMatch)
        tap(reveal(app.buttons["passportReplay"], in: app))
        let skip = app.buttons["replaySkipAhead"], sound = app.buttons["replaySound"], again = app.buttons["replayAgain"]
        // Skip appears after packing. The corner tap and transition verify the hit,
        // without asking XCTest for an activation point during the transition.
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        let label = sound.label
        tapCorner(sound)
        XCTAssertTrue(sound.wait(for: \.label, toEqual: label == "Mute" ? "Turn sound on" : "Mute", timeout: 5))
        tapCorner(sound)
        XCTAssertTrue(sound.wait(for: \.label, toEqual: label, timeout: 5))
        tapCorner(skip)
        XCTAssertTrue(again.wait(for: \.isHittable, toEqual: true, timeout: 12))
        tapCorner(again)
        XCTAssertTrue(skip.waitForExistence(timeout: 8))
        tapCorner(skip)
        tap(app.buttons["replayShare"])
        XCTAssertTrue(app.descendants(matching: .any)["replaySharePreview"].firstMatch.waitForExistence(timeout: 8))
        app.navigationBars.buttons["Close"].firstMatch.tap()
        let close = app.buttons["replayClose"]
        XCTAssertTrue(close.wait(for: \.isHittable, toEqual: true, timeout: 8))
        tapCorner(close)
        XCTAssertTrue(app.buttons["passportReplay"].wait(for: \.isHittable, toEqual: true, timeout: 8))
        XCTAssertFalse(close.exists)
    }

    // MARK: Helpers

    @MainActor private func tapCorner(_ element: XCUIElement) {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.2)).tap()
    }

    @MainActor private func launch(_ mode: String, photos: String? = "world", extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", mode, "-worldniche-replay-fixture", "first",
                               "-worldniche-reading-fixture", "ready"] + extra
        if !extra.contains("-worldniche-skip-intro") {
            app.launchArguments += ["-worldniche-intro-fixture", mode == "gate-again" ? "resume" : "fresh"]
        }
        if let photos { app.launchArguments += ["-worldniche-photo-hints", photos] }
        app.launch()
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo")
        }
        return app
    }

    /// Start the replay and go straight to its last scene.
    @MainActor private func watch(_ app: XCUIApplication) {
        tap(reveal(app.buttons["replayStart"], in: app))
        skipAhead(app)
        XCTAssertTrue(app.buttons["replayApple"].wait(for: \.isHittable, toEqual: true, timeout: 10))
    }

    @MainActor private func skipAhead(_ app: XCUIApplication) {
        let skip = app.buttons["replaySkipAhead"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20))
        skip.tap()
        XCTAssertTrue(app.buttons["replayAgain"].waitForExistence(timeout: 10))
    }

    @MainActor private func signIn(_ app: XCUIApplication) {
        let simulated = app.buttons.matching(NSPredicate(
            format: "identifier IN {'accountApple', 'replayApple'} AND value == 'simulated'"
        )).firstMatch
        guard simulated.waitForExistence(timeout: 10) else {
            XCTFail("Synthetic sign-in fixture missing. Refusing to tap native Apple authorization.")
            return
        }
        tap(simulated)
    }

    @MainActor private func name(_ value: String, in app: XCUIApplication) {
        let field = app.textFields["profileNameField"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        reveal(field, in: app).tap()
        field.typeText(value + "\n")
        XCTAssertTrue(app.buttons["introContinue"].wait(for: \.isEnabled, toEqual: true, timeout: 5))
    }

    @MainActor private func assertNothingToShare(_ app: XCUIApplication) {
        let share = app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'share' OR identifier CONTAINS[c] 'share'"))
        XCTAssertEqual(share.count, 0)
    }

    @MainActor private func assertPassport(_ count: Int, in app: XCUIApplication) {
        tap(app.buttons["Passport"].firstMatch)
        let visits = app.staticTexts["passportVisits"]
        XCTAssertTrue(visits.waitForExistence(timeout: 10))
        XCTAssertTrue(visits.wait(for: \.label, toEqual: String(count), timeout: 10), visits.label)
    }

    @discardableResult
    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        XCTAssertTrue(element.waitForExistence(timeout: 8))
        for _ in 0..<10 {
            if element.isHittable { break }
            drag(app)
        }
        return element
    }

    @MainActor private func drag(_ app: XCUIApplication) {
        // On Duo the app frame keeps portrait coordinates, so drag inside the page.
        let scroll = app.scrollViews.allElementsBoundByIndex.first { $0.isHittable } ?? app
        scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
            .press(forDuration: 0.05, thenDragTo: scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)),
                   withVelocity: .slow, thenHoldForDuration: 0.1)
    }

    @MainActor private func turnOff(_ row: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(row.value as? String, "1", file: file, line: line)
        let control = row.switches.firstMatch
        if control.exists {
            XCTAssertTrue(control.wait(for: \.isHittable, toEqual: true, timeout: 12), file: file, line: line)
            XCTAssertTrue(control.isEnabled, file: file, line: line)
            let on = control.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5))
            let off = control.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            // XCTest's .slow drag covered the switch in 126 ms, shorter than the
            // gaps between touch events in CI. Spread the movement over a second.
            on.press(forDuration: 0.8, thenDragTo: off, withVelocity: .init(rawValue: 30), thenHoldForDuration: 0.5)
        } else {
            tap(row, file: file, line: line)
        }
        let changed = expectation(for: NSPredicate(format: "value == '0'"), evaluatedWith: row)
        wait(for: [changed], timeout: 6)
    }

    @MainActor private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 12), "\(element)", file: file, line: line)
        XCTAssertTrue(element.wait(for: \.isEnabled, toEqual: true, timeout: 12), "\(element)", file: file, line: line)
        element.tap()
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
#endif
