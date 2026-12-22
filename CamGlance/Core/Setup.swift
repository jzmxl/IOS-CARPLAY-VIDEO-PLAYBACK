import Foundation

/// Carries the settings to a widget by copy and paste, for when signing removed the shared app group.
public enum SetupCode {
    private static let prefix = "camglance1:"

    public static func make(_ settings: AppSettings, first cameraID: String? = nil) -> String {
        var s = settings
        if let i = s.cameras.firstIndex(where: { $0.entityID == cameraID }) { s.cameras.insert(s.cameras.remove(at: i), at: 0) }
        return prefix + ((try? JSONEncoder().encode(s)) ?? Data()).base64EncodedString()
    }

    public static func read(_ text: String) -> AppSettings? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(prefix), let d = Data(base64Encoded: String(t.dropFirst(prefix.count))) else { return nil }
        return try? JSONDecoder().decode(AppSettings.self, from: d)
    }
}

/// Signing services rename app groups, so the real names are read from the profile they embed.
public enum ProvisioningProfile {
    public static func appGroups(in data: Data) -> [String] {
        guard let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound),
                                                                      format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any],
              let groups = entitlements["com.apple.security.application-groups"] as? [String] else { return [] }
        return groups.sorted()
    }
}
