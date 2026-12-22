import XCTest
@testable import CamGlanceCore

final class ServerAddressTests: XCTestCase {
    func testAddsHTTPSForPublicHosts() throws {
        XCTAssertEqual(try ServerAddress.normalise(" ha.example.com ").absoluteString, "https://ha.example.com")
    }
    func testDropsPathQueryAndTrailingSlash() throws {
        XCTAssertEqual(try ServerAddress.normalise("https://ha.example.com:8443/lovelace/0?kiosk").absoluteString,
                       "https://ha.example.com:8443")
    }
    func testPrivateHostsMayUseHTTP() throws {
        XCTAssertEqual(try ServerAddress.normalise("192.168.1.10:8123").absoluteString, "http://192.168.1.10:8123")
        XCTAssertEqual(try ServerAddress.normalise("http://homeassistant.local:8123/").absoluteString,
                       "http://homeassistant.local:8123")
        XCTAssertEqual(try ServerAddress.normalise("http://100.101.102.103:8123").absoluteString,
                       "http://100.101.102.103:8123")
    }
    func testRefusesPlainHTTPToPublicHosts() {
        XCTAssertThrowsError(try ServerAddress.normalise("http://ha.example.com")) {
            XCTAssertEqual($0 as? ServerAddressError, .insecure("ha.example.com"))
        }
        XCTAssertThrowsError(try ServerAddress.normalise("http://10.example.com"))
        XCTAssertThrowsError(try ServerAddress.normalise("http://172.32.0.1"))
    }
    func testRefusesEmptyAndNonsense() {
        XCTAssertThrowsError(try ServerAddress.normalise("  "))
        XCTAssertThrowsError(try ServerAddress.normalise("ftp://ha.example.com"))
        XCTAssertThrowsError(try ServerAddress.normalise("not an address"))
    }
    func testWebSocketURL() throws {
        let s = ServerConfig(baseURL: URL(string: "https://ha.example.com")!, token: "t")
        XCTAssertEqual(s.webSocketURL.absoluteString, "wss://ha.example.com/api/websocket")
        let l = ServerConfig(baseURL: URL(string: "http://192.168.1.10:8123")!, token: "t")
        XCTAssertEqual(l.webSocketURL.absoluteString, "ws://192.168.1.10:8123/api/websocket")
    }
}

final class RequestTests: XCTestCase {
    let server = ServerConfig(baseURL: URL(string: "https://ha.example.com")!, token: "secret")

    func testSnapshotRequestCarriesTokenInHeaderOnly() {
        let r = HARequests.snapshot(server, camera: "camera.front", width: 640)
        XCTAssertEqual(r.url?.absoluteString, "https://ha.example.com/api/camera_proxy/camera.front?width=640&height=360")
        XCTAssertEqual(r.value(forHTTPHeaderField: "Authorization"), "Bearer secret")
    }
    func testHistoryRequest() {
        let r = HARequests.history(server, entities: ["binary_sensor.a", "binary_sensor.b"],
                                   since: Date(timeIntervalSince1970: 1_797_875_641))
        XCTAssertEqual(r.url?.absoluteString,
            "https://ha.example.com/api/history/period/2026-12-21T17:54:01Z?filter_entity_id=binary_sensor.a,binary_sensor.b&minimal_response&no_attributes")
    }
    func testEventImagePath() {
        XCTAssertEqual(HARequests.eventImagePath(id: "1.2-abc", instance: "frigate"),
                       "/api/frigate/notifications/1.2-abc/thumbnail.jpg")
        XCTAssertEqual(HARequests.eventImagePath(id: "1.2-abc", instance: "shed"),
                       "/api/frigate/shed/notifications/1.2-abc/thumbnail.jpg")
    }
    func testRedirectsStayOnTheSameSecureHost() {
        let a = URL(string: "https://ha.example.com/api/states")!
        XCTAssertTrue(HARequests.mayFollowRedirect(from: a, to: URL(string: "https://ha.example.com/api/states/")!))
        XCTAssertFalse(HARequests.mayFollowRedirect(from: a, to: URL(string: "http://ha.example.com/api/states")!))
        XCTAssertFalse(HARequests.mayFollowRedirect(from: a, to: URL(string: "https://login.example.net/")!))
    }
}

