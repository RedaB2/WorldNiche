import XCTest

final class RankingSyncUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func ranking(_ mode: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               "-worldniche-social-fixture", mode]
        app.launch()
        let journal = app.buttons["Journal"].firstMatch
        XCTAssertTrue(journal.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo display")
        }
        journal.tap()
        app.buttons["Rank countries"].tap()
        return app
    }

    @MainActor private func expectState(_ text: String, in app: XCUIApplication, timeout: TimeInterval = 8) {
        let status = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == 'visitSyncState' AND label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: timeout), "Expected \(text)")
    }

    @MainActor private func expectIdle(_ app: XCUIApplication, timeout: TimeInterval = 8) {
        let progress = app.descendants(matching: .any)["visitSyncState"].firstMatch
        XCTAssertTrue(progress.waitForNonExistence(timeout: timeout))
        XCTAssertFalse(app.staticTexts["Synced privately"].exists)
        XCTAssertFalse(app.buttons["refreshTravel"].exists)
        XCTAssertFalse(app.staticTexts["Couldn’t check for updates. Try again when connected."].exists)
        XCTAssertFalse(app.staticTexts["Your changes are saved on this device. Try syncing again when connected."].exists)
    }

    @MainActor private func expectOrder(_ countries: [String], in app: XCUIApplication) {
        for (index, id) in countries.enumerated() {
            let rank = app.descendants(matching: .any)["rank_\(index + 1)_\(id)"].firstMatch
            XCTAssertTrue(rank.waitForExistence(timeout: 5), "Expected \(id) at position \(index + 1)")
        }
    }

    @MainActor private func capture(_ title: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = title
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testPrivateRankingSurvivesSyncAndRelaunch() {
        let first = ranking("ranking")
        expectIdle(first)
        expectOrder(["JP", "FR"], in: first)
        first.buttons["rankOptions_FR"].tap()
        first.buttons["Move to first"].tap()
        expectOrder(["FR", "JP"], in: first)
        first.buttons["rankCountry_MA"].tap()
        let edited = ["FR", "JP", "MA"]
        expectOrder(edited, in: first)
        expectIdle(first)
        capture("Edited and synced privately", first)
        first.terminate()

        // The first profile and journal replies are both delayed. The saved
        // order must be visible while the device is still checking for changes.
        let cached = ranking("ranking-cache")
        expectOrder(edited, in: cached)
        expectState("Checking for updates", in: cached, timeout: 2)
        capture("Cached order while checking for updates", cached)
        expectIdle(cached, timeout: 16)
        expectOrder(edited, in: cached)
        cached.terminate()

        // A new local directory has no ranking or visits to fall back on.
        let restored = ranking("ranking-restore")
        expectIdle(restored)
        expectOrder(edited, in: restored)
        restored.descendants(matching: .any)["rankingList"].firstMatch.swipeDown()
        expectIdle(restored)
        expectOrder(edited, in: restored)
        capture("Same account restored on a clean workspace", restored)
    }
}
