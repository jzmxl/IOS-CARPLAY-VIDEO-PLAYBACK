import Foundation

/// Finds the app group this copy was really signed with. AppDB, AltStore and others rename it.
enum AppGroup {
    static let preferred = "group.com.camglance.app"

    static let containerURL: URL? = {
        var names = (Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String]) ?? []
        if let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
           let data = try? Data(contentsOf: url) {
            names += ProvisioningProfile.appGroups(in: data)
        }
        names.append(preferred)
        for name in names {
            if let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: name) { return url }
        }
        return nil
    }()

    static var isShared: Bool { containerURL != nil }
}

/// Settings and pictures, kept where the widget can read them when signing allows it.
enum SharedStore {
    private static let folder: URL = {
        let base = AppGroup.containerURL ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var url = base.appendingPathComponent("CamGlance", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
        return url
    }()

    private static var settingsURL: URL { folder.appendingPathComponent("settings.json") }

    static func loadSettings() -> AppSettings? {
        guard let data = try? Data(contentsOf: settingsURL) else { return nil }
        return try? JSONDecoder().decode(AppSettings.self, from: data)
    }

    static func save(_ settings: AppSettings?) throws {
        guard let settings else {
            for url in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                try FileManager.default.removeItem(at: url)
            }
            return
        }
        // Readable while the phone is locked in a pocket, but not before its first unlock.
        try JSONEncoder().encode(settings).write(to: settingsURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    // MARK: Pictures

    static func imageURL(_ name: String) -> URL { folder.appendingPathComponent(name) }

    static func saveImage(_ data: Data, name: String) {
        try? data.write(to: imageURL(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func latestImageName(camera: String) -> String { "latest-\(camera).jpg" }

    static func latestImage(camera: String) -> (data: Data, date: Date)? {
        let url = imageURL(latestImageName(camera: camera))
        guard let data = try? Data(contentsOf: url),
              let date = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        return (data, date)
    }

    /// Alert pictures get a new name each time, because a Live Activity keeps showing a file it has already loaded.
    static func saveAlertImage(_ data: Data, at date: Date) -> String {
        let old = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("alert-") }.sorted()
        for name in old.dropLast(4) { try? FileManager.default.removeItem(at: imageURL(name)) }
        let name = "alert-\(Int(date.timeIntervalSince1970 * 1000)).jpg"
        saveImage(data, name: name)
        return name
    }
}
