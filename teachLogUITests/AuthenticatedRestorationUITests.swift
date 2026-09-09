import XCTest

final class AuthenticatedRestorationUITests: XCTestCase {
    @MainActor
    private func authenticatedApplication() throws -> XCUIApplication {
        continueAfterFailure = false
        // Integration test requires the explicitly configured local test account.
        // Credentials are never compiled into the application or test bundle.
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("connections.txt")
        guard let contents = try? String(contentsOf: file, encoding: .utf8) else {
            throw XCTSkip("Local integration credentials unavailable")
        }
        func credential(_ prefix: String) throws -> String {
            guard let line = contents.split(separator: "\n").first(where: { $0.hasPrefix(prefix) }) else {
                throw XCTSkip("Local integration credentials incomplete")
            }
            return String(line.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        let email = try credential("Usuario:"), password = try credential("Pass:")
        let app = XCUIApplication()
        app.launch()
        if app.textFields["login.email"].waitForExistence(timeout: 5) {
            app.textFields["login.email"].tap()
            app.textFields["login.email"].typeText(email)
            app.secureTextFields["login.password"].tap()
            app.secureTextFields["login.password"].typeText(password)
            app.buttons["login.submit"].tap()
        }
        return app
    }

    @MainActor
    func testRestoresExistingRemoteSessionAndSurvivesRelaunch() throws {
        let app = try authenticatedApplication()
        XCTAssertTrue(app.staticTexts["home.timer"].waitForExistence(timeout: 30))
        let activity = app.staticTexts["home.currentActivity"].label
        XCTAssertFalse(activity.isEmpty)
        app.buttons["home.complete"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["Cancelar"].tap()
        XCTAssertTrue(app.staticTexts["home.timer"].exists)
        XCTAssertFalse(app.staticTexts["home.notice"].exists)
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["home.timer"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.staticTexts["home.currentActivity"].label, activity)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Restored remote session"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testLoadsAuthenticatedHistory() throws {
        let app = try authenticatedApplication()
        XCTAssertTrue(app.tabBars.buttons["Historial"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Historial"].tap()
        let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'history.session.'"))
        expectation(for: NSPredicate { _, _ in rows.count > 1 }, evaluatedWith: app)
        waitForExpectations(timeout: 30)
        XCTAssertFalse(app.staticTexts["No fue posible actualizar el historial del servidor. Se muestran las sesiones guardadas."].exists)
        let history = XCTAttachment(screenshot: app.screenshot())
        history.name = "Authenticated remote history"
        history.lifetime = .keepAlways
        add(history)
    }
}
