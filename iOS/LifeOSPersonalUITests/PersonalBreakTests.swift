import XCTest

final class PersonalBreakTests: XCTestCase {
    private func capture(_ title: String, in app: XCUIApplication) {
        let field = app.textFields["Task title"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(title)
        let add = app.buttons["Add"]
        XCTAssertTrue(add.wait(for: \.isEnabled, toEqual: true, timeout: 8))
        add.tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10))
    }

    func testFocusTimerSurvivesRelaunchAndFinishesTask() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.Focus queue"].tap()
        app.buttons["Add Today task"].tap()
        capture("Prepare swim bag", in: app)
        XCTAssertTrue(app.buttons["Start focus"].waitForExistence(timeout: 8))
        app.buttons["Start focus"].tap()
        app.buttons["Pause"].tap()
        app.terminate()
        app.launch()
        app.tabBars.buttons["Plan"].tap()
        app.buttons["Plan section.Focus queue"].tap()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout: 5))
        app.buttons["Resume"].tap()
        app.buttons["Finish task"].tap()
        XCTAssertTrue(app.staticTexts["Add a Today task to start a focus session."].waitForExistence(timeout: 5))
        app.tabBars.buttons["Shield"].tap()
        XCTAssertTrue(app.buttons["Start 5-minute break"].waitForExistence(timeout: 5))
    }

    func testTaskEarnsBreakAndTimerSurvivesRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.tabBars.buttons["Shield"].isSelected)
        XCTAssertFalse(app.buttons["Start 5-minute break"].exists)
        app.buttons["screen-time-add-task"].tap()
        capture("File receipts", in: app)
        let complete = app.buttons["Complete File receipts"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        let target = app.buttons["TikTok"]
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        target.tap()
        let start = app.buttons["Start 5-minute break"]
        try XCTSkipIf(app.staticTexts["Choose fewer minutes before midnight."].exists, "The five-minute break would cross midnight.")
        start.tap()
        XCTAssertTrue(app.staticTexts["TikTok break"].waitForExistence(timeout: 5))
        XCTAssertFalse(start.exists)
        app.terminate()
        app.launch()
        app.tabBars.buttons["Shield"].tap()
        XCTAssertTrue(app.staticTexts["TikTok break"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["TikTok · 5 min"].exists)
        XCTAssertFalse(app.buttons["Start 5-minute break"].exists)
    }

    func testLockScreenControlsAndNotificationPermission() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let enable = app.buttons["settings-enable-notifications"]
        let test = app.buttons["settings-test-notification"]
        let denied = app.buttons["Open notification settings"]
        let permissionLoaded = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in enable.exists || test.exists || denied.exists },
            object: nil
        )
        guard XCTWaiter.wait(for: [permissionLoaded], timeout: 45) == .completed else {
            return XCTFail("iOS did not return a notification permission status.")
        }
        if denied.exists { return XCTFail("The simulator has denied LifeOS notification permission.") }
        if enable.exists {
            enable.tap()
            let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
            guard allow.waitForExistence(timeout: 5) else { return XCTFail("iOS did not present the notification permission prompt.") }
            allow.tap()
        }
        guard test.waitForExistence(timeout: 5) else { return XCTFail("The notification test control did not appear after authorization.") }
        test.tap()
        XCTAssertTrue(app.staticTexts["Test scheduled for three seconds from now."].waitForExistence(timeout: 5))
        #endif
    }

    func testLiveActivityControlsAreIndependentOfNotificationPermission() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        let start = app.buttons["Start Today Live Activity"]
        for _ in 0..<5 where !start.isHittable { app.swipeUp() }
        start.tap()
        XCTAssertTrue(app.staticTexts["Live Activity running"].waitForExistence(timeout: 5))
        app.buttons["Stop Live Activity"].tap()
        XCTAssertTrue(app.staticTexts["Stopped"].waitForExistence(timeout: 5))
        #endif
    }
}
