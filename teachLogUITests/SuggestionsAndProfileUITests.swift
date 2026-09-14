import XCTest

final class SuggestionsAndProfileUITests: XCTestCase {
    @MainActor func testCreatesSuggestionAndProfileLogsOut() throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test-live"]
        app.launchEnvironment["TEACHLOG_UI_TEST_ID"] = UUID().uuidString
        app.launch()

        let start = app.buttons["home.start"]
        let retrospective = app.buttons["home.retrospective"]
        XCTAssertTrue(start.waitForExistence(timeout: 15))
        XCTAssertTrue(retrospective.exists)
        XCTAssertEqual(start.frame.width, retrospective.frame.width, accuracy: 2)
        XCTAssertEqual(start.frame.midX, retrospective.frame.midX, accuracy: 2)
        start.tap()
        let suggest = app.buttons["Sugerir una actividad"]
        XCTAssertTrue(suggest.waitForExistence(timeout: 10)); suggest.tap()
        XCTAssertTrue(app.navigationBars["Sugerir actividad"].waitForExistence(timeout: 10))
        app.textFields["Nombre propuesto"].tap(); app.textFields["Nombre propuesto"].typeText("Tutoría")
        app.buttons["Enviar sugerencia"].tap()
        XCTAssertTrue(app.staticTexts["Tutoría"].waitForExistence(timeout: 10))
        app.navigationBars["Sugerir actividad"].buttons["Cerrar"].tap()
        app.navigationBars["Seleccionar actividad"].buttons["Cancelar"].tap()

        app.tabBars.buttons["Perfil"].tap()
        let email = app.staticTexts["profile.email"]
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        XCTAssertTrue(email.label.contains("docente@unicauca.edu.co"))
        XCTAssertTrue(app.staticTexts["Programación"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["profile.onboarding"].label.contains("Completada"))
        app.buttons["profile.logout"].tap()
        XCTAssertTrue(app.alerts["¿Cerrar sesión?"].waitForExistence(timeout: 5))
        app.alerts.buttons["Cerrar sesión"].tap()
        XCTAssertTrue(app.buttons["login.submit"].waitForExistence(timeout: 10))
    }
}
