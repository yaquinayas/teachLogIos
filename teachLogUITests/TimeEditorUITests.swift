import XCTest

final class TimeEditorUITests: XCTestCase {
    @MainActor private func tap(_ element: XCUIElement, in app: XCUIApplication) {
        if !element.waitForExistence(timeout: 5) {
            for _ in 0..<8 where !element.exists { app.swipeUp() }
        }
        XCTAssertTrue(element.exists)
        for _ in 0..<8 where !element.isHittable || element.frame.midY > app.frame.height * 0.8 { app.swipeUp() }
        element.tap()
    }
    @MainActor private func openEditor(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.buttons["Historial"].waitForExistence(timeout: 15))
        app.tabBars.buttons["Historial"].tap()
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.session.'")).firstMatch, in: app)
        tap(app.buttons["history.edit"], in: app)
        XCTAssertTrue(app.navigationBars["Editar sesión"].waitForExistence(timeout: 10))
    }

    @MainActor func testEditorSupportsAccessibilityText() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let start = app.buttons["home.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 10)
        tap(start, in: app)
        tap(app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch, in: app)
        tap(app.buttons["home.complete"], in: app)
        tap(app.alerts.buttons["Finalizar sesión"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["home.notice"].waitForExistence(timeout: 10))
        openEditor(app)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'")).firstMatch, in: app)
        XCTAssertFalse(app.buttons["distribution.select"].exists)
        XCTAssertTrue(app.staticTexts["Ajusta el fin para liberar tiempo y agregar otra actividad."].exists)
        XCTAssertFalse(app.datePickers["distribution.end"].exists)
        XCTAssertTrue(app.textFields["distribution.duration"].exists || app.staticTexts["Duración"].exists)
        XCTAssertTrue(app.staticTexts["Fin"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Distribution accessibility text"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["distribution.cancel"], in: app)
        tap(app.buttons["editor.close"], in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
    }
    @MainActor func testClassifiedOriginalActivityCannotBeChanged() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let start = app.buttons["home.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 10)
        tap(start, in: app)
        tap(app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch, in: app)
        tap(app.buttons["home.complete"], in: app)
        tap(app.alerts.buttons["Finalizar sesión"].firstMatch, in: app)
        XCTAssertTrue(app.staticTexts["home.notice"].waitForExistence(timeout: 10))
        openEditor(app)
        XCTAssertFalse(app.buttons["editor.range"].exists)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'")).firstMatch, in: app)
        XCTAssertFalse(app.buttons["distribution.select"].exists)
        XCTAssertFalse(app.datePickers["distribution.end"].exists)
        XCTAssertTrue(app.textFields["distribution.duration"].exists || app.staticTexts["Duración"].exists)
        XCTAssertTrue(app.staticTexts["Fin"].exists)
        XCTAssertTrue(app.staticTexts["Ajusta el fin para liberar tiempo y agregar otra actividad."].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Classified original activity locked"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["distribution.cancel"], in: app)
        tap(app.buttons["editor.close"], in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
    }
}
