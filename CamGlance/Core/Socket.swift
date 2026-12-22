import Foundation

public enum HAMessage: Equatable, Sendable {
    case authRequired, authOK, authInvalid(String)
    case result(id: Int, value: JSONValue), failure(id: Int, message: String), event(id: Int, value: JSONValue)
    case other

    public static func parse(_ data: Data) -> HAMessage {
        guard let m = try? JSONValue(data: data), let type = m["type"]?.stringValue else { return .other }
        let id = m["id"]?.intValue
        switch (type, id) {
        case ("auth_required", _): return .authRequired
        case ("auth_ok", _): return .authOK
        case ("auth_invalid", _): return .authInvalid(m["message"]?.stringValue ?? "")
        case ("result", let id?):
            if m["success"]?.boolValue == true { return .result(id: id, value: m["result"] ?? .null) }
            return .failure(id: id, message: m["error"]?["message"]?.stringValue ?? "Home Assistant refused the request")
        case ("pong", let id?): return .result(id: id, value: .null)
        case ("event", let id?): return .event(id: id, value: m["event"] ?? .null)
        default: return .other
        }
    }

    public static func command(id: Int, type: String, fields: [String: JSONValue]) throws -> Data {
        var body = fields
        body["id"] = .int(id)
        body["type"] = .string(type)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return try encoder.encode(JSONValue.object(body))
    }
}

public struct EntityChange: Equatable, Sendable {
    public var entityID: String
    public var old: String?
    public var new: String

    public init(entityID: String, old: String?, new: String) {
        self.entityID = entityID
        self.old = old
        self.new = new
    }
}

/// Follows `subscribe_entities`, which sends full states first ("a"), then changes ("c") and removals ("r").
public struct EntityTracker: Sendable {
    private var states: [String: String] = [:]

    public init() {}

    public mutating func apply(_ event: JSONValue) -> [EntityChange] {
        for (id, value) in event["a"]?.objectValue ?? [:] { states[id] = value["s"]?.stringValue }
        for id in event["r"]?.arrayValue ?? [] { if let id = id.stringValue { states[id] = nil } }
        var changes: [EntityChange] = []
        for (id, value) in event["c"]?.objectValue ?? [:] {
            guard let new = value["+"]?["s"]?.stringValue else { continue }
            if states[id] != new { changes.append(EntityChange(entityID: id, old: states[id], new: new)) }
            states[id] = new
        }
        return changes
    }
}

/// Decides whether a sensor change deserves an alert. A sensor that comes back from "unavailable" is not a ring.
public struct AlertGate: Sendable {
    private var last: [String: Date] = [:]
    private let cooldown: TimeInterval

    public init(cooldown: TimeInterval = 15) { self.cooldown = cooldown }

    public mutating func shouldAlert(_ change: EntityChange, now: Date) -> Bool {
        guard change.old == "off", change.new == "on" else { return false }
        if let previous = last[change.entityID], now.timeIntervalSince(previous) < cooldown { return false }
        last[change.entityID] = now
        return true
    }
}