final class StateTests: XCTestCase {
    static let json = """
    [{"entity_id":"camera.front","state":"recording","last_changed":"2026-12-20T08:54:02.347704+00:00",
      "attributes":{"friendly_name":"Front","client_id":"frigate","camera_name":"front","supported_features":2}},
     {"entity_id":"camera.porch","state":"idle","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"Porch","client_id":"frigate","camera_name":"porch","supported_features":0}},
     {"entity_id":"camera.home_doorbell_fluent","state":"idle","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"Home Doorbell Fluent","supported_features":2}},
     {"entity_id":"camera.tv_screen","state":"idle","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"TV Screen"}},
     {"entity_id":"camera.broken","state":"unavailable","last_changed":"2026-12-20T08:54:02+00:00","attributes":{}},
     {"entity_id":"binary_sensor.front_person_occupancy","state":"off","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"Front Person occupancy","device_class":"occupancy"}},
     {"entity_id":"binary_sensor.home_doorbell_visitor","state":"off","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"Home Doorbell Visitor"}},
     {"entity_id":"binary_sensor.home_doorbell_person","state":"off","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"friendly_name":"Home Doorbell Person"}},
     {"entity_id":"light.kitchen","state":"on","last_changed":"2026-12-20T08:54:02+00:00",
      "attributes":{"supported_features":"weird","friendly_name":3}}]
    """
    func testDecodesStatesAndToleratesOddAttributes() throws {
        let states = try HAState.decodeList(Data(Self.json.utf8))
        XCTAssertEqual(states.count, 9)
        XCTAssertEqual(states[0].frigateCamera, "front")
        XCTAssertEqual(states[0].lastChanged!.timeIntervalSince1970, 1_797_756_842.347704, accuracy: 0.001)
        XCTAssertEqual(states[8].name, "light.kitchen")
    }
    func testDiscoversCamerasDoorbellFirstUnavailableLast() throws {
        let found = CameraCatalog.discover(try HAState.decodeList(Data(Self.json.utf8)))
        XCTAssertEqual(found.first?.camera.entityID, "camera.home_doorbell_fluent")
        XCTAssertEqual(found.last?.camera.entityID, "camera.broken")
        XCTAssertEqual(found.first?.camera.alertSensors, ["binary_sensor.home_doorbell_visitor"])
        XCTAssertTrue(found.first!.camera.canStream)
    }
    func testFrigateCameraGetsItsPersonSensorAndInstance() throws {
        let found = CameraCatalog.discover(try HAState.decodeList(Data(Self.json.utf8)))
        let front = try XCTUnwrap(found.first { $0.camera.entityID == "camera.front" })
        XCTAssertEqual(front.camera.alertSensors, ["binary_sensor.front_person_occupancy"])
        XCTAssertEqual(front.camera.frigateInstance, "frigate")
        XCTAssertTrue(front.suggested)
    }
    func testDoesNotSuggestScreensOrBrokenCameras() throws {
        let found = CameraCatalog.discover(try HAState.decodeList(Data(Self.json.utf8)))
        XCTAssertFalse(found.first { $0.camera.entityID == "camera.tv_screen" }!.suggested)
        XCTAssertFalse(found.first { $0.camera.entityID == "camera.broken" }!.suggested)
    }
    func testBellSensorsAreRecognised() {
        XCTAssertTrue(CameraCatalog.isBell("binary_sensor.home_doorbell_visitor"))
        XCTAssertTrue(CameraCatalog.isBell("binary_sensor.front_doorbell_ding"))
        XCTAssertFalse(CameraCatalog.isBell("binary_sensor.doorbell_person_occupancy"))
        XCTAssertFalse(CameraCatalog.isBell("binary_sensor.garden_motion"))
    }
}

final class EventTests: XCTestCase {
    let cams = [CameraSetup(entityID: "camera.front", name: "Front", frigateCamera: "front", frigateInstance: "frigate",
                            alertSensors: ["binary_sensor.front_person_occupancy"], canStream: true),
                CameraSetup(entityID: "camera.bell", name: "Doorbell", frigateCamera: nil, frigateInstance: nil,
                            alertSensors: ["binary_sensor.bell_visitor"], canStream: true)]
    // Frigate's reply arrives as a JSON string inside the JSON reply.
    let reply = #"[{"id":"1797928882.98-d0","camera":"front","label":"person","zones":["front_doorstep"],"start_time":1797928882.98,"end_time":null,"has_snapshot":true,"sub_label":null},{"id":"1797928800.1-aa","camera":"front","label":"license_plate","zones":[],"start_time":1797928800.1,"has_snapshot":false,"sub_label":["Sam",0.9]}]"#

