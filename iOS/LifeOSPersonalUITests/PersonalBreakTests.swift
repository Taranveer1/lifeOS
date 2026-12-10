import XCTest

final class PersonalBreakTests: XCTestCase {
    func testFocusTimerSurvivesRelaunchAndFinishesTask() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Add today’s task"].tap()
        app.textFields["Task title"].typeText("Prepare swim bag")
        app.buttons["Add"].tap()
        app.buttons["Start focus"].tap()
        app.buttons["Pause"].tap()
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Resume"].waitForExistence(timeout:5))
        app.buttons["Resume"].tap()
        app.buttons["Finish task"].tap()
        XCTAssertTrue(app.staticTexts["Nothing left on today’s list"].waitForExistence(timeout:5))
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.buttons["Start 5-minute break"].waitForExistence(timeout:5))
    }

    func testTaskEarnsBreakAndTimerSurvivesRelaunch() throws {
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.navigationBars["Screen Time"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start 5-minute break"].exists)
        app.buttons["screen-time-add-task"].tap()
        app.textFields["Task title"].typeText("File receipts")
        app.buttons["Add"].tap()
        let complete = app.scrollViews["personal-break-page"].buttons["Complete File receipts"]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        let start = app.buttons["Start 5-minute break"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.staticTexts["BREAK IN PROGRESS"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["Screen Time"].tap()
        XCTAssertTrue(app.staticTexts["BREAK IN PROGRESS"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Start 5-minute break"].exists)
    }
}

extension PersonalBreakTests {
    func testLockScreenControlsAndNotificationPermission() throws {
        #if targetEnvironment(simulator)
        let app = XCUIApplication()
        app.launchEnvironment["SAVOR_UI_TEST"] = UUID().uuidString
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout:5))
        let enable = app.buttons["settings-enable-notifications"]
        if enable.exists {
            enable.tap()
            let allow = XCUIApplication(bundleIdentifier:"com.apple.springboard").buttons["Allow"]
            if allow.waitForExistence(timeout:4) { allow.tap() }
        }
        let test = app.buttons["Send test notification"]
        for _ in 0..<4 where !test.isHittable { app.swipeUp() }
        XCTAssertTrue(test.exists)
        test.tap()
        XCTAssertTrue(app.staticTexts["Test scheduled for three seconds from now."].waitForExistence(timeout:4))
        let start = app.buttons["Start Today Live Activity"]
        for _ in 0..<4 where !start.isHittable { app.swipeUp() }
        start.tap()
        XCTAssertTrue(app.staticTexts["Live Activity running"].waitForExistence(timeout:5))
        app.buttons["Stop Live Activity"].tap()
        XCTAssertTrue(app.staticTexts["Stopped"].waitForExistence(timeout:5))
        #endif
    }
}
