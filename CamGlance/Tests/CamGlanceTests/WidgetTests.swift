import SwiftUI
import XCTest

/// Runs the widget and Drive Mode code against CI/mock_ha.py.
final class WidgetTests: XCTestCase {
    let server = ServerConfig(baseURL: URL(string: "http://localhost:8123")!, token: "test-token")
    var client: HAClient { HAClient(server: server) }

    func settings(_ s: ServerConfig? = nil) async throws -> AppSettings {
        let found = CameraCatalog.discover(try await client.states())
        return AppSettings(server: s ?? server, cameras: found.map(\.camera))
    }

    func testCameraWidgetShowsPictureAndLastRing() async throws {
        let c = await WidgetLoader.camera(try await settings(), id: nil)
        XCTAssertEqual(c.name, "Front Door")
        XCTAssertNil(c.message)
        XCTAssertEqual(c.event?.title, "Doorbell rang")
        let image = try XCTUnwrap(c.image)
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), 640)
        await save(CameraTile(name: c.name, image: c.image, imageDate: c.imageDate, event: c.event, message: nil), "widget-camera", 170, 170)
    }

    func testEventsWidgetShowsFrigateEventsWithPictures() async throws {
        let r = await WidgetLoader.events(try await settings())
        XCTAssertNil(r.message)
        XCTAssertEqual(r.rows.first?.event.title, "Person")
        XCTAssertNotNil(r.rows.first?.image)
        XCTAssertEqual(r.rows.count, 3)
        await save(EventsTile(rows: r.rows, message: nil), "widget-events", 170, 170)
    }

    func testOfflineCameraKeepsItsLastPictureAndSaysSo() async throws {
        let all = try await settings()
        let attic = try XCTUnwrap(all.cameras.first { $0.entityID == "camera.attic" })
        SharedStore.saveImage(try await client.snapshot(all.cameras[0]), name: SharedStore.latestImageName(camera: attic.entityID))
        let c = await WidgetLoader.camera(all, id: attic.entityID)
        XCTAssertNotNil(c.image)
        XCTAssertEqual(c.message, "Can't reach the camera")
    }

    func testWidgetWorksFromSetupCodeAlone() async throws {
        let code = SetupCode.make(try await settings(), first: "camera.driveway")
        let c = await WidgetLoader.camera(WidgetLoader.settings(code: code), id: nil)
        XCTAssertEqual(c.name, "Driveway")
        XCTAssertNotNil(c.image)
        let empty = await WidgetLoader.camera(nil, id: nil)
        XCTAssertEqual(empty.message, WidgetLoader.setUpMessage)
    }

    func testWrongTokenIsExplained() async throws {
        let bad = HAClient(server: ServerConfig(baseURL: server.baseURL, token: "nope"))
        do { _ = try await bad.states(); XCTFail("expected an error") } catch { XCTAssertEqual(error as? HAError, .unauthorised) }
        do { try await HASocket(server: bad.server).connect(); XCTFail("expected an error") } catch { XCTAssertEqual(error as? HAError, .unauthorised) }
    }

    func testTokenNeverFollowsARedirectToAnotherHost() async throws {
        do { _ = try await client.data(HARequests.path(server, "/moved")); XCTFail("expected an error") }
        catch { XCTAssertEqual(error as? HAError, .redirected("127.0.0.1")) }
        let leaks = try await client.data(HARequests.path(server, "/test/leaks"))
        XCTAssertEqual(try JSONValue(data: leaks), .array([]))
    }

    func testRingArrivesOverTheSocketAndADropEndsTheStream() async throws {
        let bell = "binary_sensor.demo_doorbell_visitor"
        let socket = HASocket(server: server)
        try await socket.connect()
        let stream = try await socket.subscribe(entities: [bell])
        try await post("/test/ring")
        var tracker = EntityTracker(), gate = AlertGate(), rang = false
        do {
            for try await e in stream {
                for change in tracker.apply(e) where gate.shouldAlert(change, now: Date()) {
                    rang = change.entityID == bell
                    try await post("/test/drop")
                }
            }
            XCTFail("a dropped connection should end the stream with an error")
        } catch { XCTAssertEqual(error as? HAError, .disconnected) }
        XCTAssertTrue(rang)
    }

    func testConnectingToSomethingSilentTimesOut() async throws {
        let start = Date()
        do { _ = try await withTimeout(1) { try await Task.sleep(nanoseconds: 30_000_000_000) }; XCTFail("expected a timeout") }
        catch { XCTAssertEqual(error as? HAError, .timedOut) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    func testAlertWithEmbeddedPictureFitsInALiveActivity() async throws {
        let shot = try await client.snapshot(try await settings().cameras[0])
        let tiny = try XCTUnwrap(ImageTools.tiny(shot))
        XCTAssertLessThanOrEqual(tiny.count, 2200)
        var state = DriveAttributes.ContentState(title: "Doorbell rang", cameraName: "Front Door", eventDate: Date(), imageFile: nil,
                                                 tinyImage: tiny, isAlert: true, isConnected: true)
        XCTAssertLessThan(try JSONEncoder().encode(state).count, 4096)
        await save(DriveCard(state: state, isSmall: true).background(.black).environment(\.colorScheme, .dark), "carplay-card-tiny", 300, 84)
        state.tinyImage = nil
        state.imageFile = SharedStore.saveAlertImage(shot, at: Date())
        await save(DriveCard(state: state, isSmall: true).background(.black).environment(\.colorScheme, .dark), "carplay-card", 300, 84)
    }

    private func post(_ path: String) async throws {
        var r = URLRequest(url: server.url(path: path)!)
        r.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: r)
    }

    @MainActor private func save(_ view: some View, _ name: String, _ w: CGFloat, _ h: CGFloat) {
        let r = ImageRenderer(content: view.frame(width: w, height: h).clipShape(RoundedRectangle(cornerRadius: 22)))
        r.scale = 2
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"], let png = r.uiImage?.pngData() else { return XCTFail("no picture for \(name)") }
        try? png.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
    }
}
