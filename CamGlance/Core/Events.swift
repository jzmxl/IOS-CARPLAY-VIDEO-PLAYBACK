import Foundation

public struct CamEvent: Codable, Equatable, Identifiable, Hashable, Sendable {
    public var id: String
    public var cameraID: String
    public var cameraName: String
    public var title: String
    public var date: Date
    public var imagePath: String?
    public var isRing: Bool

    public init(id: String, cameraID: String, cameraName: String, title: String, date: Date, imagePath: String?, isRing: Bool) {
        self.id = id
        self.cameraID = cameraID
        self.cameraName = cameraName
        self.title = title
        self.date = date
        self.imagePath = imagePath
        self.isRing = isRing
    }

    /// Reads a `frigate/events/get` reply, which the Frigate integration sends as JSON text inside the reply.
    public static func fromFrigate(_ reply: JSONValue, cameras: [CameraSetup], instance: String) -> [CamEvent] {
        var list = reply.arrayValue
        if let text = reply.stringValue { list = (try? JSONValue(data: Data(text.utf8)))?.arrayValue }
        return (list ?? []).compactMap { e in
            guard let id = e["id"]?.stringValue, let start = e["start_time"]?.doubleValue, let name = e["camera"]?.stringValue,
                  let cam = cameras.first(where: { $0.frigateCamera == name && $0.frigateInstance == instance }) else { return nil }
            var title = (e["label"]?.stringValue ?? "Motion").replacingOccurrences(of: "_", with: " ").capitalized
            if let who = e["sub_label"]?.stringValue ?? e["sub_label"]?.arrayValue?.first?.stringValue { title += " · \(who)" }
            let image = e["has_snapshot"]?.boolValue == true ? HARequests.eventImagePath(id: id, instance: instance) : nil
            return CamEvent(id: id, cameraID: cam.entityID, cameraName: cam.name, title: title,
                            date: Date(timeIntervalSince1970: start), imagePath: image, isRing: false)
        }
    }

    /// Finds doorbell presses in Home Assistant history. Only a real off-to-on change counts.
    public static func fromHistory(_ reply: JSONValue, cameras: [CameraSetup]) -> [CamEvent] {
        (reply.arrayValue ?? []).flatMap { series -> [CamEvent] in
            let rows = series.arrayValue ?? []
            guard let sensor = rows.first?["entity_id"]?.stringValue,
                  let cam = cameras.first(where: { $0.alertSensors.contains(sensor) }) else { return [] }
            return zip(rows, rows.dropFirst()).compactMap { before, now in
                guard before["state"]?.stringValue == "off", now["state"]?.stringValue == "on",
                      let date = now["last_changed"]?.stringValue.flatMap(HADate.parse) else { return nil }
                return CamEvent(id: "\(sensor)-\(date.timeIntervalSince1970)", cameraID: cam.entityID, cameraName: cam.name,
                                title: "Doorbell rang", date: date, imagePath: nil, isRing: true)
            }
        }
    }

    public static func merge(_ lists: [[CamEvent]], limit: Int) -> [CamEvent] {
        var seen = Set<String>()
        let unique = lists.joined().filter { seen.insert($0.id).inserted }
        return Array(unique.sorted { $0.date > $1.date }.prefix(limit))
    }
}

/// Finds a doorbell press that happened while the connection was down.
public enum MissedRing {
    /// - Parameters:
    ///   - lastHeard: when Home Assistant last sent anything. A dead connection is often noticed much later.
    ///   - alerted: when each camera's bell was last shown, so a ring seen just before the drop isn't repeated.
    public static func latest(_ rings: [CamEvent], lastHeard: Date, alerted: [String: Date], now: Date) -> CamEvent? {
        rings.filter { ring in
            guard ring.date > lastHeard.addingTimeInterval(-5), now.timeIntervalSince(ring.date) < 300 else { return false }
            guard let shown = alerted[ring.cameraID] else { return true }
            return ring.date > shown.addingTimeInterval(5)
        }.max { $0.date < $1.date }
    }
}
