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
        XCTAssertTrue(app.buttons["distribution.select"].waitForExistence(timeout: 10))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Distribution accessibility text"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["distribution.cancel"], in: app)
        tap(app.buttons["editor.close"], in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
    }
    @MainActor private func splitFirstPeriod(_ app: XCUIApplication, confirm: Bool) {
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'")).firstMatch, in: app)
        tap(app.textFields["distribution.minutes"], in: app)
        app.textFields["distribution.minutes"].typeText("0.01")
        tap(app.buttons["distribution.reduce"], in: app)
        tap(app.buttons["distribution.add"], in: app)
        tap(app.buttons["activity.22222222-2222-4222-8222-222222222222"].firstMatch, in: app)
        if confirm { tap(app.buttons["distribution.confirm"], in: app) }
        else { tap(app.buttons["distribution.cancel"], in: app) }
        XCTAssertTrue(app.navigationBars["Editar sesión"].waitForExistence(timeout: 10))
    }

    @MainActor func testDraftSurvivesOfflineRelaunchAndSaves() throws {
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
        tap(app.buttons["editor.range"], in: app)
        XCTAssertTrue(app.navigationBars["Cambiar horario"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.datePickers["editor.start.date"].exists)
        XCTAssertTrue(app.datePickers["editor.start.time"].exists)
        XCTAssertTrue(app.datePickers["editor.end.date"].exists)
        XCTAssertTrue(app.datePickers["editor.end.time"].exists)
        let rangeScreenshot = XCTAttachment(screenshot: app.screenshot())
        rangeScreenshot.name = "Range editor"
        rangeScreenshot.lifetime = .keepAlways
        add(rangeScreenshot)
        app.navigationBars["Cambiar horario"].buttons["Cancelar"].tap()
        splitFirstPeriod(app, confirm: false)
        let periods = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'"))
        XCTAssertEqual(periods.count, 1)
        splitFirstPeriod(app, confirm: true)
        XCTAssertEqual(periods.count, 2)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Editor draft with two activities"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        tap(app.buttons["editor.close"], in: app)
        app.terminate()
        app.launchArguments.append("--ui-test-offline")
        app.launch()
        openEditor(app)
        XCTAssertEqual(periods.count, 2)
        tap(app.buttons["editor.save"], in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Revisar evaluaciones"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Pendiente de sincronizar"].exists)
        app.terminate()
        app.launchArguments.removeAll { $0 == "--ui-test-offline" }
        app.launch()
        XCTAssertTrue(app.staticTexts["Sincronizada"].waitForExistence(timeout: 15))
        openEditor(app)
        XCTAssertEqual(periods.count, 2)
        XCTAssertFalse(app.buttons["editor.save"].isEnabled)
        tap(app.buttons["editor.discard"], in: app)
        tap(app.alerts.buttons["Cancelar"].firstMatch, in: app)
        XCTAssertEqual(periods.count, 2)
        tap(app.buttons["editor.discard"], in: app)
        tap(app.alerts.buttons["Descartar"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Revisar evaluaciones"].exists)
        XCTAssertTrue(app.staticTexts["Finalizada"].exists)
    }
}
