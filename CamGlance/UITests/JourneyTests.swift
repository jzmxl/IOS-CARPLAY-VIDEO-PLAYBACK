import XCTest

/// Uses the app the way a person would, against CI/mock_ha.py.
final class JourneyTests: XCTestCase {
    let app = XCUIApplication()
    let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    /// iOS must not offer to copy the Home Assistant token into Passwords.
    private var passwordPromptSeen = false

    override func setUp() { continueAfterFailure = false }

    /// Any failure leaves behind what was on screen.
    override func tearDown() {
        guard let run = testRun, run.failureCount > 0 else { return }
        shot("failed")
        diagnose(app, "app screen at the failure")
        diagnose(springboard, "iOS screen at the failure")
    }

    func testSetupCamerasAndEvents() throws {
        app.launch()

        // A wrong token is explained.
        fillIn(token: "wrong")
        XCTAssertTrue(app.staticTexts["error"].waitForExistence(timeout: 30))
        shot("1-setup")

        app.textFields["token"].tap()
        app.textFields["token"].typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + "test-token")
        app.buttons["Connect"].tap()

        // The doorbell and driveway are suggested; the offline camera isn't.
        XCTAssertTrue(app.switches["camera.demo_doorbell_fluent"].waitForExistence(timeout: 30))
        XCTAssertEqual(app.switches["camera.demo_doorbell_fluent"].value as? String, "1")
        XCTAssertEqual(app.switches["camera.driveway"].value as? String, "1")
        XCTAssertEqual(app.switches["camera.attic"].value as? String, "0")
        shot("2-choose")
        save()

        let door = app.buttons["open-camera.demo_doorbell_fluent"]
        XCTAssertTrue(door.waitForExistence(timeout: 30))
        sleep(3)
        shot("3-cameras")
        door.tap()
        // Pictures come first, then video takes over.
        let pictures = text("Live pictures, about one a second").waitForExistence(timeout: 15)
        shot("4-pictures")
        let playing = text("Live video").waitForExistence(timeout: 40)
        shot("4-live")
        XCTAssertTrue(pictures || playing, "neither pictures nor video appeared")

        app.tabBars.buttons["Events"].tap()
        XCTAssertTrue(text("Doorbell rang").waitForExistence(timeout: 30))
        sleep(3)
        shot("5-events")

        app.tabBars.buttons["Settings"].tap()
        XCTAssertTrue(text("Add or remove cameras").waitForExistence(timeout: 30))
        shot("8-settings")
        text("Front Door").tap()
        XCTAssertTrue(text("Front Door Visitor").waitForExistence(timeout: 10))
        shot("9-alerts")
        XCTAssertFalse(passwordPromptSeen, "iOS offered to save the token")
        XCTAssertTrue(playing, "video never started")
    }

    func testDriveModeAlerts() throws {
        app.launch()
        fillIn(token: "test-token")
        XCTAssertTrue(app.switches["camera.driveway"].waitForExistence(timeout: 30))
        save()
        startDriveMode()
        shot("6-drive")

        // A ring reaches the Live Activity with the phone locked and the app in the background.
        XCUIDevice.shared.press(.home)
        lock()
        sleep(40)
        try post("/test/ring")
        expectRing("7-alert", "the ring never reached the Live Activity")

        // So does a ring that happens after the connection has silently died, as in a tunnel.
        unlock()
        app.activate()
        app.buttons["Stop Drive Mode"].tap()
        XCTAssertTrue(text("Status, Off").waitForExistence(timeout: 15))
        startDriveMode()
        lock()
        sleep(3)
        try post("/test/freeze")
        try post("/test/ring")
        expectRing("7b-missed", "the ring missed on a dead connection was not shown")
    }

    // MARK: Steps

    /// Finds text even where iOS reads a whole row as one label. "Last: ..." is an old event, not an alert.
    private func text(_ words: String, in place: XCUIApplication? = nil) -> XCUIElement {
        (place ?? app).descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS 'Last:'", words)).firstMatch
    }

    private func fillIn(token: String) {
        let address = app.textFields["address"]
        XCTAssertTrue(address.waitForExistence(timeout: 60))
        address.tap()
        address.typeText("http://localhost:8123")
        app.textFields["token"].tap()
        app.textFields["token"].typeText(token)
        XCTAssertEqual(address.value as? String, "http://localhost:8123")
        XCTAssertEqual(app.textFields["token"].value as? String, token)
        app.buttons["Connect"].tap()
    }

    private func save() {
        app.buttons["Save"].tap()
        guard app.staticTexts["Save Password?"].waitForExistence(timeout: 8) else { return }
        passwordPromptSeen = true
        print("DIAG iOS offered to save the token")
        app.buttons["Not Now"].firstMatch.tap()
    }

    private func startDriveMode() {
        XCTAssertTrue(app.tabBars.buttons["Drive"].waitForExistence(timeout: 30))
        app.tabBars.buttons["Drive"].tap()
        app.buttons["Start Drive Mode"].tap()
        let allow = springboard.buttons["Allow While Using App"]
        if allow.waitForExistence(timeout: 8) { allow.tap() }
        XCTAssertTrue(text("Status, Watching").waitForExistence(timeout: 30))
    }

    private func expectRing(_ name: String, _ problem: String) {
        let sent = Date()
        let ring = text("Doorbell rang", in: springboard)
        var found = ring.waitForExistence(timeout: 30)
        shot(name)
        if !found {
            // The dark screen may have hidden the card.
            XCUIDevice.shared.press(.home)
            found = ring.waitForExistence(timeout: 40)
            shot(name)
        }
        print("DIAG \(name): found \(found) after \(Int(Date().timeIntervalSince(sent)))s, reads '\(found ? ring.label : "")'")
        XCTAssertTrue(found, problem)
    }

    private func lock() { XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton")) }

    private func unlock() {
        XCUIDevice.shared.press(.home)
        sleep(1)
        XCUIDevice.shared.press(.home)
        sleep(1)
    }

    private func diagnose(_ target: XCUIApplication, _ why: String) {
        print("DIAG \(why)")
        for line in target.debugDescription.split(separator: "\n").prefix(150) { print("DIAG \(line)") }
    }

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
