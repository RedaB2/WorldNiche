import XCTest

/// Finds and moves stamps on the Journal strings.
@MainActor
enum Stamps {
    static func stamp(_ country: String, in app: XCUIApplication) -> XCUIElement { app.buttons["hang_" + country].firstMatch }

    static func open(_ country: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let stamp = stamp(country, in: app)
        XCTAssertTrue(stamp.waitForExistence(timeout: 8), "Expected a stamp for \(country)", file: file, line: line)
        for _ in 0..<6 where !stamp.isHittable { app.scrollViews["journalStrings"].firstMatch.swipeUp() }
        stamp.tap()
        XCTAssertTrue(app.staticTexts["countryPageName"].waitForExistence(timeout: 6), file: file, line: line)
    }

    /// On an unfolded phone the page stays beside the strings.
    static func close(_ app: XCUIApplication) {
        let close = app.buttons["closeCountryPage"]
        if close.exists {
            close.tap()
            XCTAssertTrue(close.waitForNonExistence(timeout: 6))
        }
    }

    static func rate(_ stars: Int, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        let control = app.descendants(matching: .any)["countryStars"].firstMatch
        XCTAssertTrue(control.waitForExistence(timeout: 6), file: file, line: line)
        control.coordinate(withNormalizedOffset: CGVector(dx: (Double(stars) - 0.5) / 5, dy: 0.5)).tap()
    }

    static func hold(_ country: String, to end: XCUICoordinate, for pause: TimeInterval = 0.4, in app: XCUIApplication,
                     file: StaticString = #filePath, line: UInt = #line) {
        let stamp = stamp(country, in: app)
        XCTAssertTrue(stamp.wait(for: \.isHittable, toEqual: true, timeout: 8), file: file, line: line)
        stamp.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4))
            .press(forDuration: 0.6, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: pause)
        // Says why a stamp went back, before the message is gone.
        let notice = app.descendants(matching: .any)["journalNotice"].firstMatch
        if notice.exists { XCTContext.runActivity(named: "Journal said: \(notice.label)") { _ in } }
    }

    /// Lands just before another stamp on its string.
    static func hold(_ country: String, before other: String, in app: XCUIApplication,
                     file: StaticString = #filePath, line: UInt = #line) {
        let target = stamp(other, in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.4))
        hold(country, to: target, in: app, file: file, line: line)
    }

    static func expect(_ country: String, _ text: String, in app: XCUIApplication, timeout: TimeInterval = 6,
                       file: StaticString = #filePath, line: UInt = #line) {
        let match = app.buttons.matching(NSPredicate(format: "identifier == %@ AND value CONTAINS %@", "hang_" + country, text)).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout),
                      "Expected \(text) for \(country), found \(stamp(country, in: app).value ?? "nothing")", file: file, line: line)
    }

    /// Checks "Your number 1", "Your number 2" and so on.
    static func expectOrder(_ countries: [String], in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        for (index, id) in countries.enumerated() { expect(id, "Your number \(index + 1),", in: app, file: file, line: line) }
    }
}

