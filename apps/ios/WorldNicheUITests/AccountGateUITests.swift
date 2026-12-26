#if DEBUG && targetEnvironment(simulator)
import XCTest

/// Only the simulator fixture can issue a synthetic session or delete a test account.
final class AccountGateUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor func testAppleOnlyColdStartAndLegalLinks() {
        let app = launch("gate", extra: ["-worldniche-intro-fixture", "fresh"])
        assertLocked(app)
        let apple = app.buttons["accountApple"]
        XCTAssertTrue(apple.wait(for: \.isHittable, toEqual: true, timeout: 5))
        XCTAssertTrue(apple.isEnabled)
        // The last link arrives after the button. Verify a single, settled
        // welcome screen with the first preview and an active sign-in action.
        let links = app.descendants(matching: .any)["accountCommunity"].firstMatch
        XCTAssertTrue(links.waitForExistence(timeout: 6))
        XCTAssertEqual(app.staticTexts.matching(identifier: "welcomeBrand").count, 1)
        XCTAssertEqual(app.staticTexts["welcomeTitle"].label, "Where next?")
        XCTAssertEqual(app.buttons["welcomeNext"].value as? String, "1 of 3")
        XCTAssertTrue(apple.isHittable)
        XCTAssertEqual(app.buttons.matching(identifier: "accountApple").count, 1)
        assertLegalLinks(app)
        capture("Account required before the first tour", app)
    }

    @MainActor func testAppleOnlySignInAndLinksAtAccessibilitySize() {
        let app = launch("gate", extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"])
        assertLocked(app)
        let apple = app.buttons["accountApple"]
        reveal(apple, in: app)
        XCTAssertGreaterThanOrEqual(apple.frame.height, 44)
        capture("Sign in with large text", app)
        assertLegalLinks(app)
        capture("Legal links with large text", app)
    }

    @MainActor func testMissingConfigurationKeepsLegalAccess() {
        let app = launch("gate-unconfigured")
        assertLocked(app)
        XCTAssertFalse(app.buttons["accountApple"].isEnabled)
        XCTAssertTrue(app.descendants(matching: .any)["appleSignInNotConfigured"].exists)
        assertLegalLinks(app)
    }

    @MainActor func testCancellationAndFailureStayLocked() {
        for mode in ["gate-cancel", "gate-failure"] {
            let app = launch(mode)
            assertLocked(app)
            signIn(app)
            let error = app.staticTexts["accountError"]
            if mode == "gate-failure" {
                XCTAssertTrue(error.waitForExistence(timeout: 6))
                XCTAssertFalse(error.label.isEmpty)
                capture("Sign-in failed, retry available", app)
            } else {
                XCTAssertFalse(error.waitForExistence(timeout: 1))
            }
            assertLocked(app)
            XCTAssertTrue(app.buttons["accountApple"].isEnabled)
            app.terminate()
        }
    }

    @MainActor func testProfileLoadCanRetryWithoutSigningInAgain() {
        let app = launch("gate-new", extra: ["-worldniche-intro-fixture", "fresh", "-worldniche-fail-first-profile"])
        signIn(app)
        let retry = app.buttons["retryLoadProfile"]
        XCTAssertTrue(retry.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["profileNameField"].exists)
        capture("Retry after sign-in", app)
        tap(retry)
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 12))
        XCTAssertFalse(app.buttons["accountApple"].exists)
    }

    @MainActor func testDeniedSessionsAndNotificationCannotRestorePrivateScreens() {
        for mode in ["gate-revoked", "gate-expired"] {
            let app = launch(mode, extra: ["-worldniche-test-notification"])
            assertLocked(app)
            app.terminate()
        }
        let app = launch("gate", extra: ["-worldniche-test-notification"])
        assertLocked(app)
        signIn(app)
        XCTAssertTrue(app.buttons["landingCountry"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertFalse(app.staticTexts["quizQuestion"].exists)
    }

    @MainActor func testWarmAndPendingInvitationCannotBypassSignIn() throws {
        let app = launch("gate", extra: ["-worldniche-test-invite"])
        assertLocked(app)
        let choice = app.switches["accountAcceptInvitation"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 6))
        XCTAssertEqual(choice.value as? String, "0")
        let disclosure = app.staticTexts["accountInvitationDisclosure"]
        XCTAssertTrue(disclosure.label.contains("automatically"))
        XCTAssertTrue(disclosure.label.contains("Passport countries and your exploration count"))
        tap(app.buttons["accountDismissInvitation"])
        XCTAssertFalse(choice.exists)
        assertLocked(app)
        signIn(app)
        XCTAssertTrue(app.buttons["landingCountry"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertFalse(app.navigationBars["Friend invitation"].exists)
        app.terminate()

        let warm = launch("gate")
        assertLocked(warm)
        let invalid = try XCTUnwrap(URL(string: "worldniche://invite/not-a-valid-token"))
        warm.open(invalid)
        assertLocked(warm)
        let valid = try XCTUnwrap(URL(string: "worldniche://invite/" + String(repeating: "a", count: 64)))
        warm.open(valid)
        let accept = warm.switches["accountAcceptInvitation"].firstMatch
        XCTAssertTrue(accept.waitForExistence(timeout: 6))
        XCTAssertEqual(accept.value as? String, "0")
        tap(accept.switches.firstMatch.exists ? accept.switches.firstMatch : accept)
        XCTAssertEqual(accept.value as? String, "1")
        assertLocked(warm)
        signIn(warm)
        // The synthetic server returns an unavailable link after the authorized preview.
        XCTAssertTrue(warm.staticTexts["invitationError"].waitForExistence(timeout: 8))
        let invitation = warm.navigationBars["Friend invitation"]
        tap(invitation.buttons["Close"])
        // The tab bar can briefly have no activation point during sheet dismissal.
        XCTAssertTrue(invitation.waitForNonExistence(timeout: 10))
        XCTAssertTrue(warm.buttons["landingCountry"].wait(for: \.isHittable, toEqual: true, timeout: 10))
        assertPassport(0, in: warm)
    }

    @MainActor func testRestoredSessionCanOpenQuizNotification() {
        let app = launch("quiz", extra: ["-worldniche-test-notification"])
        let question = app.staticTexts["quizQuestion"]
        XCTAssertTrue(question.waitForExistence(timeout: 10))
        XCTAssertEqual(question.label, "Which country has Vienna as its capital?")
        tap(app.navigationBars["Daily country quiz"].buttons["Close"])
        XCTAssertTrue(app.buttons["dailyQuiz"].waitForExistence(timeout: 5))
    }

    @MainActor func testInvitationAllowsDecliningProfileWithoutLosingPrivateAccess() {
        let app = launch("signup", extra: ["-worldniche-test-invite", "-UIPreferredContentSizeCategoryName",
                                          "UICTContentSizeCategoryAccessibilityXXXL"])
        let disclosure = app.staticTexts["invitationSharingDisclosure"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 10))
        XCTAssertTrue(disclosure.label.contains("Passport"))
        let finish = app.buttons["finishProfileForInvitation"]
        reveal(finish, in: app)
        capture("Invitation at the largest text size", app)
        tap(finish)
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["accountApple"].exists)
        tap(app.navigationBars["Your profile"].buttons["Not now"])
        tap(app.navigationBars["Friend invitation"].buttons["Close"])
        assertPassport(0, in: app)
    }

    @MainActor func testPassportEventWaitsForSignInAndGuestDecision() {
        let app = launch("gate-guest", extra: ["-worldniche-intro-fixture", "upgrade"])
        assertLocked(app)
        XCUIDevice.shared.system.open(URL(string: "worldniche-event://passport")!)
        assertLocked(app)
        signIn(app)
        XCTAssertTrue(app.buttons["guestImport"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["passportLogVisit"].exists)
        tap(app.buttons["guestImportLater"])
        XCTAssertTrue(app.buttons["passportLogVisit"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
        app.terminate()

        let next = launch("gate-resume", extra: ["-worldniche-intro-fixture", "upgrade-resume"])
        XCTAssertTrue(next.staticTexts["upgradeTitle"].waitForExistence(timeout: 12))
    }

    @MainActor func testImportPrivateGuestVisitsIntoPassport() {
        let app = launch("gate-guest")
        assertLocked(app)
        signIn(app)
        let add = app.buttons["guestImport"]
        XCTAssertTrue(add.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(app.buttons["guestImportLater"].exists)
        capture("Choose whether to import this device’s journal", app)
        add.tap()
        let confirm = app.alerts.buttons["Import journal"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        let disclosure = app.alerts.staticTexts.matching(NSPredicate(
            format: "label CONTAINS %@", "Connected friends see imported country stamps after sync."
        ))
        XCTAssertTrue(disclosure.firstMatch.exists)
        confirm.tap()
        assertPassport(7, in: app)
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "6")
        XCTAssertTrue(app.buttons["passportFindVisits"].exists)
        capture("Imported visits and Passport Photos shortcut", app)
    }

    @MainActor func testDeferImportThenResumeFromSettings() {
        let app = launch("gate-guest")
        signIn(app)
        tap(app.buttons["guestImportLater"])
        assertPassport(0, in: app)
        requestImportFromSettings(app)
        // An interruption before confirmation must leave both workspaces unchanged.
        app.terminate()

        let retry = launch("gate-resume")
        assertPassport(0, in: retry)
        requestImportFromSettings(retry)
        tap(retry.alerts.buttons["Import journal"])
        tap(retry.navigationBars["Settings"].buttons["Done"])
        assertPassport(7, in: retry)
        retry.terminate()

        let reopened = launch("gate-resume")
        assertPassport(7, in: reopened)
        XCTAssertFalse(reopened.buttons["guestImport"].exists)
        openSettings(reopened)
        let backup = reopened.buttons["guestImportBackup"]
        reveal(backup, in: reopened)
        XCTAssertFalse(reopened.buttons["guestImportSettings"].exists)
        backup.tap()
        XCTAssertTrue(reopened.staticTexts["1. Japan"].waitForExistence(timeout: 6))
        capture("Original journal", reopened)
    }

    @MainActor func testSignOutAndDifferentAccountHideOwnerData() {
        let app = launch("gate-guest")
        signIn(app)
        tap(app.buttons["guestImport"])
        tap(app.alerts.buttons["Import journal"])
        assertPassport(7, in: app)
        openSettings(app)
        tap(app.buttons["signOut"])
        assertLocked(app)
        signIn(app)
        assertPassport(7, in: app)
        openSettings(app)
        tap(app.buttons["signOut"])
        assertLocked(app)
        app.terminate()

        let other = launch("gate-other")
        assertPassport(0, in: other)
        tap(other.buttons["Journal"].firstMatch)
        XCTAssertTrue(other.descendants(matching: .any)["emptyTravelJournal"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(other.buttons["hang_JP"].exists)
        tap(other.buttons["Explore"].firstMatch)
        tap(other.buttons["openSaved"])
        XCTAssertTrue(other.buttons["closeLibrary"].waitForExistence(timeout: 5))
        XCTAssertFalse(other.buttons["journalNote_MA"].exists)
        tap(other.buttons["closeLibrary"])
        openSettings(other)
        reveal(other.buttons["exportMyData"], in: other)
        XCTAssertFalse(other.buttons["guestImportBackup"].exists)
        XCTAssertFalse(other.buttons["guestImportSettings"].exists)
        other.terminate()

        let original = launch("gate-resume")
        assertPassport(7, in: original)
        tap(original.buttons["Explore"].firstMatch)
        tap(original.buttons["openSaved"])
        XCTAssertTrue(original.buttons["journalNote_MA"].waitForExistence(timeout: 5))
    }

    @MainActor func testOfflineReturnKeepsPrivateEdits() {
        let app = launch("gate-offline")
        assertPassport(7, in: app)
        tap(app.buttons["Explore"].firstMatch)
        tap(app.buttons["openSaved"])
        tap(app.buttons["journalNote_MA"])
        let editor = app.textViews["journalNoteEditor"]
        tap(editor)
        // The sheet can finish layout with the editor hittable but unfocused.
        // Tap near the first line if the initial tap did not place the caret.
        let focused = app.textViews.matching(identifier: "journalNoteEditor")
            .matching(NSPredicate(format: "hasKeyboardFocus == YES")).firstMatch
        if !focused.waitForExistence(timeout: 4) {
            editor.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.1)).tap()
            XCTAssertTrue(focused.waitForExistence(timeout: 10))
        }
        let note = "Keep for the trip."
        editor.typeText(note)
        app.journalSaveButton(country: "Morocco", draft: note).tap()
        XCTAssertTrue(app.staticTexts[note].waitForExistence(timeout: 5))
        app.terminate()

        let restored = launch("gate-resume")
        tap(restored.buttons["openSaved"])
        XCTAssertTrue(restored.staticTexts[note].waitForExistence(timeout: 6))
    }

    @MainActor func testSyntheticDeletionRequiresConfirmationThenLocks() {
        let app = launch("gate")
        signIn(app)
        openSettings(app)
        let delete = app.buttons["deleteAccountAndData"]
        reveal(delete, in: app)
        delete.tap()
        // Some system confirmation sheets expose only the action label.
        let confirm = app.buttons.matching(NSPredicate(format:
            "identifier == 'confirmDeleteAccount' OR (label == 'Delete account and all data' AND identifier != 'deleteAccountAndData')"
        )).firstMatch
        tap(confirm)
        assertLocked(app)
        XCTAssertTrue(app.buttons["accountApple"].wait(for: \.isHittable, toEqual: true, timeout: 5))
        capture("Deletion returns to sign-in", app)
    }

    @MainActor func testAccountControlsAvailableBeforeProfileSetup() {
        let app = launch("signup")
        tap(app.buttons["Profile"].firstMatch)
        tap(app.buttons["setupSettings"])
        XCTAssertTrue(app.buttons["signOut"].waitForExistence(timeout: 6))
        reveal(app.buttons["profilePrivacyDetails"], in: app)
        // The next row may not be populated in a short landscape sheet.
        let policy = app.descendants(matching: .any)["Privacy policy"].firstMatch
        for _ in 0..<3 where !policy.exists || !policy.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(policy.exists && policy.isHittable && policy.isEnabled)
        reveal(app.buttons["deleteAccountAndData"], in: app)
        XCTAssertTrue(app.buttons["deleteAccountAndData"].isEnabled)
        tap(app.navigationBars["Settings"].buttons["Done"])
        XCTAssertTrue(app.textFields["profileNameField"].waitForExistence(timeout: 6))
        assertPassport(0, in: app)
    }

    @MainActor private func launch(_ mode: String, extra: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-social-fixture", mode, "-worldniche-reading-fixture", "ready"] + extra
        if !extra.contains("-worldniche-intro-fixture") { app.launchArguments.append("-worldniche-skip-intro") }
        app.launch()
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo display.")
        }
        return app
    }

    @MainActor private func assertLocked(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["accountApple"].waitForExistence(timeout: 12))
        let forbidden = ["introSkip", "journalPacked", "introContinueExploring", "landingCountry",
                         "openSaved", "profileSettings", "guestImport", "journalNote_MA", "editVisit_JP", "hang_JP",
                         "passportVisits", "quizQuestion", "saveVisit", "profileName", "invitationError",
                         "signOut", "connectAppleIdentity", "clearLocalData", "deleteAccountAndData", "exportMyData"]
        let controls = app.descendants(matching: .any).matching(NSPredicate(format: "identifier IN %@", forbidden))
        XCTAssertEqual(controls.count, 0)
        // UIKit can keep the sheet's navigation bar until its dismissal animation ends.
        XCTAssertTrue(app.navigationBars["Settings"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.navigationBars["Friend invitation"].exists)
        XCTAssertFalse(app.buttons["Journal"].firstMatch.exists)
        XCTAssertFalse(app.staticTexts["Kyoto"].firstMatch.exists)
        XCTAssertFalse(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch.exists)
    }

    @MainActor private func assertLegalLinks(_ app: XCUIApplication) {
        for id in ["accountPrivacy", "accountAppLicense", "accountSupport", "accountCommunity"] {
            let link = app.descendants(matching: .any)[id].firstMatch
            reveal(link, in: app)
            XCTAssertTrue(link.isEnabled)
            XCTAssertFalse(link.label.isEmpty)
        }
    }

    @MainActor private func signIn(_ app: XCUIApplication) {
        let simulated = app.buttons.matching(NSPredicate(format: "identifier == 'accountApple' AND value == 'simulated'")).firstMatch
        guard simulated.waitForExistence(timeout: 10) else {
            XCTFail("Synthetic sign-in fixture missing. Refusing to tap native Apple authorization.")
            return
        }
        tap(simulated)
    }

    @MainActor private func assertPassport(_ count: Int, in app: XCUIApplication) {
        tap(app.buttons["Passport"].firstMatch)
        let visits = app.staticTexts["passportVisits"]
        XCTAssertTrue(visits.waitForExistence(timeout: 8))
        XCTAssertEqual(visits.label, String(count))
    }

    @MainActor private func openSettings(_ app: XCUIApplication) {
        tap(app.buttons["Profile"].firstMatch)
        tap(app.buttons["profileSettings"])
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 6))
    }

    @MainActor private func requestImportFromSettings(_ app: XCUIApplication) {
        openSettings(app)
        let restore = app.buttons["guestImportSettings"]
        reveal(restore, in: app)
        restore.tap()
        let add = app.buttons["guestImport"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        reveal(add, in: app)
        add.tap()
        XCTAssertTrue(app.alerts.buttons["Import journal"].waitForExistence(timeout: 6))
    }

    @MainActor private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 where !element.isHittable {
            // On Duo the app frame is in fixed portrait coordinates. Drag in
            // the active scroll view so landscape gestures reach the right pane.
            let scroll = app.scrollViews.allElementsBoundByIndex.first { $0.isHittable }
                ?? app.collectionViews.allElementsBoundByIndex.first { $0.isHittable }
                ?? app
            let start = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
            let end = scroll.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.30))
            start.press(forDuration: 0.08, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.1)
        }
        XCTAssertTrue(element.isHittable)
        // Each frame read resolves the query again, including the containing window on Duo.
        let frame = element.frame
        let bounds = app.windows.containing(.any, identifier: element.identifier).firstMatch.frame
        XCTAssertFalse(bounds.isEmpty, "Expected a containing window")
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThanOrEqual(frame.minX, bounds.minX)
        XCTAssertLessThanOrEqual(frame.maxX, bounds.maxX)
    }

    @MainActor private func tap(_ element: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.wait(for: \.isHittable, toEqual: true, timeout: 10), file: file, line: line)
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
