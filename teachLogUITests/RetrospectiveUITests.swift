import XCTest

final class RetrospectiveUITests: XCTestCase {
    @MainActor private func tap(_ element: XCUIElement, app: XCUIApplication) {
        if !element.waitForExistence(timeout: 8) { for _ in 0..<8 where !element.exists { app.swipeUp() } }
        XCTAssertTrue(element.exists)
        if element.identifier == "retro.save" { element.tap(); return }
        for _ in 0..<24 {
            guard element.exists else { app.swipeDown(); continue }
            let keyboardTop = app.keyboards.firstMatch.exists ? app.keyboards.firstMatch.frame.minY : app.frame.height
            let upper = app.frame.height * 0.22
            let lower = min(app.frame.height * 0.78, keyboardTop - 25)
            let up = element.frame.midY > lower || !element.isHittable
            if element.frame.midY >= upper && element.frame.midY <= lower && element.isHittable { break }
            let y = up ? lower - 5 : upper + 5
            let origin = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: app.frame.width * 0.9, dy: y))
            let destination = origin.withOffset(CGVector(dx: 0, dy: up ? -60 : 60))
            origin.press(forDuration: 0.05, thenDragTo: destination)
        }
        element.tap()
    }
    @MainActor private func replace(_ field: XCUIElement, with value: String, app: XCUIApplication) {
        tap(field, app: app)
        let existing = field.value as? String ?? ""
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5)).tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + value)
    }
    @MainActor func testPastSessionDraftSurvivesOfflineRelaunchAndSyncs() throws { try runCycle(accessibility: false) }
    @MainActor func testRetrospectiveWithAccessibilityText() throws { try runCycle(accessibility: true) }
    @MainActor private func runCycle(accessibility: Bool) throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live"]
        if accessibility { app.launchArguments += ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"] }
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        let open = app.buttons["home.retrospective"]
        XCTAssertTrue(open.waitForExistence(timeout: 15))
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: open); waitForExpectations(timeout: 10)
        tap(open, app: app)
        XCTAssertTrue(app.datePickers["retro.start.date"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.datePickers["retro.start.time"].exists)
        XCTAssertFalse(app.pickers["Zona horaria"].exists)
        XCTAssertFalse(app.pickers["Hora repetida"].exists)
        tap(app.buttons["retro.continue"], app: app)
        XCTAssertTrue(app.navigationBars["Distribuir actividad"].waitForExistence(timeout: 8))
        tap(app.buttons["retro.select"], app: app)
        tap(app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch, app: app)
        replace(app.textFields["retro.minutes"], with: "30", app: app)
        tap(app.staticTexts["Preparar clase"].firstMatch, app: app)
        let screenshot = XCTAttachment(screenshot: app.screenshot()); screenshot.name = "Retrospective draft"; screenshot.lifetime = .keepAlways; add(screenshot)
        app.navigationBars["Distribuir actividad"].buttons["Cerrar"].tap()
        app.terminate(); app.launchArguments.append("--ui-test-offline"); app.launch()
        tap(open, app: app)
        XCTAssertTrue(app.navigationBars["Distribuir actividad"].waitForExistence(timeout: 8))
        tap(app.staticTexts["Preparar clase"].firstMatch, app: app)
        tap(app.buttons["retro.save"], app: app)
        XCTAssertTrue(app.navigationBars["Inicio"].waitForExistence(timeout: 15))
        XCTAssertEqual(app.staticTexts["home.notice"].label, "Actividad pasada guardada")
        XCTAssertFalse(app.staticTexts["Sesiones recientes"].exists)
        app.terminate(); app.launchArguments.removeAll { $0 == "--ui-test-offline" }; app.launch()
        XCTAssertTrue(app.buttons["home.start"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Sesiones recientes"].exists)
        app.tabBars.buttons["Historial"].tap()
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.session.'")).firstMatch, app: app)
        tap(app.staticTexts["Sincronizada"].firstMatch, app: app)
        XCTAssertFalse(app.staticTexts["Finalizada"].exists)
        XCTAssertFalse(app.staticTexts["Clasificada"].exists)
        tap(app.staticTexts["Preparar clase"].firstMatch, app: app)
    }

    @MainActor func testBuildsSequentialCardsAndRemovesTheLastOne() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()
        tap(app.buttons["home.retrospective"], app: app)
        tap(app.buttons["retro.continue"], app: app)

        tap(app.buttons["retro.select"], app: app)
        tap(app.buttons["activity.11111111-1111-4111-8111-111111111111"].firstMatch, app: app)
        replace(app.textFields["retro.minutes"], with: "20", app: app)
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["retro.add"])
        waitForExpectations(timeout: 8)
        tap(app.buttons["retro.add"], app: app)
        XCTAssertTrue(app.descendants(matching: .any)["retro.locked.0"].waitForExistence(timeout: 5))

        tap(app.buttons["retro.select"], app: app)
        tap(app.buttons["activity.22222222-2222-4222-8222-222222222222"].firstMatch, app: app)
        replace(app.textFields["retro.minutes"], with: "10", app: app)
        XCTAssertTrue(app.staticTexts["retro.card.1"].exists)
        expectation(for: NSPredicate(format: "enabled == true"), evaluatedWith: app.buttons["retro.save"])
        waitForExpectations(timeout: 8)

        tap(app.buttons["retro.remove"], app: app)
        XCTAssertTrue(app.staticTexts["retro.card.1"].waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["retro.locked.0"].exists)
        XCTAssertEqual(app.textFields["retro.minutes"].value as? String, "20")
    }
}