final class JournalLineUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func launch(_ mode: String = "travel", library: String? = nil, large: Bool = false,
                                   reduceMotion: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready", "-worldniche-journal-fixture", mode]
        if let library { app.launchArguments += ["-worldniche-photo-library", library] }
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"] }
        if reduceMotion { app.launchArguments += ["-UIAccessibilityReduceMotionEnabled", "YES"] }
        app.launch()
        let journal = app.buttons["Journal"].firstMatch
        XCTAssertTrue(journal.waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600, "Use the unfolded Duo display")
        }
        journal.tap()
        return app
    }

    @MainActor private func capture(_ title: String, _ app: XCUIApplication) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = title
        image.lifetime = .keepAlways
        add(image)
    }

    @MainActor private func value(_ country: String, _ app: XCUIApplication) -> String {
        Stamps.stamp(country, in: app).value as? String ?? ""
    }

    @MainActor func testTapStarsMovesTheStampAndTappingAgainClears() {
        let app = launch()
        Stamps.expectOrder(["JP", "MA", "BR"], in: app)
        XCTAssertFalse(app.staticTexts["level_3"].exists)
        capture("Journal strings", app)
        Stamps.open("BR", in: app)
        XCTAssertEqual(app.staticTexts["countryPageName"].label, "Brazil")
        XCTAssertEqual(app.staticTexts["countryRank"].label, "Your no. 3")
        XCTAssertTrue(app.staticTexts["countryAverage"].label.contains("4.6"))
        XCTAssertTrue(app.staticTexts["starsNote"].exists)
        Stamps.rate(3, in: app)
        Stamps.expect("BR", "3 stars", in: app)
        Stamps.rate(5, in: app)
        Stamps.expect("BR", "5 stars", in: app)
        capture("Rated from the country page", app)
        Stamps.rate(5, in: app)
        Stamps.expect("BR", "Not rated yet", in: app)
        XCTAssertFalse(app.staticTexts["countryRank"].exists)
        Stamps.rate(4, in: app)
        XCTAssertTrue(app.staticTexts["countryRank"].wait(for: \.label, toEqual: "Your no. 3", timeout: 5))
        Stamps.close(app)
        Stamps.expectOrder(["JP", "MA", "BR"], in: app)
        app.terminate()
        Stamps.expect("BR", "4 stars", in: launch("resume"))
    }

    @MainActor func testDragToAnotherLevel() {
        let app = launch()
        Stamps.expect("JP", "5 stars", in: app)
        Stamps.hold("JP", before: "BR", in: app)
        Stamps.expect("JP", "4 stars", in: app)
        Stamps.expectOrder(["MA", "JP", "BR"], in: app)
        capture("Moved to four stars", app)
        // The drag did not count as a tap.
        XCTAssertFalse(app.buttons["closeCountryPage"].exists)
        app.terminate()
        Stamps.expectOrder(["MA", "JP", "BR"], in: launch("resume"))
    }

    @MainActor func testDragToReorderWithinALevel() {
        let app = launch()
        Stamps.expectOrder(["JP", "MA", "BR"], in: app)
        Stamps.hold("MA", before: "JP", in: app)
        Stamps.expectOrder(["MA", "JP", "BR"], in: app)
        Stamps.expect("MA", "5 stars", in: app)
        XCTAssertFalse(app.buttons["closeCountryPage"].exists)
    }

    @MainActor func testDragToNotRatedAndBackUp() {
        let app = launch()
        let window = app.windows.firstMatch
        let stamp = Stamps.stamp("BR", in: app)
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        // Holding near an edge scrolls the rest of the page past.
        let x = stamp.frame.midX
        let bottom = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: window.frame.height - 110))
        Stamps.hold("BR", to: bottom, for: 2, in: app)
        Stamps.expect("BR", "Not rated yet", in: app)
        XCTAssertFalse(app.staticTexts["level_4"].exists)
        capture("Loose under Not rated yet", app)
        for _ in 0..<3 where !stamp.isHittable { app.scrollViews["journalStrings"].firstMatch.swipeUp() }
        let top = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: x, dy: 105))
        Stamps.hold("BR", to: top, for: 2, in: app)
        Stamps.expect("BR", "5 stars", in: app)
    }

    @MainActor func testScrollingNeverLiftsAStamp() {
        let app = launch("journal-60")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hang_' AND value CONTAINS 'Your number 1,'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 12))
        let id = String(first.identifier.dropFirst(5)), before = value(id, app)
        let strings = app.scrollViews["journalStrings"].firstMatch
        first.swipeUp()
        strings.swipeUp()
        strings.swipeUp()
        XCTAssertFalse(app.buttons["closeCountryPage"].exists)
        for _ in 0..<8 where !first.isHittable { strings.swipeDown(velocity: .fast) }
        XCTAssertTrue(first.isHittable)
        XCTAssertEqual(value(id, app), before)
    }

    @MainActor func testBusyJournalMovesAStampFarAway() {
        let app = launch("journal-195")
        let first = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'hang_' AND value CONTAINS 'Your number 1,'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        let id = String(first.identifier.dropFirst(5))
        capture("195 countries", app)
        let window = app.windows.firstMatch
        let bottom = window.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: first.frame.midX, dy: window.frame.height - 110))
        Stamps.hold(id, to: bottom, for: 5, in: app)
        XCTAssertFalse(value(id, app).contains("Your number 1,"))
        XCTAssertFalse(app.buttons["closeCountryPage"].exists)
        capture("Carried down a long journal", app)
    }

    @MainActor func testEmptyJournalOpensPassportToLog() {
        let app = launch("reset")
        XCTAssertTrue(app.descendants(matching: .any)["emptyTravelJournal"].firstMatch.waitForExistence(timeout: 6))
        capture("Empty Journal", app)
        app.buttons["journalFirstVisit"].tap()
        XCTAssertTrue(app.buttons["passportLogVisit"].waitForExistence(timeout: 6))
    }

    @MainActor func testAddPhotosToAVisitAndRemoveOne() {
        let app = launch(library: "full")
        Stamps.open("US", in: app)
        XCTAssertFalse(app.descendants(matching: .any)["visitPhoto_0"].firstMatch.exists)
        app.buttons["addCountryPhotos"].tap()
        let add = app.buttons["confirmPhotos"]
        XCTAssertTrue(add.waitForExistence(timeout: 6))
        XCTAssertFalse(add.isEnabled)
        // Photos from the year of the visit come before everything else.
        XCTAssertTrue(app.buttons["photo_trip_0"].waitForExistence(timeout: 6))
        for index in [0, 2, 4] { app.buttons["photo_trip_\(index)"].tap() }
        XCTAssertEqual(app.buttons["photo_trip_4"].value as? String, "Selected, number 3")
        app.buttons["photo_trip_2"].tap()
        XCTAssertEqual(app.buttons["photo_trip_4"].value as? String, "Selected, number 2")
        app.buttons["photo_trip_1"].tap()
        XCTAssertTrue(add.label.contains("Add 3 photos"))
        capture("Choosing photos", app)
        add.tap()
        XCTAssertTrue(app.buttons["visitPhoto_2"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["visitPhoto_3"].exists)
        capture("Photos on the country page", app)
        app.buttons["visitPhoto_0"].tap()
        XCTAssertTrue(app.buttons["removeVisitPhoto"].waitForExistence(timeout: 6))
        app.buttons["removeVisitPhoto"].tap()
        app.alerts.buttons["Remove photo"].tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["visitPhoto_2"].waitForNonExistence(timeout: 6))
        XCTAssertTrue(app.buttons["visitPhoto_1"].exists)
    }

    /// An imported visit keeps only its last day, or no day at all. Its photos still cover the trip.
    @MainActor func testPickerOffersTheWholeTrip() {
        let app = launch("trips", library: "trips")
        // The UK visit has no date. Two weeks of photos show when it was.
        Stamps.open("GB", in: app)
        app.buttons["addCountryPhotos"].tap()
        let first = app.buttons["photo_trip_0"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["May be from this trip"].exists)
        XCTAssertTrue(first.label.contains("August 1, 2025"), first.label)
        capture("Two weeks in the United Kingdom", app)
        app.buttons["closePhotoPicker"].tap()
        XCTAssertTrue(first.waitForNonExistence(timeout: 6))
        Stamps.close(app)

        // May 18 has two photos, and the trip began on May 5. The trip in 2024 stays out.
        Stamps.open("FR", in: app)
        app.buttons["addCountryPhotos"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["From this trip"].exists)
        XCTAssertTrue(first.label.contains("May 5, 2026"), first.label)
        capture("The whole trip to France", app)
        let last = app.buttons["photo_trip_118"]
        for _ in 0..<12 where !last.exists { app.scrollViews["photoGrid"].firstMatch.swipeUp() }
        XCTAssertTrue(last.waitForExistence(timeout: 6))
        XCTAssertTrue(last.label.contains("May 18, 2026"), last.label)
        XCTAssertFalse(app.buttons["photo_trip_119"].exists)
        // Clear of the button that floats over the grid.
        let bar = app.buttons["confirmPhotos"].frame.minY - 20
        for _ in 0..<5 where last.frame.maxY > bar { app.scrollViews["photoGrid"].firstMatch.swipeUp(velocity: .slow) }
        last.tap()
        capture("The last photo of the trip", app)
        XCTAssertEqual(last.value as? String, "Selected, number 1")
        app.buttons["confirmPhotos"].tap()
        XCTAssertTrue(app.buttons["visitPhoto_0"].waitForExistence(timeout: 10))
    }

    @MainActor func testPhotoAccessStatesAndRetry() {
        let denied = launch(library: "denied")
        Stamps.open("US", in: denied)
        denied.buttons["addCountryPhotos"].tap()
        XCTAssertTrue(denied.buttons["openPhotoSettings"].waitForExistence(timeout: 6))
        XCTAssertTrue(denied.buttons["systemPhotoPicker"].exists)
        XCTAssertFalse(denied.buttons["confirmPhotos"].exists)
        capture("Photos access is off", denied)
        denied.terminate()

        let limited = launch(library: "limited")
        Stamps.open("US", in: limited)
        limited.buttons["addCountryPhotos"].tap()
        XCTAssertTrue(limited.buttons["chooseMorePhotos"].waitForExistence(timeout: 6))
        XCTAssertTrue(limited.buttons["photo_all_0"].exists)
        capture("Only the photos you allowed", limited)
        limited.terminate()

        // One original can't be downloaded the first time.
        let cloud = launch(library: "cloud")
        Stamps.open("US", in: cloud)
        cloud.buttons["addCountryPhotos"].tap()
        XCTAssertTrue(cloud.buttons["photo_all_0"].waitForExistence(timeout: 6))
        for index in 0...2 { cloud.buttons["photo_all_\(index)"].firstMatch.tap() }
        cloud.buttons["confirmPhotos"].tap()
        XCTAssertTrue(cloud.staticTexts["photoPickerFailure"].waitForExistence(timeout: 20))
        capture("One photo still in iCloud", cloud)
        cloud.buttons["confirmPhotos"].tap()
        XCTAssertTrue(cloud.buttons["visitPhoto_2"].waitForExistence(timeout: 20))
        XCTAssertFalse(cloud.buttons["visitPhoto_3"].exists)
    }

    @MainActor func testLargeTextListKeepsEveryActionReachable() {
        let app = launch(large: true)
        Stamps.expectOrder(["JP", "MA", "BR"], in: app)
        capture("Journal at an accessibility size", app)
        app.buttons["reorder_JP"].tap()
        app.buttons["Move later"].tap()
        Stamps.expectOrder(["MA", "JP", "BR"], in: app)
        Stamps.open("JP", in: app)
        XCTAssertTrue(app.staticTexts["countryRank"].exists)
        capture("Country page at an accessibility size", app)
        Stamps.rate(4, in: app)
        Stamps.expect("JP", "4 stars", in: app)
    }

    @MainActor func testReducedMotionStillMovesStamps() {
        let app = launch(reduceMotion: true)
        Stamps.hold("MA", before: "JP", in: app)
        Stamps.expectOrder(["MA", "JP", "BR"], in: app)
    }

    @MainActor func testRatingWithoutTheAverageServiceStaysQuiet() {
        let app = launch("ratings-missing")
        XCTAssertTrue(app.buttons["Passport"].firstMatch.exists)
        app.buttons["Passport"].firstMatch.tap()
        app.buttons["passportLogVisit"].tap()
        app.buttons["pickVisitCountry"].tap()
        let search = app.searchFields.firstMatch
        search.tap()
        search.typeText("Tokyo")
        app.buttons["countryRow_JP"].tap()
        app.buttons["saveVisit"].tap()
        app.buttons["Journal"].firstMatch.tap()
        Stamps.open("JP", in: app)
        XCTAssertFalse(app.staticTexts["countryAverage"].exists)
        Stamps.rate(4, in: app)
        Stamps.expect("JP", "4 stars", in: app)
        XCTAssertFalse(app.staticTexts["starsProblem"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.staticTexts["countryAverage"].exists)
    }

    @MainActor func testHoldingStillChangesNothing() {
        let app = launch()
        // Brazil hangs alone on its string, Japan shares one and France is loose.
        for (country, stars) in [("BR", "4 stars"), ("JP", "5 stars"), ("FR", "Not rated yet")] {
            let stamp = Stamps.stamp(country, in: app)
            XCTAssertTrue(stamp.waitForExistence(timeout: 8))
            for _ in 0..<3 where !stamp.isHittable { app.scrollViews["journalStrings"].firstMatch.swipeUp() }
            stamp.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 1.2)
            Stamps.expect(country, stars, in: app)
        }
        Stamps.expectOrder(["JP", "MA", "BR"], in: app)
        // The only one-star stamp, on a page that opens four strings above it.
        Stamps.open("BR", in: app)
        Stamps.rate(1, in: app)
        Stamps.expect("BR", "1 star,", in: app)
        Stamps.close(app)
        Stamps.stamp("BR", in: app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).press(forDuration: 1.2)
        Stamps.expect("BR", "1 star,", in: app)
    }

    /// Beside the strings, the first page belongs to the favorite without a tap.
    @MainActor func testPageKeepsItsCountryWhenItsStarsDrop() throws {
        let app = launch()
        XCTAssertTrue(Stamps.stamp("JP", in: app).waitForExistence(timeout: 8))
        let name = app.staticTexts["countryPageName"]
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            // The inner display is a quarter turn from the device, so this is its wide side.
            let before = XCUIDevice.shared.orientation
            XCUIDevice.shared.orientation = .portraitUpsideDown
            addTeardownBlock { @MainActor in
                XCUIDevice.shared.orientation = before.isValidInterfaceOrientation ? before : .landscapeLeft
            }
            XCTAssertTrue(name.waitForExistence(timeout: 8), "Expected the unfolded Duo on its side")
        }
        guard name.exists || app.frame.width >= 700 else { throw XCTSkip("Only wide screens keep a page beside the strings") }
        XCTAssertTrue(name.waitForExistence(timeout: 6))
        XCTAssertEqual(name.label, "Japan")
        Stamps.rate(1, in: app)
        Stamps.expect("JP", "1 star,", in: app)
        XCTAssertEqual(name.label, "Japan")
        Stamps.rate(2, in: app)
        Stamps.expect("JP", "2 stars", in: app)
        Stamps.expect("MA", "5 stars", in: app)
    }

    @MainActor func testChangingTheCountryLeavesItsStarsAlone() {
        let app = launch()
        app.buttons["Passport"].firstMatch.tap()
        app.buttons["passportLogVisit"].tap()
        func choose(_ button: XCUIElement, _ name: String, _ id: String) {
            button.tap()
            let search = app.searchFields.firstMatch
            XCTAssertTrue(search.waitForExistence(timeout: 6))
            search.tap()
            search.typeText(name)
            app.buttons["countryRow_" + id].tap()
            XCTAssertTrue(app.buttons["Change"].waitForExistence(timeout: 6))
        }
        choose(app.buttons["pickVisitCountry"], "Japan", "JP")
        let stars = app.descendants(matching: .any)["countryStars"].firstMatch
        for _ in 0..<4 where !stars.isHittable { app.swipeUp() }
        XCTAssertEqual(stars.value as? String, "5 stars")
        // In a form the element is as wide as its row. The stars stay in the middle.
        stars.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: -102, dy: 0)).tap()
        let changed = expectation(for: NSPredicate(format: "value == %@", "1 star"), evaluatedWith: stars)
        wait(for: [changed], timeout: 4)
        for _ in 0..<4 where !app.buttons["Change"].isHittable { app.swipeDown() }
        choose(app.buttons["Change"], "Morocco", "MA")
        for _ in 0..<4 where !stars.isHittable { app.swipeUp() }
        XCTAssertEqual(stars.value as? String, "5 stars")
        app.buttons["saveVisit"].tap()
        app.buttons["Journal"].firstMatch.tap()
        Stamps.expect("JP", "5 stars", in: app)
        Stamps.expect("MA", "5 stars", in: app)
    }

    @MainActor func testStarsNoteLeavesAfterTheFirstRating() {
        let app = launch()
        Stamps.open("BR", in: app)
        XCTAssertTrue(app.staticTexts["starsNote"].exists)
        Stamps.rate(3, in: app)
        XCTAssertTrue(app.staticTexts["starsNote"].exists)
        Stamps.close(app)
        Stamps.open("JP", in: app)
        XCTAssertFalse(app.staticTexts["starsNote"].exists)
    }

    @MainActor func testPhotoDeletedWhileChoosing() {
        let app = launch(library: "removed")
        Stamps.open("US", in: app)
        app.buttons["addCountryPhotos"].tap()
        XCTAssertTrue(app.buttons["photo_all_0"].waitForExistence(timeout: 6))
        for index in 0...2 { app.buttons["photo_all_\(index)"].firstMatch.tap() }
        app.buttons["confirmPhotos"].tap()
        XCTAssertTrue(app.staticTexts["photoPickerGone"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["confirmPhotos"].label.contains("Add 2 photos"))
        app.buttons["confirmPhotos"].tap()
        XCTAssertTrue(app.buttons["visitPhoto_1"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["visitPhoto_2"].exists)
    }
}
