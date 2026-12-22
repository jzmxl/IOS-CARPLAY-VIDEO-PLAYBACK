import Foundation

public struct CameraSetup: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var entityID: String
    public var name: String
    public var frigateCamera: String?
    public var frigateInstance: String?
    public var alertSensors: [String]
    public var canStream: Bool
    public var id: String { entityID }

    public init(entityID: String, name: String, frigateCamera: String?, frigateInstance: String?,
                alertSensors: [String], canStream: Bool) {
        self.entityID = entityID
        self.name = name
        self.frigateCamera = frigateCamera
        self.frigateInstance = frigateInstance
        self.alertSensors = alertSensors
        self.canStream = canStream
    }
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var server: ServerConfig
    public var cameras: [CameraSetup]

    public init(server: ServerConfig, cameras: [CameraSetup]) {
        self.server = server
        self.cameras = cameras
    }

    public func camera(watching sensor: String) -> CameraSetup? {
        cameras.first { $0.alertSensors.contains(sensor) }
    }
}

public struct HAState: Equatable, Sendable {
    public var entityID: String
    public var state: String
    public var name: String
    public var lastChanged: Date?
    public var frigateCamera: String?
    public var frigateInstance: String?
    public var supportsStream: Bool

    public var isAvailable: Bool { state != "unavailable" && state != "unknown" }

    public static func decodeList(_ data: Data) throws -> [HAState] {
        guard let list = try JSONValue(data: data).arrayValue else {
            throw DecodingError.dataCorrupted(.init(codingPath: [], debugDescription: "Expected a list of states"))
        }
        return list.compactMap { item in
            guard let id = item["entity_id"]?.stringValue, let state = item["state"]?.stringValue else { return nil }
            let a = item["attributes"]
            return HAState(entityID: id, state: state, name: a?["friendly_name"]?.stringValue ?? id,
                           lastChanged: item["last_changed"]?.stringValue.flatMap(HADate.parse),
                           frigateCamera: a?["camera_name"]?.stringValue, frigateInstance: a?["client_id"]?.stringValue,
                           supportsStream: ((a?["supported_features"]?.intValue ?? 0) & 2) != 0)
        }
    }
}

public enum HADate {
    /// Home Assistant sends up to six fraction digits, which ISO8601DateFormatter does not reliably accept.
    public static func parse(_ text: String) -> Date? {
        var whole = text, fraction = 0.0
        if let dot = text.firstIndex(of: ".") {
            let rest = text[text.index(after: dot)...]
            let digits = rest.prefix(while: \.isNumber)
            fraction = Double("0." + digits) ?? 0
            whole = String(text[..<dot]) + rest.dropFirst(digits.count)
        }
        return ISO8601DateFormatter().date(from: whole)?.addingTimeInterval(fraction)
    }
}

public struct CameraCandidate: Equatable, Identifiable, Sendable {
    public var camera: CameraSetup
    public var isAvailable: Bool
    public var suggested: Bool
    public var id: String { camera.entityID }
}

public enum CameraCatalog {
    static let streamSuffixes = ["_snapshots_fluent", "_snapshots_clear", "_snapshots_sub", "_snapshots_main",
                                 "_fluent", "_clear", "_balanced", "_sub", "_main"]
    static let bellSuffixes = ["_visitor", "_ding", "_ring", "_button_pressed", "_doorbell_pressed"]

    public static func isBell(_ sensor: String) -> Bool { bellSuffixes.contains { sensor.hasSuffix($0) } }

    public static func discover(_ states: [HAState]) -> [CameraCandidate] {
        let sensors = Set(states.map(\.entityID).filter { $0.hasPrefix("binary_sensor.") })
        let found: [CameraCandidate] = states.filter { $0.entityID.hasPrefix("camera.") }.map { s in
            let object = String(s.entityID.dropFirst("camera.".count))
            let suffix = streamSuffixes.first { object.hasSuffix($0) }
            let base = suffix.map { String(object.dropLast($0.count)) } ?? object
            var alerts = bellSuffixes.map { "binary_sensor.\(base)\($0)" }.filter(sensors.contains)
            if alerts.isEmpty, let f = s.frigateCamera, sensors.contains("binary_sensor.\(f)_person_occupancy") {
                alerts = ["binary_sensor.\(f)_person_occupancy"]
            }
            let setup = CameraSetup(entityID: s.entityID, name: s.name, frigateCamera: s.frigateCamera,
                                    frigateInstance: s.frigateInstance, alertSensors: alerts, canStream: s.supportsStream)
            return CameraCandidate(camera: setup, isAvailable: s.isAvailable,
                                   suggested: s.isAvailable && !alerts.isEmpty && s.supportsStream)
        }
        return found.sorted { rank($0) < rank($1) }
    }

    private static func rank(_ c: CameraCandidate) -> (Int, String) {
        let tier: Int
        if !c.isAvailable { tier = 4 }
        else if c.suggested && c.camera.alertSensors.contains(where: isBell) { tier = 0 }
        else if c.suggested { tier = 1 }
        else if !c.camera.alertSensors.isEmpty { tier = 2 }
        else { tier = 3 }
        return (tier, c.camera.name.lowercased())
    }
}
