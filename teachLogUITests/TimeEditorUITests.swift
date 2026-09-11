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
    @MainActor private func replaceDuration(with minutes: Int, in app: XCUIApplication) {
        let duration = app.textFields["distribution.duration"]
        XCTAssertTrue(duration.waitForExistence(timeout: 10))
        duration.press(forDuration: 1)
        let selectAll = app.menuItems["Select All"].exists
            ? app.menuItems["Select All"] : app.menuItems["Seleccionar todo"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 5))
        selectAll.tap()
        duration.typeText(String(minutes))
        XCTAssertEqual(duration.value as? String, String(minutes))
        app.navigationBars["Distribuir"].tap()
    }

    @MainActor private func runDistribution(totalMinutes: Int, chunks: [Int]) {
        XCTAssertEqual(chunks.reduce(0, +), totalMinutes)
        XCTAssertGreaterThan(chunks.count, 1)
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live", "--ui-test-editor"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["TEACHLOG_UI_TEST_SESSION_MINUTES"] = String(totalMinutes)
        app.launch()
        openEditor(app)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'")).firstMatch, in: app)

        for index in chunks.indices.dropLast() {
            replaceDuration(with: chunks[index], in: app)
            tap(app.buttons["distribution.add"], in: app)
            XCTAssertTrue(app.staticTexts["distribution.card.\(index + 1)"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.descendants(matching: .any)["distribution.locked.\(index)"].exists)
            XCTAssertTrue(app.buttons["distribution.remove"].exists)
            tap(app.buttons["distribution.select"], in: app)
            XCTAssertTrue(app.navigationBars["Seleccionar actividad"].waitForExistence(timeout: 10))
            let activityID = index.isMultiple(of: 2)
                ? "activity.22222222-2222-4222-8222-222222222222"
                : "activity.11111111-1111-4111-8111-111111111111"
            tap(app.buttons[activityID].firstMatch, in: app)
            XCTAssertTrue(app.navigationBars["Seleccionar actividad"].waitForNonExistence(timeout: 10))
            XCTAssertTrue(app.navigationBars["Distribuir"].waitForExistence(timeout: 10))
            let persistedCard = app.staticTexts["distribution.card.\(index + 1)"]
            for _ in 0..<4 where !persistedCard.exists { app.swipeUp() }
            XCTAssertTrue(persistedCard.waitForExistence(timeout: 5), app.debugDescription)
        }

        XCTAssertFalse(app.buttons["distribution.add"].exists)
        let confirm = app.buttons["distribution.confirm"]
        for _ in 0..<8 where !confirm.exists { app.swipeUp() }
        XCTAssertTrue(confirm.exists)
        XCTAssertTrue(confirm.isEnabled, app.debugDescription)
        tap(confirm, in: app)
        XCTAssertTrue(app.navigationBars["Editar sesión"].waitForExistence(timeout: 10))
        tap(app.buttons["editor.save"], in: app)
        XCTAssertTrue(app.navigationBars["Detalle de sesión"].waitForExistence(timeout: 10))
    }

    @MainActor func testDistributesSixtyMinutesIntoTwoActivities() {
        runDistribution(totalMinutes: 60, chunks: [30, 30])
    }

    @MainActor func testDistributesSixtyMinutesIntoThreeActivities() {
        runDistribution(totalMinutes: 60, chunks: [20, 20, 20])
    }

    @MainActor func testDistributesOneHundredMinutesIntoFourActivities() {
        runDistribution(totalMinutes: 100, chunks: [25, 25, 25, 25])
    }

    @MainActor func testTrashRemovesLastCardWithoutOpeningActivityPicker() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live", "--ui-test-editor"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launchEnvironment["TEACHLOG_UI_TEST_SESSION_MINUTES"] = "60"
        app.launch()
        openEditor(app)
        tap(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'editor.period.'")).firstMatch, in: app)
        replaceDuration(with: 30, in: app)
        tap(app.buttons["distribution.add"], in: app)
        tap(app.buttons["distribution.select"], in: app)
        tap(app.buttons["activity.22222222-2222-4222-8222-222222222222"].firstMatch, in: app)
        XCTAssertTrue(app.navigationBars["Seleccionar actividad"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["distribution.card.1"].waitForExistence(timeout: 5))

        tap(app.buttons["distribution.remove"], in: app)

        XCTAssertTrue(app.staticTexts["distribution.card.1"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["distribution.card.0"].exists)
        XCTAssertFalse(app.navigationBars["Seleccionar actividad"].exists)
        XCTAssertEqual(app.textFields["distribution.duration"].value as? String, "60")
        XCTAssertFalse(app.buttons["distribution.add"].exists)
    }
}
