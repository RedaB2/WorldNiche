import XCTest
import LinkPresentation

final class PassportStudioUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor private func openStudio(loopback: Bool = false, largeText: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-worldniche-skip-intro", "-worldniche-reading-fixture", "ready",
                               "-worldniche-journal-fixture", "travel"]
        if largeText {
            app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXL"]
        }
        if loopback { app.launchArguments.append("-worldniche-loopback-passport") }
        app.launch()
        XCTAssertTrue(app.buttons["landingCountry"].waitForExistence(timeout: 15))
        if ProcessInfo.processInfo.environment["WORLDNICHE_UI_TEST_DISPLAY_ID"] == "3" {
            XCTAssertGreaterThan(min(app.frame.width, app.frame.height), 600)
        }
        app.buttons["Passport"].firstMatch.tap()
        app.buttons["sharePassport"].tap()
        XCTAssertTrue(app.buttons["sharePassportImage"].waitForExistence(timeout: 8))
        return app
    }

    @MainActor private func capture(_ app: XCUIApplication, _ name: String) {
        // Allow the carousel and the system sheet to finish settling.
        Thread.sleep(forTimeInterval: 0.4)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor func testCardSelectionAndPrivateLinkReview() {
        let app = openStudio()
        let proof = app.descendants(matching: .any)["passportProof"].firstMatch
        app.buttons["design_atlas"].tap()
        app.buttons["palette_pine"].tap()
        app.buttons["format_portrait"].tap()
        XCTAssertEqual(app.staticTexts["printSummary"].label, "6 countries · 7 visits")
        XCTAssertFalse((proof.value as? String ?? "").contains("Kyoto"))
        capture(app, "Atlas")
        proof.swipeLeft()
        XCTAssertTrue(app.buttons["design_stamps"].isSelected)
        app.buttons["palette_paper"].tap()
        app.buttons["format_square"].tap()
        capture(app, "Stamps")
        proof.swipeLeft()
        XCTAssertTrue(app.buttons["design_poster"].isSelected)
        app.buttons["palette_dusk"].tap()
        app.buttons["format_story"].tap()
        capture(app, "Summit")
        app.buttons["studioDetails"].tap()
        XCTAssertTrue(app.buttons["print_FR"].waitForExistence(timeout: 5))
        capture(app, "Image details")
        app.buttons["print_FR"].tap()
        app.buttons["Done"].tap()
        XCTAssertEqual(app.staticTexts["printSummary"].label, "5 countries · 5 visits")
        app.buttons["reviewPassportLink"].tap()
        app.buttons["manageLinks"].tap()
        let retry = app.buttons["retryPassportLinks"]
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        capture(app, "Passport links offline")
        retry.tap()
        XCTAssertTrue(retry.waitForExistence(timeout: 6))
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(app.buttons["reviewSelection"].isEnabled)
        XCTAssertFalse(app.buttons["link_FR"].exists)
        app.buttons["link_JP"].tap()
        app.buttons["reviewSelection"].tap()
        let link = app.images["linkProof"]
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        XCTAssertEqual(link.label, "1 country, Japan")
        capture(app, "Safe link review")
        app.buttons["publishLink"].tap()
        XCTAssertTrue(app.staticTexts["linkError"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["sharePassportURL"].exists)
        app.buttons["Back"].tap()
        app.buttons["closeLink"].tap()
        XCTAssertTrue(app.buttons["sharePassportImage"].isEnabled)
    }

    @MainActor func testScrollFromPreviewToShareWithLargeText() {
        let app = openStudio(largeText: true)
        let proof = app.descendants(matching: .any)["passportProof"].firstMatch
        let share = app.buttons["sharePassportImage"]
        let design = proof.value as? String
        capture(app, "Large preview")
        proof.swipeUp()
        capture(app, "Large actions")
        XCTAssertTrue(share.wait(for: \.isHittable, toEqual: true, timeout: 4))
        XCTAssertEqual(proof.value as? String, design)
    }

    @MainActor func testIsolatedPassportLinkRoundTrip() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WORLDNICHE_PASSPORT_LOCAL"] == "1",
                          "Requires the isolated database and website on loopback.")
        let app = openStudio(loopback: true)
        let proof = app.descendants(matching: .any)["passportProof"].firstMatch
        app.buttons["format_portrait"].tap()
        app.buttons["palette_pine"].tap()
        app.buttons["design_atlas"].tap()
        capture(app, "Passport studio")
        proof.swipeLeft()
        app.buttons["palette_paper"].tap()
        app.buttons["format_square"].tap()
        capture(app, "Paper stamps")
        if ProcessInfo.processInfo.environment["WORLDNICHE_TEST_SAVE_PRINT"] == "1" {
            app.buttons["saveCard"].tap()
            XCTAssertTrue(app.staticTexts["Saved to Photos"].waitForExistence(timeout: 6))
        }
        app.buttons["reviewPassportLink"].tap()
        for code in ["BR", "FR", "JP", "MA", "NZ", "US"] { app.buttons["link_" + code].tap() }
        app.buttons["reviewSelection"].tap()
        capture(app, "Seven day review")
        app.buttons["publishLink"].tap()
        XCTAssertTrue(app.buttons["sharePassportURL"].waitForExistence(timeout: 18))
        capture(app, "Link Presentation")
        app.buttons["closeLink"].tap()
        app.buttons["reviewPassportLink"].tap()
        app.buttons["manageLinks"].tap()
        app.buttons["revokeLink"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No active links"].waitForExistence(timeout: 6))
    }

    /// Exercise the Apple URL fetcher independently of our sender-side LPLinkMetadata.
    @MainActor func testAppleFetchesSyntheticPreview() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["WORLDNICHE_PASSPORT_LOCAL"] == "1",
                          "Requires the isolated database and website on loopback.")
        let origin = URL(string: "http://127.0.0.1:17681")!
        let owner = "11111111-1111-4111-8111-111111111111"
        func request(_ name: String, body: [String: Any]) async throws -> Data {
            var request = URLRequest(url: origin.appending(path: "rpc/" + name))
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (bytes, response) = try await URLSession.shared.data(for: request)
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            return bytes
        }
        let bytes = try await request("create_passport_link", body: ["p_owner": owner, "p_countries": ["NZ", "JP"],
            "p_design": "stamps", "p_palette": "paper", "p_format": "square"])
        struct Link: Decodable { let token: String; let id: UUID }
        let link = try JSONDecoder().decode(Link.self, from: bytes)
        let provider = LPMetadataProvider()
        provider.timeout = 12
        do {
            let result = try await provider.startFetchingMetadata(for: origin.appending(path: "p/" + link.token))
            XCTAssertTrue(result.title?.contains("2 countries") == true)
            let source = try XCTUnwrap(result.imageProvider)
            let image: UIImage = try await withCheckedThrowingContinuation { continuation in
                source.loadObject(ofClass: UIImage.self) { object, error in
                    if let image = object as? UIImage { continuation.resume(returning: image) }
                    else { continuation.resume(throwing: error ?? URLError(.cannotDecodeContentData)) }
                }
            }
            XCTAssertGreaterThanOrEqual(image.size.width * image.scale, 900)
        } catch {
            XCTFail("Link Presentation could not fetch the loopback page.")
        }
        let removed = try await request("revoke_passport_link", body: ["p_owner": owner, "p_id": link.id.uuidString])
        XCTAssertEqual(String(decoding: removed, as: UTF8.self), "true")
    }
}
