import UIKit

/// Fetches what the widgets show. Falls back to the last picture when a camera or the network is down.
enum WidgetLoader {
    struct Camera {
        var id: String?
        var name = "CamGlance"
        var image: UIImage?
        var imageDate: Date?
        var event: CamEvent?
        var message: String?
    }

    static let setUpMessage = "Open CamGlance to set up"

    static func settings(code: String?) -> AppSettings? {
        code.flatMap(SetupCode.read) ?? SharedStore.loadSettings()
    }

    static func camera(_ settings: AppSettings?, id: String?) async -> Camera {
        guard let settings, let cam = settings.cameras.first(where: { $0.entityID == id }) ?? settings.cameras.first else {
            return Camera(message: setUpMessage)
        }
        var result = Camera(id: cam.entityID, name: cam.name)
        async let event = try? EventLoader.recent(settings, cameras: [cam], limit: 1).first
        do {
            result.image = UIImage(data: try await HAClient(server: settings.server).snapshot(cam, width: 640))
            result.imageDate = Date()
        } catch {
            if let old = SharedStore.latestImage(camera: cam.entityID) {
                result.image = UIImage(data: old.data)
                result.imageDate = old.date
            }
            result.message = (error as? HAError) == .unauthorised ? "Token not accepted" : "Can't reach the camera"
        }
        result.event = await event
        return result
    }

    static func events(_ settings: AppSettings?, limit: Int = 3) async -> (rows: [EventsTile.Row], message: String?) {
        guard let settings else { return ([], setUpMessage) }
        do {
            let events = try await EventLoader.recent(settings, limit: limit)
            let client = HAClient(server: settings.server)
            var images: [String: UIImage] = [:]
            await withTaskGroup(of: (String, UIImage?).self) { group in
                for e in events {
                    guard let path = e.imagePath else { continue }
                    group.addTask { (e.id, (try? await client.image(path: path, maxPixels: 160)).flatMap(UIImage.init(data:))) }
                }
                for await (id, image) in group { images[id] = image }
            }
            return (events.map { .init(event: $0, image: images[$0.id]) }, nil)
        } catch {
            return ([], "Can't reach Home Assistant")
        }
    }
}
