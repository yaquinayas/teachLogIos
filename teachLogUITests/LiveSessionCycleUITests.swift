import XCTest

final class LiveSessionCycleUITests: XCTestCase {
    @MainActor
    func testDarkModeWithAccessibilityText() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        // Run with the simulator appearance set to dark; restore it afterwards.
        app.launchArguments = ["--ui-test-live",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let start = app.buttons["home.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 10)
        XCTAssertTrue(start.isHittable)
        start.tap()
        XCTAssertTrue(app.staticTexts["activity.selectedContext"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["activity.selectedContext"].label, "Programación · Grupo A · 2026B")
        let activity = app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch
        XCTAssertTrue(activity.waitForExistence(timeout: 10))
        for _ in 0..<5 where !activity.isHittable || activity.frame.midY > app.frame.height * 0.7 { app.swipeUp() }
        XCTAssertTrue(activity.isHittable)
        let picker = XCTAttachment(screenshot: app.screenshot())
        picker.name = "Dark accessibility text selector"
        picker.lifetime = .keepAlways
        add(picker)
        activity.tap()
        let pause = app.buttons["home.pause"]
        XCTAssertTrue(app.staticTexts["home.timer"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Cambiar actividad"].exists)
        for _ in 0..<5 where !pause.isHittable || pause.frame.midY > app.frame.height * 0.7 { app.swipeUp() }
        XCTAssertTrue(pause.isHittable)
        pause.tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 10))
        let complete = app.buttons["home.complete"]
        for _ in 0..<5 where !complete.isHittable { app.swipeUp() }
        XCTAssertTrue(complete.isHittable)
        let home = XCTAttachment(screenshot: app.screenshot())
        home.name = "Dark accessibility text paused session"
        home.lifetime = .keepAlways
        add(home)
        complete.tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Cancelar"].firstMatch.tap()
        XCTAssertFalse(app.staticTexts["home.notice"].exists)
    }

    @MainActor
    func testCycleSurvivesOfflineRelaunchAndCompletesPaused() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let start = app.buttons["home.start"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: start)
        waitForExpectations(timeout: 10)
        start.tap()
        let first = app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 10))
        app.buttons["home.pause"].tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 10))
        let pausedTime = try XCTUnwrap(app.staticTexts["home.timer"].value as? String)
        XCTAssertEqual(app.staticTexts["home.timer"].label, "Tiempo registrado")
        let components = pausedTime.split(separator: ":").compactMap { Int($0) }
        XCTAssertEqual(components.count, 3)
        XCTAssertNotEqual(pausedTime, "00:00:00")
        app.terminate()
        app.launchArguments.append("--ui-test-offline")
        app.launch()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["home.timer"].value as? String, pausedTime)
        app.buttons["home.resume"].tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["Cambiar actividad"].exists)
        app.buttons["home.pause"].tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 10))
        app.buttons["Cambiar actividad y continuar"].tap()
        let second = app.buttons["activity.22222222-2222-4222-8222-222222222222"].firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Datos guardados; no fue posible actualizar el catálogo."].exists)
        second.tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["home.currentActivity"].label, "Revisar evaluaciones")
        XCTAssertFalse(app.buttons["Cambiar actividad"].exists)
        app.buttons["home.pause"].tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 10))
        app.buttons["Cambiar actividad y continuar"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        first.tap()
        XCTAssertTrue(app.buttons["home.pause"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["home.currentActivity"].label, "Preparar clase")
        XCTAssertFalse(app.buttons["home.resume"].exists)
        app.buttons["home.pause"].tap()
        XCTAssertTrue(app.buttons["home.resume"].waitForExistence(timeout: 10))
        app.buttons["home.complete"].tap()
        app.alerts.buttons["Cancelar"].tap()
        XCTAssertTrue(app.buttons["home.resume"].exists)
        XCTAssertFalse(app.staticTexts["home.notice"].exists)
        app.buttons["home.complete"].tap()
        // SwiftUI exposes the confirmation label as a nested button on iOS 26.
        app.alerts.buttons["Finalizar sesión"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["home.notice"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["home.notice"].label, "Sesión finalizada")
        XCTAssertFalse(app.staticTexts["home.timer"].exists)
        XCTAssertTrue(start.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Offline completion"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.terminate()
        app.launchArguments.removeAll { $0 == "--ui-test-offline" }
        app.launch()
        XCTAssertTrue(app.buttons["home.start"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["home.timer"].exists)
        app.tabBars.buttons["Historial"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.session.'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Finalizada"].exists)
        XCTAssertFalse(app.staticTexts["Clasificada"].exists)
        row.tap()
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.staticTexts["Finalizada"].exists)
        XCTAssertFalse(app.staticTexts["Clasificada"].exists)
        XCTAssertFalse(app.staticTexts["Actividad sin nombre disponible"].exists)
        let detail = XCTAttachment(screenshot: app.screenshot())
        detail.name = "Local history detail"
        detail.lifetime = .keepAlways
        add(detail)
    }
}
