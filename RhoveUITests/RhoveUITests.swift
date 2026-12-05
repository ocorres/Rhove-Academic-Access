import XCTest

final class RhoveUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testRegistrationInterviewSearchAndPlan() throws {
        let app = XCUIApplication()
        // Keep the on-device demo so CI never creates accounts in the hosted Supabase project.
        app.launchArguments = ["-RhoveLocalDemo"]
        app.launch()
        // Each CI simulator is fresh; use a unique username if running again locally.
        if app.tabBars.buttons["Profile"].exists {
            app.tabBars.buttons["Profile"].tap()
            app.buttons["Switch Local Profile"].tap()
        }
        let create = app.buttons["Create Profile"].firstMatch
        XCTAssertTrue(create.waitForExistence(timeout: 15))
        XCTAssertTrue(app.images["photo.loaded.ridge"].exists, "The welcome photo must decode from the app bundle. " + app.debugDescription)
        XCTAssertTrue(app.otherElements["brand.wordmark"].exists || app.staticTexts["brand.wordmark"].exists, "The welcome screen must display the Rhove wordmark.")
        capture("Welcome", in: app)
        create.tap()
        app.textFields["registration.name"].tap(); app.textFields["registration.name"].typeText("Demo Hiker")
        let unique = "hiker_" + String(Int(Date().timeIntervalSince1970))
        app.textFields["registration.username"].tap(); app.textFields["registration.username"].typeText(unique)
        app.textFields["registration.email"].tap(); app.textFields["registration.email"].typeText(unique + "@example.com")
        app.secureTextFields["registration.password"].tap()
        // Next focuses and reveals confirmation even when it is beneath the keyboard.
        app.secureTextFields["registration.password"].typeText("TrailTest#1\n")
        app.secureTextFields["registration.confirmation"].typeText("TrailTest#1")
        app.buttons["registration.dismissKeyboard"].tap()
        let submit = app.buttons["registration.create"]
        for _ in 0..<3 where !submit.isHittable { app.swipeUp() }
        XCTAssertTrue(submit.isHittable)
        submit.tap()
        XCTAssertTrue(app.buttons["Skip for Now"].waitForExistence(timeout: 10), app.debugDescription)
        let interviewShot = XCTAttachment(screenshot: app.screenshot())
        interviewShot.name = "Interview"; interviewShot.lifetime = .keepAlways; add(interviewShot)
        app.buttons["Skip for Now"].tap()
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.images["photo.loaded.forest"].waitForExistence(timeout: 5), "The discovery photo must decode from the app bundle. " + app.debugDescription)
        let feedShot = XCTAttachment(screenshot: app.screenshot())
        feedShot.name = "Discovery"; feedShot.lifetime = .keepAlways; add(feedShot)
        app.tabBars.buttons["Search"].tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap(); search.typeText("Alum Rock\n")
        app.staticTexts["Alum Rock Loop"].firstMatch.tap()
        let plan = app.buttons["Plan Hike"]
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        for _ in 0..<3 where !plan.isHittable { app.swipeUp() }
        capture("Trail Details", in: app)
        XCTAssertTrue(plan.isHittable); plan.tap()
        let save = app.buttons["Save to Future Hikes"]
        reveal(save, in: app); save.tap()
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["My Trails"].tap()
        app.buttons["Future Hikes"].tap()
        XCTAssertTrue(app.staticTexts["Alum Rock Loop"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Edit List"].exists)
        let plansShot = XCTAttachment(screenshot: app.screenshot())
        plansShot.name = "Future Hikes"; plansShot.lifetime = .keepAlways; add(plansShot)
        app.terminate(); app.launch()
        XCTAssertTrue(app.tabBars.buttons["My Trails"].waitForExistence(timeout: 10))
        app.tabBars.buttons["My Trails"].tap(); app.buttons["Future Hikes"].tap()
        XCTAssertTrue(app.staticTexts["Alum Rock Loop"].exists, "Plans should survive app restart")

        app.staticTexts["Alum Rock Loop"].firstMatch.tap()
        let start = app.buttons["Start Hike"]
        reveal(start, in: app); start.tap()
        XCTAssertTrue(app.navigationBars["Before you start"].waitForExistence(timeout: 5))
        capture("Start Hike Timing", in: app)
        // Label identifiers also reach decorative symbols. Assert the readable text,
        // rather than treating an accessibility-hidden image as a tappable element.
        let unavailable = app.staticTexts["safety.weatherUnavailable"].firstMatch
        reveal(unavailable, in: app)
        capture("Start Hike Weather Unavailable", in: app)
        app.buttons["Done"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        app.tabBars.buttons["Profile"].tap()
        let examples = app.buttons["Safety Preview Examples"]
        reveal(examples, in: app); examples.tap()
        let nearSunset = app.staticTexts["safety.nearSunset"].firstMatch
        reveal(nearSunset, in: app)
        capture("Near Sunset Warning", in: app)
        let picker = app.buttons["safety.examplePicker"]
        for _ in 0..<8 where !picker.isHittable { app.swipeDown() }
        XCTAssertTrue(picker.isHittable); picker.tap()
        app.buttons["Coastal warning"].tap()
        let coastal = app.staticTexts["Example: sneaker-wave danger on coastal trails"].firstMatch
        reveal(coastal, in: app)
        capture("Illustrative Coastal Warning", in: app)
    }

    /// Opens the signed-in screens against a pretend server, so the hosted project is never touched.
    func testCommunityReviewsAndAdminScreens() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-RhoveStubBackend"]
        addUIInterruptionMonitor(withDescription: "Permissions") { alert in
            for label in ["Don’t Allow", "Don't Allow"] where alert.buttons[label].exists { alert.buttons[label].tap(); return true }
            return false
        }
        app.launch()
        let community = app.tabBars.buttons["Community"]
        XCTAssertTrue(community.waitForExistence(timeout: 15), app.debugDescription)
        community.tap()

        open("Buddies", in: app)
        XCTAssertTrue(app.staticTexts["@hiker_b"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        capture("Buddies", in: app)
        app.staticTexts["@hiker_b"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Remove Buddy"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(app.buttons["Send Request"].exists, "TC-F6-05")
        back(app); back(app)

        open("Events", in: app)
        XCTAssertTrue(app.staticTexts["Saturday Sunrise Hike"].firstMatch.waitForExistence(timeout: 10), app.debugDescription)
        app.buttons["Create Event"].tap()
        let save = app.buttons["event.save"]
        reveal(save, in: app); save.tap()
        let nameError = app.staticTexts["Event name is required."]
        for _ in 0..<4 where !nameError.exists { app.swipeDown() }
        XCTAssertTrue(nameError.waitForExistence(timeout: 5), "TC-F8-05 " + app.debugDescription)
        capture("Create Event", in: app)
        app.buttons["Cancel"].firstMatch.tap()
        back(app)

        open("Submit Trail", in: app)
        let submit = app.buttons["submission.submit"]
        reveal(submit, in: app); submit.tap()
        XCTAssertTrue(app.staticTexts["Trail name is required."].waitForExistence(timeout: 5), "TC-F9-02")
        XCTAssertTrue(app.staticTexts["Distance must be between 0.1 and 50 miles."].exists, "TC-F9-04")
        back(app)

        app.tabBars.buttons["Search"].tap()
        app.staticTexts["Alum Rock Loop"].firstMatch.tap()
        let write = app.buttons["review.write"]
        reveal(write, in: app); write.tap()
        let post = app.buttons["review.post"]
        XCTAssertTrue(post.waitForExistence(timeout: 5)); post.tap()
        XCTAssertTrue(app.staticTexts["Please select a rating."].waitForExistence(timeout: 5), "TC-F4-05")
        app.buttons["review.star.4"].tap()
        post.tap()
        XCTAssertTrue(app.staticTexts["hiker_a"].waitForExistence(timeout: 10), "TC-F4-03 " + app.debugDescription)
        capture("Review", in: app)

        app.tabBars.buttons["Profile"].tap()
        let admin = app.buttons["profile.admin"]
        reveal(admin, in: app); admin.tap()
        XCTAssertTrue(app.staticTexts["Harassment: user"].waitForExistence(timeout: 10), "TC-F11-01 " + app.debugDescription)
        capture("Admin Dashboard", in: app)
        app.buttons["Users"].tap()
        XCTAssertTrue(app.staticTexts["hiker_b"].waitForExistence(timeout: 10))

        // Last, because the first visit may ask for notification permission.
        community.tap()
        open("Messages", in: app)
        app.tap()
        let chat = app.staticTexts["hiker_b"].firstMatch
        XCTAssertTrue(chat.waitForExistence(timeout: 10), app.debugDescription)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Don’t Allow"]
        if allow.waitForExistence(timeout: 3) { allow.tap() }
        if !app.buttons["chat.send"].exists { chat.tap() }
        let send = app.buttons["chat.send"]
        XCTAssertTrue(send.waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertFalse(send.isEnabled, "TC-F7-03")
        app.descendants(matching: .any)["chat.text"].firstMatch.tap()
        app.typeText("See you there!")
        XCTAssertTrue(send.isEnabled)
        send.tap()
        XCTAssertTrue(app.staticTexts["See you there!"].waitForExistence(timeout: 10), "TC-F7-01")
        capture("Chat", in: app)
    }

    private func open(_ title: String, in app: XCUIApplication) {
        let row = app.buttons[title].firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), app.debugDescription)
        row.tap()
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.element(boundBy: 0).tap() }

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<10 where !element.isHittable { app.swipeUp() }
        XCTAssertTrue(element.isHittable, "Expected visible element: \(element)\n" + app.debugDescription)
    }

    private func capture(_ name: String, in app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
