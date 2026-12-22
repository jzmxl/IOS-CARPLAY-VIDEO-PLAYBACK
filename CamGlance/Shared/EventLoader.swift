import Foundation

enum EventLoader {
    /// Frigate events plus doorbell presses. One source failing doesn't hide the other.
    static func recent(_ settings: AppSettings, cameras: [CameraSetup]? = nil, limit: Int) async throws -> [CamEvent] {
        let cams = cameras ?? settings.cameras
        async let frigate = Self.frigate(settings, cams, limit)
        async let rings = Self.rings(settings, cams)
        var lists: [[CamEvent]] = []
        var firstError: Error?
        do { lists.append(try await frigate) } catch { firstError = error }
        do { lists.append(try await rings) } catch { firstError = firstError ?? error }
        if lists.isEmpty, let firstError { throw firstError }
        return CamEvent.merge(lists, limit: limit)
    }

    private static func frigate(_ settings: AppSettings, _ cams: [CameraSetup], _ limit: Int) async throws -> [CamEvent] {
        let instances = Set(cams.compactMap { $0.frigateCamera == nil ? nil : $0.frigateInstance })
        guard !instances.isEmpty else { return [] }
        let socket = HASocket(server: settings.server)
        try await socket.connect()
        defer { Task { await socket.close() } }
        var found: [[CamEvent]] = []
        for instance in instances {
            let names = cams.filter { $0.frigateInstance == instance }.compactMap(\.frigateCamera)
            let reply = try await socket.command("frigate/events/get", ["instance_id": .string(instance), "limit": .int(limit),
                                                                       "cameras": .array(names.map(JSONValue.string))])
            found.append(CamEvent.fromFrigate(reply, cameras: cams, instance: instance))
        }
        return CamEvent.merge(found, limit: limit)
    }

    static func rings(_ settings: AppSettings, _ cams: [CameraSetup], hours: Double = 24) async throws -> [CamEvent] {
        let bells = cams.flatMap(\.alertSensors).filter(CameraCatalog.isBell)
        guard !bells.isEmpty else { return [] }
        let request = HARequests.history(settings.server, entities: bells, since: Date().addingTimeInterval(-hours * 3600))
        let data = try await HAClient(server: settings.server).data(request)
        return CamEvent.fromHistory(try JSONValue(data: data), cameras: cams)
    }
}
