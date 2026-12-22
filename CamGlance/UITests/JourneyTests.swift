import XCTest

/// Uses the app the way a person would, against CI/mock_ha.py.
final class JourneyTests: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() { continueAfterFailure = false }

    func testFromSetupToADoorbellAlert() throws {
        app.launch()

        // A wrong token is explained.
        let address = app.textFields["address"]
        XCTAssertTrue(address.waitForExistence(timeout: 60))
        address.tap(); address.typeText("http://localhost:8123")
        app.secureTextFields["token"].tap(); app.secureTextFields["token"].typeText("wrong")
        app.buttons["Connect"].tap()
        XCTAssertTrue(app.staticTexts["error"].waitForExistence(timeout: 30))
        shot("1-setup")

        app.secureTextFields["token"].tap()
        app.secureTextFields["token"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "test-token")
        app.buttons["Connect"].tap()

        // The doorbell and driveway are suggested; the offline camera isn't.
        XCTAssertTrue(app.switches["camera.demo_doorbell_fluent"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.switches["camera.demo_doorbell_fluent"].value as? String, "1")
        XCTAssertEqual(app.switches["camera.attic"].value as? String, "0")
        shot("2-choose")
        app.buttons["Save"].tap()

        // Live video plays.
        let door = app.buttons["open-camera.demo_doorbell_fluent"]
        XCTAssertTrue(door.waitForExistence(timeout: 30))
        sleep(3)
        shot("3-cameras")
        door.tap()
        let live = app.staticTexts["Live video"]
        XCTAssertTrue(live.waitForExistence(timeout: 60), "video never started")
        shot("4-live")

        app.tabBars.buttons["Events"].tap()
        XCTAssertTrue(app.staticTexts["Doorbell rang"].firstMatch.waitForExistence(timeout: 30))
        sleep(3)
        shot("5-events")

        app.tabBars.buttons["Drive"].tap()
        app.buttons["Start Drive Mode"].tap()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        XCTAssertTrue(app.staticTexts["Watching"].waitForExistence(timeout: 30))
        shot("6-drive")

        // With the app in the background, a real ring reaches the Live Activity.
        XCUIDevice.shared.press(.home)
        sleep(40)
        try ring()
        let alert = springboard.staticTexts["Doorbell rang"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 20), "the ring never reached the Live Activity")
        shot("7-alert")

        // And again after the connection drops.
        try post("/test/drop")
        sleep(20)
        app.activate()
        XCTAssertTrue(app.staticTexts["Watching"].waitForExistence(timeout: 30), "did not reconnect")

        app.buttons["Stop Drive Mode"].tap()
        XCTAssertTrue(app.staticTexts["Off"].waitForExistence(timeout: 10))
        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(app.staticTexts["Shares with widgets"].waitForExistence(timeout: 10))
        sleep(2)
        shot("8-settings")
    }

    private func ring() throws { try post("/test/ring") }

    private func post(_ path: String) throws {
        var r = URLRequest(url: URL(string: "http://localhost:8123\(path)")!)
        r.httpMethod = "POST"
        let done = expectation(description: path)
        URLSession.shared.dataTask(with: r) { _, response, _ in
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            done.fulfill()
        }.resume()
        wait(for: [done], timeout: 10)
    }

    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
