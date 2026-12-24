import XCTest

final class PhotoImportUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    private func launch(_ mode: String, large: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro",
                               "-worldniche-journal-fixture", "reading-reset",
                               "-worldniche-reading-fixture", "ready",
                               "-worldniche-photo-hints", mode]
        if large { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"] }
        app.launch()
        let passport = app.buttons["Passport"].firstMatch
        XCTAssertTrue(passport.wait(for: \.isHittable, toEqual: true, timeout: 16))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        passport.tap()
        let find = app.buttons["passportFindVisits"]
        XCTAssertTrue(find.waitForExistence(timeout: 8))
        for _ in 0..<6 where !find.isHittable { app.scrollViews.firstMatch.swipeUp() }
        find.tap()
        XCTAssertTrue(app.staticTexts["photoReviewTitle"].waitForExistence(timeout: 6))
        return app
    }

    @MainActor private func capture(_ name: String, _ app: XCUIApplication) {
        let item = XCTAttachment(screenshot: app.screenshot())
        item.name = name
        item.lifetime = .keepAlways
        add(item)
    }

    @MainActor func testPassportPhotoAccess() {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", "reading-reset",
                               "-worldniche-reading-fixture", "ready", "-worldniche-photo-hints", "full"]
        app.launch()
        let passport = app.buttons["Passport"].firstMatch
        XCTAssertTrue(passport.waitForExistence(timeout: 16))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        passport.tap()
        let log = app.buttons["passportLogVisit"]
        let photos = app.buttons["passportFindVisits"]
        let visits = app.staticTexts["passportVisits"]
        let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let year = String(Calendar(identifier: .gregorian).component(.year, from: Date()))
        for count in [0, 1] {
            XCTAssertTrue(photos.wait(for: \.isHittable, toEqual: true, timeout: 8))
            XCTAssertTrue(log.isHittable)
            XCTAssertEqual(visits.label, String(count))
            XCTAssertTrue(photos.label.contains("Find visits in Photos"))
            XCTAssertTrue(log.label.contains("Log visit"))
            // Wait for the period menu to finish closing before taking the attachment.
            if count == 1 { XCTAssertTrue(app.buttons["stamp_JP"].waitForExistence(timeout: 5)) }
            capture(count == 0 ? "Empty Passport" : "Passport filtered by year", app)
            photos.tap()
            XCTAssertTrue(app.staticTexts["photoReviewTitle"].waitForExistence(timeout: 6))
            XCTAssertTrue(app.buttons["scanPhotoCountries"].exists)
            XCTAssertFalse(app.staticTexts["photoReviewHeading"].exists)
            XCTAssertFalse(system.alerts.firstMatch.exists)
            app.buttons["cancelPhotoReview"].tap()
            XCTAssertTrue(log.wait(for: \.isHittable, toEqual: true, timeout: 6))
            XCTAssertEqual(visits.label, String(count))
            if count == 0 {
                log.tap()
                app.buttons["pickVisitCountry"].tap()
                let search = app.searchFields.firstMatch
                search.tap()
                search.typeText("Tokyo")
                app.buttons["countryRow_JP"].tap()
                app.buttons["visitPrecision"].tap()
                app.buttons["Year"].tap()
                app.buttons["saveVisit"].tap()
                XCTAssertTrue(app.buttons["saveNewRanking"].waitForExistence(timeout: 6))
                XCTAssertEqual(app.buttons["saveNewRanking"].label, "Make it #1")
                app.buttons["saveNewRanking"].tap()
                XCTAssertTrue(app.buttons["passportPeriod"].waitForExistence(timeout: 6))
                app.buttons["passportPeriod"].tap()
                app.buttons[year].tap()
            } else {
                XCTAssertTrue(app.staticTexts[year].exists)
                XCTAssertTrue(app.buttons["stamp_JP"].exists)
            }
        }
    }

    @MainActor func testConfirmOnlySelectedVisitsAndRescan() {
        let app = launch("full")
        XCTAssertFalse(app.buttons["photoCountry_FR"].exists)
        capture("On-device photo explanation", app)
        app.buttons["scanPhotoCountries"].tap()
        XCTAssertTrue(app.staticTexts["photoReviewHeading"].waitForExistence(timeout: 6))
        let add = app.buttons["addPhotoCountries"]
        XCTAssertFalse(add.isEnabled)
        app.buttons["photoCountry_FR"].tap()
        XCTAssertEqual(app.buttons["photoDate_FR"].value as? String, "26 Feb 2023")
        app.buttons["photoDate_FR"].tap()
        app.buttons["23 Feb 2023"].tap()
        app.buttons["photoCountry_JP"].tap()
        XCTAssertEqual(app.buttons["photoDate_JP"].value as? String, "8 Apr 2025")
        capture("Review selected countries", app)
        add.tap()
        let japan = app.descendants(matching: .any)["rankHandle_JP"].firstMatch
        let france = app.descendants(matching: .any)["rankHandle_FR"].firstMatch
        XCTAssertTrue(japan.waitForExistence(timeout: 6))
        XCTAssertTrue(france.waitForExistence(timeout: 6))
        let favorite = japan.frame.midY > france.frame.midY ? "JP" : "FR"
        RankingGesture.move(favorite, before: favorite == "JP" ? "FR" : "JP", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["proposedRank_1_" + favorite].firstMatch.waitForExistence(timeout: 6))
        capture("Choose a favorite after importing", app)
        app.buttons["saveNewRanking"].tap()
        XCTAssertTrue(app.staticTexts["passportVisits"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "2")
        XCTAssertTrue(app.buttons["stamp_JP"].label.contains("8 APR 2025"))
        XCTAssertTrue(app.buttons["stamp_FR"].label.contains("23 FEB 2023"))
        XCTAssertFalse(app.buttons["stamp_MA"].exists)
        app.buttons["passportPeriod"].tap()
        app.buttons["2023"].tap()
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
        for label in ["Country", "Visit", "Region"] { XCTAssertTrue(app.staticTexts[label].exists) }
        XCTAssertTrue(app.buttons["stamp_FR"].exists)
        app.buttons["Journal"].firstMatch.tap()
        XCTAssertTrue(app.buttons["editVisit_FR"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["albumCover_FR"].exists)
        app.buttons["Rank countries"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["rank_1_" + favorite].firstMatch.waitForExistence(timeout: 6))
        app.buttons["Timeline"].tap()
        app.buttons["journalFindVisits"].tap()
        app.buttons["scanPhotoCountries"].tap()
        XCTAssertTrue(app.buttons["photoCountry_MA"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["photoCountry_FR"].exists)
        XCTAssertFalse(app.buttons["photoCountry_JP"].exists)
        app.buttons["photoCountry_MA"].tap()
        app.buttons["cancelPhotoReview"].tap()
        XCTAssertFalse(app.buttons["editVisit_MA"].exists)
    }

    @MainActor func testReturnVisitsShareOneStampAndRescanCleanly() {
        let app = launch("returns")
        app.buttons["scanPhotoCountries"].tap()
        let march = app.buttons["photoCountry_LB"]
        let january = app.buttons["photoCountry_LB_1"]
        let add = app.buttons["addPhotoCountries"]
        XCTAssertTrue(march.waitForExistence(timeout: 6))
        XCTAssertFalse(add.isEnabled)
        january.tap()
        march.tap()
        XCTAssertEqual(app.buttons["photoDate_LB_1"].value as? String, "4 Jan 2024")
        XCTAssertEqual(app.buttons["photoDate_LB"].value as? String, "10 Mar 2024")
        capture("Two visits to Lebanon", app)
        add.tap()
        XCTAssertTrue(app.buttons["saveNewRanking"].waitForExistence(timeout: 6))
        XCTAssertEqual(app.buttons["saveNewRanking"].label, "Make it #1")
        app.buttons["saveNewRanking"].tap()
        let stamp = app.buttons["stamp_LB"]
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        XCTAssertTrue(stamp.label.localizedCaseInsensitiveContains("2 visits"))
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "1")
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "2")
        XCTAssertFalse(app.buttons["stamp_US"].exists)
        capture("One Lebanon stamp", app)
        app.buttons["Journal"].firstMatch.tap()
        let visits = app.buttons.matching(identifier: "editVisit_LB")
        XCTAssertTrue(visits.firstMatch.waitForExistence(timeout: 6))
        XCTAssertEqual(visits.count, 2)
        XCTAssertTrue(visits.element(boundBy: 0).label.contains("10 Mar 2024"))
        XCTAssertTrue(visits.element(boundBy: 1).label.contains("4 Jan 2024"))
        XCTAssertFalse(app.buttons["albumCover_LB"].exists)
        app.buttons["journalFindVisits"].tap()
        app.buttons["scanPhotoCountries"].tap()
        XCTAssertTrue(app.buttons["photoCountry_US"].waitForExistence(timeout: 6))
        XCTAssertFalse(january.exists)
        XCTAssertFalse(march.exists)
        XCTAssertFalse(add.isEnabled)
    }

    @MainActor func testPassportRepairsUndatedVisitAfterRelaunch() {
        let app = launch("full")
        app.buttons["scanPhotoCountries"].tap()
        app.buttons["photoCountry_JP"].tap()
        app.buttons["photoDate_JP"].tap()
        app.buttons["Leave date unknown"].tap()
        app.buttons["addPhotoCountries"].tap()
        XCTAssertTrue(app.buttons["skipNewRanking"].waitForExistence(timeout: 6))
        app.buttons["skipNewRanking"].tap()
        let stamp = app.buttons["stamp_JP"]
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        XCTAssertTrue(stamp.label.contains("DATE UNKNOWN"))
        app.terminate()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-journal-fixture", "resume",
                               "-worldniche-reading-fixture", "ready", "-worldniche-photo-hints", "limited"]
        app.launch()
        XCTAssertTrue(app.buttons["Passport"].firstMatch.waitForExistence(timeout: 16))
        app.buttons["Passport"].firstMatch.tap()
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        XCTAssertTrue(stamp.label.contains("DATE UNKNOWN"))
        app.buttons["passportFindVisits"].tap()
        app.buttons["scanPhotoCountries"].tap()
        let country = app.buttons["photoCountry_JP"]
        XCTAssertTrue(country.waitForExistence(timeout: 6))
        XCTAssertTrue(country.label.contains("Update existing visit"))
        let save = app.buttons["addPhotoCountries"]
        XCTAssertFalse(save.isEnabled)
        country.tap()
        XCTAssertEqual(app.buttons["photoDate_JP"].value as? String, "8 Apr 2025")
        XCTAssertTrue(save.label.contains("Update dates"))
        save.tap()
        XCTAssertTrue(stamp.waitForExistence(timeout: 8))
        XCTAssertTrue(stamp.label.contains("8 APR 2025"))
        XCTAssertEqual(app.staticTexts["passportVisits"].label, "1")
        XCTAssertEqual(app.staticTexts["passportCountries"].label, "1")
    }

    @MainActor func testLimitedRemovalsAndEmptyResult() {
        let app = launch("limited")
        app.buttons["scanPhotoCountries"].tap()
        app.buttons["photoCountry_FR"].tap()
        XCTAssertTrue(app.buttons["addPhotoCountries"].isEnabled)
        app.buttons["manageSelectedPhotos"].tap()
        XCTAssertTrue(app.buttons["photoCountry_JP"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["photoCountry_FR"].exists)
        XCTAssertFalse(app.buttons["addPhotoCountries"].isEnabled)
        app.buttons["photoCountry_JP"].tap()
        app.buttons["photoCountry_MA"].tap()
        XCTAssertEqual(app.buttons["photoDate_MA"].value as? String, "Date unknown")
        app.buttons["addPhotoCountries"].tap()
        XCTAssertTrue(app.buttons["skipNewRanking"].waitForExistence(timeout: 6))
        app.buttons["skipNewRanking"].tap()
        XCTAssertTrue(app.staticTexts["passportVisits"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["stamp_JP"].label.contains("8 APR 2025"))
        XCTAssertTrue(app.buttons["stamp_MA"].label.contains("DATE UNKNOWN"))
        app.buttons["Journal"].firstMatch.tap()
        app.buttons["journalFindVisits"].tap()
        app.buttons["manageSelectedPhotos"].tap()
        XCTAssertFalse(app.staticTexts["photoReviewHeading"].exists)
        app.buttons["scanPhotoCountries"].tap()
        XCTAssertTrue(app.staticTexts["No new visits found"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["addPhotoCountries"].exists)
    }

    @MainActor func testDeniedAndRestrictedKeepManualEntry() {
        for mode in ["denied", "restricted"] {
            let app = launch(mode, large: mode == "denied")
            XCTAssertFalse(app.buttons["scanPhotoCountries"].exists)
            let manual = app.buttons["photoManualVisit"]
            if !manual.isHittable { app.swipeUp() }
            manual.tap()
            XCTAssertTrue(app.buttons["pickVisitCountry"].waitForExistence(timeout: 6))
            app.buttons["cancelVisit"].tap()
            app.buttons["cancelPhotoReview"].tap()
            // Scrolling down to the photo button shrinks the tab bar to one
            // round button, which has no accessibility element of its own.
            let journal = app.buttons["Journal"].firstMatch
            if !journal.waitForExistence(timeout: 2) {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.13, dy: 0.94)).tap()
            }
            XCTAssertTrue(journal.wait(for: \.isHittable, toEqual: true, timeout: 5))
            journal.tap()
            XCTAssertTrue(app.buttons["journalFindVisits"].waitForExistence(timeout: 5))
            app.terminate()
        }
    }

    @MainActor func testInterruptedAndLocationlessScansSaveNothing() {
        for mode in ["empty", "changed", "slow"] {
            let app = launch(mode)
            app.buttons["scanPhotoCountries"].tap()
            let text = mode == "slow" ? "Finding places…" : (mode == "empty" ? "No location clues" : "Let’s start fresh")
            XCTAssertTrue(app.staticTexts[text].waitForExistence(timeout: 6))
            XCTAssertFalse(app.buttons["addPhotoCountries"].exists)
            app.buttons["cancelPhotoReview"].tap()
            app.buttons["Passport"].firstMatch.tap()
            XCTAssertTrue(app.staticTexts["passportVisits"].waitForExistence(timeout: 6))
            XCTAssertEqual(app.staticTexts["passportVisits"].label, "0")
            app.terminate()
        }
    }
}