    func testParsesFrigateEventsGivenAsAString() {
        let e = CamEvent.fromFrigate(.string(reply), cameras: cams, instance: "frigate")
        XCTAssertEqual(e.map(\.title), ["Person", "License Plate · Sam"])
        XCTAssertEqual(e[0].cameraName, "Front")
        XCTAssertEqual(e[0].imagePath, "/api/frigate/notifications/1797928882.98-d0/thumbnail.jpg")
        XCTAssertNil(e[1].imagePath)
        XCTAssertEqual(e[0].date.timeIntervalSince1970, 1797928882.98, accuracy: 0.01)
    }
    func testBadFrigateReplyGivesNoEvents() {
        XCTAssertEqual(CamEvent.fromFrigate(.string("oops"), cameras: cams, instance: "frigate"), [])
        XCTAssertEqual(CamEvent.fromFrigate(.null, cameras: cams, instance: "frigate"), [])
    }
    func testRingsComeFromOffToOnOnly() throws {
        let h = """
        [[{"entity_id":"binary_sensor.bell_visitor","state":"on","last_changed":"2026-12-21T00:00:00+00:00"},
          {"state":"off","last_changed":"2026-12-21T01:00:00+00:00"},
          {"state":"on","last_changed":"2026-12-21T17:54:01.6+00:00"},
          {"state":"off","last_changed":"2026-12-21T17:54:05+00:00"},
          {"state":"unavailable","last_changed":"2026-12-21T18:00:00+00:00"},
          {"state":"on","last_changed":"2026-12-21T18:01:00+00:00"}]]
        """
        let e = CamEvent.fromHistory(try JSONValue(data: Data(h.utf8)), cameras: cams)
        XCTAssertEqual(e.count, 1)
        XCTAssertEqual(e[0].title, "Doorbell rang")
        XCTAssertEqual(e[0].cameraID, "camera.bell")
        XCTAssertEqual(e[0].date.timeIntervalSince1970, 1_797_875_641.6, accuracy: 0.01)
    }
    func testMergeSortsNewestFirstAndLimits() {
        func ev(_ id: String, _ t: Double) -> CamEvent {
            CamEvent(id: id, cameraID: "camera.front", cameraName: "Front", title: "Person",
                     date: Date(timeIntervalSince1970: t), imagePath: nil, isRing: false)
        }
        XCTAssertEqual(CamEvent.merge([[ev("a", 1), ev("b", 3)], [ev("c", 2), ev("a", 1)]], limit: 2).map(\.id), ["b", "c"])
    }
}

final class SocketTests: XCTestCase {
    func parse(_ s: String) -> HAMessage { HAMessage.parse(Data(s.utf8)) }

