import XCTest

final class RecoveryUITests: XCTestCase {
    @MainActor func testContinuePreservesSessionAndRecoveredCompletionOpensEditor() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live", "--ui-test-recovery"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let resume = app.buttons["recovery.continue"]
        XCTAssertTrue(resume.waitForExistence(timeout: 15)); resume.tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["home.timer"].exists)
        app.terminate(); app.launch()
        let complete = app.buttons["recovery.complete"]
        XCTAssertTrue(complete.waitForExistence(timeout: 15)); complete.tap()
        XCTAssertTrue(app.navigationBars["Finalizar y corregir"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.datePickers["recovery.end.date"].exists)
        XCTAssertTrue(app.datePickers["recovery.end.time"].exists)
        app.navigationBars["Finalizar y corregir"].buttons["Finalizar"].tap()
        XCTAssertTrue(app.navigationBars["Editar sesión"].waitForExistence(timeout: 15))
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Recovered session editor"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.buttons["editor.close"].tap()
        XCTAssertTrue(app.buttons["home.start"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["home.timer"].exists)
    }
}
