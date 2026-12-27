import XCTest
import UserNotifications

final class QuizReminderUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testPreviouslyDisabledQuizReminderStaysOff() {
        let app = XCUIApplication()
        launchReminderFixture(app, choice: "off")
        openCompletedStreak(app, expectsOffer: false)
        app.buttons["Done"].tap()
        XCTAssertEqual(openReminderSettings(app).value as? String, "0")
    }

    @MainActor
    func testFirstLaunchQuizReminderPermission() throws {
        // XCTest cannot reset notification authorization. The release check selects a fresh simulator.
        let response = ProcessInfo.processInfo.environment["WORLDNICHE_REMINDER_PERMISSION"]
        try XCTSkipUnless(response == "allow" || response == "deny", "Select allow or deny on a fresh simulator.")
        // A booted simulator can run apps before SpringBoard finishes loading notification providers.
        // Read the test runner's settings so WorldNiche still starts with untouched permission state.
        let notificationService = expectation(description: "The simulator notification service responds")
        DispatchQueue.global(qos: .userInitiated).async {
            UNUserNotificationCenter.current().getNotificationSettings { _ in notificationService.fulfill() }
        }
        // A cold hosted phone took 11 minutes, previously overlapped with other tests.
        guard XCTWaiter.wait(for: [notificationService], timeout: 12 * 60) == .completed else {
            XCTFail("The simulator notification service did not initialize before the permission test.")
            return
        }
        let app = XCUIApplication()
        let offer = app.staticTexts["Daily quiz reminder?"]
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let permission = springboard.alerts.firstMatch

        // First use remains fully interactive. Complete a real quiz once and
        // return from its answer before any in-app suggestion appears.
        launchReminderFixture(app, choice: "fresh", completed: false)
        let quiz = app.buttons["dailyQuiz"]
        XCTAssertTrue(quiz.waitForExistence(timeout: 12))
        XCTAssertFalse(offer.exists)
        XCTAssertFalse(permission.exists)
        quiz.tap()
        app.buttons["quizChoice-AT"].tap()
        XCTAssertTrue(app.buttons["quizExploreCountry"].waitForExistence(timeout: 10))
        XCTAssertFalse(offer.exists)
        XCTAssertFalse(permission.exists)
        app.buttons["quizExploreCountry"].tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 12))
        XCTAssertFalse(offer.exists)
        XCTAssertFalse(permission.exists)
        app.buttons["Close"].tap()
        XCTAssertTrue(offer.waitForExistence(timeout: 12))
        XCTAssertFalse(permission.exists)
        app.buttons["Not now"].tap()
        XCTAssertFalse(offer.exists)
        app.terminate()
        launchReminderFixture(app, choice: "resume")
        openCompletedStreak(app, expectsOffer: false)
        XCTAssertFalse(permission.exists)

        app.terminate()
        launchReminderFixture(app, choice: "fresh")
        openCompletedStreak(app, expectsOffer: true)
        XCTAssertTrue(app.buttons["No thanks"].isHittable)
        app.buttons["No thanks"].tap()
        XCTAssertFalse(offer.exists)
        app.buttons["Done"].tap()
        XCTAssertEqual(openReminderSettings(app).value as? String, "0")
        XCTAssertFalse(permission.exists)
        app.terminate()
        launchReminderFixture(app, choice: "resume")
        openCompletedStreak(app, expectsOffer: false)
        app.buttons["Done"].tap()
        XCTAssertEqual(openReminderSettings(app).value as? String, "0")

        app.terminate()
        launchReminderFixture(app, choice: "fresh")
        openCompletedStreak(app, expectsOffer: true)
        XCTAssertFalse(permission.exists)
        XCTAssertTrue(app.buttons["Remind me"].isHittable)
        app.buttons["Remind me"].tap()
        XCTAssertTrue(permission.waitForExistence(timeout: 12), "Expected iOS to request notification permission.")
        XCTAssertTrue(permission.staticTexts.containing(NSPredicate(format: "label CONTAINS[c] 'notifications'")).firstMatch.exists)
        let allow = response == "allow"
        let answer = allow ? permission.buttons["Allow"] : permission.buttons.matching(NSPredicate(format: "label BEGINSWITH[c] 'Don'")).firstMatch
        XCTAssertTrue(answer.isHittable)
        answer.tap()
        app.buttons["Done"].tap()
        let reminder = openReminderSettings(app)
        XCTAssertEqual(reminder.value as? String, allow ? "1" : "0")
        XCTAssertEqual(app.buttons["Open notification settings"].exists, !allow)

        app.terminate()
        launchReminderFixture(app, choice: "resume")
        let saved = openReminderSettings(app)
        XCTAssertEqual(saved.value as? String, allow ? "1" : "0")
        if allow {
            let control = saved.switches.firstMatch
            XCTAssertTrue(control.isHittable)
            control.tap()
            let turnedOff = expectation(for: NSPredicate(format: "value == %@", "0"), evaluatedWith: saved)
            wait(for: [turnedOff], timeout: 5)
            app.terminate()
            launchReminderFixture(app, choice: "resume")
            XCTAssertEqual(openReminderSettings(app).value as? String, "0")
        }
    }

    @MainActor
    private func launchReminderFixture(_ app: XCUIApplication, choice: String, completed: Bool = true) {
        app.launchEnvironment["OS_ACTIVITY_DT_MODE"] = "NO"
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "quiz",
                               "-worldniche-reading-fixture", "unavailable", "-worldniche-reminder-fixture", choice]
        if completed { app.launchArguments.append("-worldniche-completed-quiz") }
        app.launch()
    }

    @MainActor
    private func openCompletedStreak(_ app: XCUIApplication, expectsOffer: Bool) {
        let streak = app.buttons.matching(NSPredicate(format: "identifier == 'quizStreak' AND label == '2-day streak'")).firstMatch
        XCTAssertTrue(streak.waitForExistence(timeout: 12))
        let offer = app.staticTexts["Daily quiz reminder?"]
        XCTAssertFalse(offer.exists)
        streak.tap()
        XCTAssertTrue(app.staticTexts["Friends leaderboard"].waitForExistence(timeout: 8))
        if expectsOffer {
            XCTAssertTrue(offer.waitForExistence(timeout: 12))
        } else {
            XCTAssertFalse(offer.waitForExistence(timeout: 1))
        }
    }

    @MainActor
    private func openReminderSettings(_ app: XCUIApplication) -> XCUIElement {
        let profile = app.buttons.matching(NSPredicate(format: "label == %@", "Profile")).firstMatch
        XCTAssertTrue(profile.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Daily quiz reminder?"].exists)
        profile.tap()
        let settings = app.buttons["profileSettings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let reminder = app.switches["quizReminderToggle"]
        XCTAssertTrue(reminder.waitForExistence(timeout: 8))
        XCTAssertEqual(reminder.label, "Daily quiz reminder")
        return reminder
    }

}

final class DailyQuizUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    // Allow review recordings to show each screen after its transition finishes.
    @MainActor private func holdForRecording() async throws {
        if ProcessInfo.processInfo.environment["WORLDNICHE_RECORD_QUIZ"] == "1" {
            try await Task.sleep(for: .seconds(2))
        }
    }

    @MainActor
    func testDailyQuizRevealAndFriendsStreak() async throws {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "quiz",
                               "-worldniche-reading-fixture", "unavailable"]
        app.launch()
        let play = app.buttons["dailyQuiz"]
        XCTAssertTrue(play.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(app.frame.width, 600, "Run the Duo proof on its unfolded inner display.")
        }
        try await holdForRecording()
        play.tap()
        XCTAssertEqual(app.staticTexts["quizQuestion"].label, "Which country has Vienna as its capital?")
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'quizChoice-'")).count, 4)
        try await holdForRecording()
        app.buttons["quizChoice-AT"].tap()
        let explore = app.buttons["quizExploreCountry"]
        XCTAssertTrue(explore.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(explore.label.contains("Austria"))
        XCTAssertTrue(app.buttons["quizBackToExplore"].isHittable)
        XCTAssertFalse(app.buttons["quizChoice-AT"].exists)
        XCTAssertEqual(app.staticTexts["quizResultTitle"].label, "Correct. You got it!")
        // Wait beyond the previous automatic hand-off to the country sheet.
        XCTAssertFalse(app.staticTexts["countryTitle"].waitForExistence(timeout: 3))
        XCTAssertTrue(explore.isHittable)
        try await holdForRecording()
        explore.tap()
        let title = app.staticTexts["countryTitle"]
        XCTAssertTrue(title.waitForExistence(timeout: 12))
        XCTAssertEqual(title.label, "Austria")
        try await holdForRecording()
        app.buttons["Close"].tap()
        XCTAssertFalse(play.exists)
        XCTAssertTrue(app.buttons["landingCountry"].label.contains("Austria"))
        try await holdForRecording()
        let streak = app.buttons["quizStreak"]
        XCTAssertEqual(streak.label, "2-day streak")
        streak.tap()
        XCTAssertTrue(app.staticTexts["Friends leaderboard"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.staticTexts["Jun"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["2 / 7"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["Wednesday, completed"].firstMatch.exists)
        try await holdForRecording()
        app.buttons["Done"].tap()
        XCTAssertTrue(streak.waitForExistence(timeout: 6))
        XCTAssertFalse(play.exists)
    }

    @MainActor
    func testWrongGuessStillEarnsStreak() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "quiz",
                               "-worldniche-reading-fixture", "unavailable"]
        app.launch()
        app.buttons["dailyQuiz"].tap()
        app.buttons["quizChoice-HU"].tap()
        let back = app.buttons["quizBackToExplore"]
        XCTAssertTrue(back.wait(for: \.isHittable, toEqual: true, timeout: 10))
        XCTAssertTrue(app.buttons["quizExploreCountry"].label.contains("Austria"))
        XCTAssertEqual(app.staticTexts["quizExplanation"].label, "Vienna is the capital of Austria. Your guess was Hungary.")
        XCTAssertFalse(app.buttons["quizChoice-HU"].exists)
        back.tap()
        XCTAssertTrue(app.buttons["quizStreak"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.staticTexts["countryTitle"].exists)
        XCTAssertTrue(app.buttons["landingCountry"].label.contains("Morocco"))
        XCTAssertEqual(app.buttons["quizStreak"].label, "2-day streak")
        XCTAssertFalse(app.buttons["dailyQuiz"].exists)

        // Opening the completed ticket must show the answer without another guess.
        app.buttons["quizResult"].tap()
        let explore = app.buttons["quizExploreCountry"]
        XCTAssertTrue(explore.wait(for: \.isHittable, toEqual: true, timeout: 6))
        XCTAssertFalse(app.buttons["quizChoice-AT"].exists)
        XCTAssertTrue(app.staticTexts["quizExplanation"].label.contains("Your guess was Hungary."))
        explore.tap()
        XCTAssertTrue(app.staticTexts["countryTitle"].waitForExistence(timeout: 12))
        XCTAssertEqual(app.staticTexts["countryTitle"].label, "Austria")
        app.buttons["Close"].tap()
        XCTAssertEqual(app.buttons["quizStreak"].label, "2-day streak")
    }

    @MainActor
    func testQuizTicketAndResultWithLargeText() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-social-fixture", "quiz",
                               "-worldniche-reading-fixture", "unavailable",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        app.launch()
        let ticket = app.buttons["dailyQuiz"]
        XCTAssertTrue(ticket.waitForExistence(timeout: 12))
        if !ticket.isHittable {
            // Drag from the heading, outside the globe's pan recognizer.
            app.buttons["landingCountry"].swipeUp()
        }
        XCTAssertTrue(ticket.isHittable)
        ticket.tap()
        let answer = app.buttons["quizChoice-AT"]
        XCTAssertTrue(answer.waitForExistence(timeout: 6))
        for _ in 0..<4 where !answer.isHittable { app.swipeUp() }
        XCTAssertTrue(answer.isHittable)
        answer.tap()
        let back = app.buttons["quizBackToExplore"]
        XCTAssertTrue(back.waitForExistence(timeout: 8))
        for _ in 0..<4 where !back.isHittable { app.swipeUp() }
        XCTAssertTrue(back.isHittable)
        back.tap()
        XCTAssertTrue(app.buttons["quizResult"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["quizStreak"].label, "2-day streak")
    }
}