    func testParsesHandshakeAndResults() {
        XCTAssertEqual(parse(#"{"type":"auth_required","ha_version":"2026.12.2"}"#), .authRequired)
        XCTAssertEqual(parse(#"{"type":"auth_ok"}"#), .authOK)
        XCTAssertEqual(parse(#"{"type":"auth_invalid","message":"no"}"#), .authInvalid("no"))
        XCTAssertEqual(parse(#"{"id":3,"type":"result","success":true,"result":{"url":"/x"}}"#),
                       .result(id: 3, value: .object(["url": .string("/x")])))
        XCTAssertEqual(parse(#"{"id":4,"type":"result","success":false,"error":{"code":"x","message":"bad"}}"#),
                       .failure(id: 4, message: "bad"))
        XCTAssertEqual(parse(#"{"id":5,"type":"pong"}"#), .result(id: 5, value: .null))
        XCTAssertEqual(parse("junk"), .other)
    }
    func testTracksEntityChanges() {
        var t = EntityTracker()
        func event(_ s: String) -> JSONValue { try! JSONValue(data: Data(s.utf8)) }
        XCTAssertEqual(t.apply(event(#"{"a":{"binary_sensor.v":{"s":"off","a":{},"lc":1.5}}}"#)), [])
        XCTAssertEqual(t.apply(event(#"{"c":{"binary_sensor.v":{"+":{"s":"on","lc":2.5}}}}"#)),
                       [EntityChange(entityID: "binary_sensor.v", old: "off", new: "on")])
        XCTAssertEqual(t.apply(event(#"{"c":{"binary_sensor.v":{"+":{"a":{"icon":"x"}}}}}"#)), [])
        XCTAssertEqual(t.apply(event(#"{"r":["binary_sensor.v"]}"#)), [])
        XCTAssertEqual(t.apply(event(#"{"a":{"binary_sensor.v":{"s":"on","a":{}}}}"#)), [])
    }
    func testCommandEncodesIntegersWithoutDecimals() throws {
        let d = try HAMessage.command(id: 7, type: "frigate/events/get", fields: ["limit": .int(5), "cameras": .array([.string("front")])])
        let s = String(decoding: d, as: UTF8.self)
        XCTAssertTrue(s.contains(#""id":7"#), s)
        XCTAssertTrue(s.contains(#""limit":5"#), s)
        XCTAssertFalse(s.contains("5.0"), s)
    }
}

final class AlertTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1000)
    func change(_ old: String?, _ new: String) -> EntityChange { .init(entityID: "binary_sensor.v", old: old, new: new) }

    func testOnlyARealOffToOnAlerts() {
        var g = AlertGate()
        XCTAssertFalse(g.shouldAlert(change("unavailable", "on"), now: t0))
        XCTAssertFalse(g.shouldAlert(change(nil, "on"), now: t0))
        XCTAssertFalse(g.shouldAlert(change("on", "off"), now: t0))
        XCTAssertTrue(g.shouldAlert(change("off", "on"), now: t0))
    }
    func testRepeatPressesWithinCooldownAreQuiet() {
        var g = AlertGate(cooldown: 15)
        XCTAssertTrue(g.shouldAlert(change("off", "on"), now: t0))
        XCTAssertFalse(g.shouldAlert(change("off", "on"), now: t0.addingTimeInterval(14)))
        XCTAssertTrue(g.shouldAlert(change("off", "on"), now: t0.addingTimeInterval(30)))
    }
}

final class MissedRingTests: XCTestCase {
    let heard = Date(timeIntervalSince1970: 10_000)
    func ring(_ offset: TimeInterval, _ camera: String = "camera.front") -> CamEvent {
        CamEvent(id: "\(camera)\(offset)", cameraID: camera, cameraName: "Front", title: "Doorbell rang", date: heard.addingTimeInterval(offset), imagePath: nil, isRing: true)
    }

    func testRingAfterTheLastSignOfLifeIsMissed() {
        // The connection died silently in a tunnel and was only noticed later.
        XCTAssertEqual(MissedRing.latest([ring(-600), ring(4), ring(9)], lastHeard: heard, alerted: [:], now: heard.addingTimeInterval(40))?.date, ring(9).date)
    }
    func testRingAlreadyShownIsNotRepeated() {
        let shown = ["camera.front": heard]
        XCTAssertNil(MissedRing.latest([ring(-0.4)], lastHeard: heard, alerted: shown, now: heard.addingTimeInterval(40)))
        XCTAssertNotNil(MissedRing.latest([ring(-0.4), ring(30)], lastHeard: heard, alerted: shown, now: heard.addingTimeInterval(40)))
        XCTAssertNotNil(MissedRing.latest([ring(1, "camera.back")], lastHeard: heard, alerted: shown, now: heard.addingTimeInterval(40)))
    }
    func testOldRingsAreNotReplayed() {
        XCTAssertNil(MissedRing.latest([ring(-60)], lastHeard: heard, alerted: [:], now: heard.addingTimeInterval(10)))
        XCTAssertNil(MissedRing.latest([ring(10)], lastHeard: heard, alerted: [:], now: heard.addingTimeInterval(900)))
    }
}

final class SetupTests: XCTestCase {
    let settings = AppSettings(server: ServerConfig(baseURL: URL(string: "https://ha.example.com")!, token: "abc"),
                               cameras: [CameraSetup(entityID: "camera.front", name: "Front", frigateCamera: "front",
                                                     frigateInstance: "frigate", alertSensors: ["binary_sensor.x"], canStream: true),
                                         CameraSetup(entityID: "camera.back", name: "Back", frigateCamera: nil,
                                                     frigateInstance: nil, alertSensors: [], canStream: false)])

    func testSetupCodeRoundTripsEvenWithPastedWhitespace() throws {
        let code = SetupCode.make(settings, first: "camera.back")
        let back = try XCTUnwrap(SetupCode.read("  \(code)\n"))
        XCTAssertEqual(back.server, settings.server)
        XCTAssertEqual(back.cameras.map(\.entityID), ["camera.back", "camera.front"])
    }
    func testBadSetupCodesAreRejected() {
        XCTAssertNil(SetupCode.read(""))
        XCTAssertNil(SetupCode.read("camglance1:%%%"))
        XCTAssertNil(SetupCode.read("hello"))
    }
    func testFindsAppGroupsInsideASignedProfile() {
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict><key>Entitlements</key><dict>
        <key>com.apple.security.application-groups</key><array><string>group.b</string><string>group.a</string></array>
        </dict></dict></plist>
        """
        var blob = Data([0x30, 0x82, 0x00, 0xff]); blob.append(Data(plist.utf8)); blob.append(Data([0xa0, 0x00, 0x01]))
        XCTAssertEqual(ProvisioningProfile.appGroups(in: blob), ["group.a", "group.b"])
        XCTAssertEqual(ProvisioningProfile.appGroups(in: Data([1, 2, 3])), [])
    }
}
