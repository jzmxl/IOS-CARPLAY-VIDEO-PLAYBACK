import ActivityKit
import Foundation

struct DriveAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var cameraName: String
        var eventDate: Date?
        /// Used when the app and widget share storage.
        var imageFile: String?
        /// Used when they don't.
        var tinyImage: Data?
        var isAlert: Bool
        var isConnected: Bool
    }
}
