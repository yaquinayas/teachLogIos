import XCTest

final class AuthenticatedRestorationUITests: XCTestCase {
    @MainActor
    func testRestoresExistingRemoteSessionAndSurvivesRelaunch() throws {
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
}
