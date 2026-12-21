import AVFoundation
import UIKit

/// Answers "what is this build actually allowed to do, and what is connected?"
/// Everything here uses public API or reads files inside our own bundle.
@MainActor
final class CapabilityProbe: ObservableObject {
    static let shared = CapabilityProbe()

    struct Row: Identifiable {
        let id = UUID()
        let label: String
        let value: String
        let status: Status
        enum Status { case ok, warn, bad, info }
    }

    @Published private(set) var signing: [Row] = []
    @Published private(set) var connections: [Row] = []

    /// Set by the CarPlay scene delegate.
    @Published var carPlayConnected = false
    @Published var carPlaySupportsVideo: Bool?

    private let routeDetector = AVRouteDetector()

    private init() {
        routeDetector.isRouteDetectionEnabled = true
        let nc = NotificationCenter.default
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            let reason = (n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt).flatMap(AVAudioSession.RouteChangeReason.init)
            Task { @MainActor in
                dlog("route", "audio route changed (reason \(reason.map { "\($0.rawValue)" } ?? "?")): \(CapabilityProbe.describeRoute())")
                self?.refresh()
            }
        }
        nc.addObserver(forName: .AVRouteDetectorMultipleRoutesDetectedDidChange, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                dlog("route", "AVRouteDetector.multipleRoutesDetected = \(self?.routeDetector.multipleRoutesDetected ?? false)")
                self?.refresh()
            }
        }
        refresh()
    }

    func refresh() {
        signing = Self.signingRows()
        connections = connectionRows()
    }

    // MARK: Signing / entitlements

    /// Entitlements granted by the provisioning profile embedded by the signer (AppDB, Xcode...).
    /// iOS enforces: an entitlement in the signature but not in this profile => app will not launch.
    static func embeddedProfile() -> [String: Any]? {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let raw = try? Data(contentsOf: url),
              let start = raw.range(of: Data("<?xml".utf8)),
              let end = raw.range(of: Data("</plist>".utf8)) else { return nil }
        let plistData = raw.subdata(in: start.lowerBound..<end.upperBound)
        return (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any]
    }

    static func signingRows() -> [Row] {
        var rows: [Row] = []
        let v = ProcessInfo.processInfo.operatingSystemVersion
        rows.append(Row(label: "iOS", value: "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)", status: .info))
        let ver26_4 = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 4, patchVersion: 0))
        rows.append(Row(label: "CarPlay video API (iOS ≥ 26.4)", value: ver26_4 ? "available" : "unavailable", status: ver26_4 ? .ok : .bad))
        #if DRIVEPLAY_CARPLAY
        rows.append(Row(label: "Build variant", value: "DrivePlayCarPlay (requests carplay-video)", status: .info))
        #else
        rows.append(Row(label: "Build variant", value: "DrivePlay (sideload, no CarPlay entitlement)", status: .info))
        #endif
        rows.append(Row(label: "Bundle ID", value: Bundle.main.bundleIdentifier ?? "?", status: .info))

        guard let profile = embeddedProfile() else {
            rows.append(Row(label: "embedded.mobileprovision", value: "not found (App Store / unsigned / re-signed without profile)", status: .warn))
            return rows
        }
        rows.append(Row(label: "Profile", value: profile["Name"] as? String ?? "?", status: .info))
        if let team = (profile["TeamIdentifier"] as? [String])?.first {
            rows.append(Row(label: "Team", value: "\(profile["TeamName"] as? String ?? "") \(team)", status: .info))
        }
        if let exp = profile["ExpirationDate"] as? Date {
            let expired = exp < Date()
            rows.append(Row(label: "Profile expires", value: exp.formatted(date: .abbreviated, time: .omitted), status: expired ? .bad : .ok))
        }
        let ents = profile["Entitlements"] as? [String: Any] ?? [:]
        if let appID = ents["application-identifier"] as? String {
            rows.append(Row(label: "App ID", value: appID, status: appID.hasSuffix("*") ? .warn : .info))
        }
        for key in ["com.apple.developer.carplay-video", "com.apple.developer.carplay-audio"] {
            let granted = (ents[key] as? Bool) == true
            rows.append(Row(label: key.replacingOccurrences(of: "com.apple.developer.", with: ""),
                            value: granted ? "GRANTED by profile" : "not in profile",
                            status: granted ? .ok : .bad))
        }
        rows.append(Row(label: "All profile entitlements", value: ents.keys.sorted().joined(separator: ", "), status: .info))
        return rows
    }

    // MARK: Connections

    static func describeRoute() -> String {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .map { "\($0.portType.rawValue)(\($0.portName))" }
            .joined(separator: ", ")
    }

    private func connectionRows() -> [Row] {
        var rows: [Row] = []
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        let car = outputs.contains { $0.portType == .carAudio }
        let airplay = outputs.contains { $0.portType == .airPlay }
        rows.append(Row(label: "Audio route", value: Self.describeRoute(), status: .info))
        rows.append(Row(label: "CarPlay audio port", value: car ? "connected" : "not present", status: car ? .ok : .info))
        rows.append(Row(label: "AirPlay port active", value: airplay ? "yes" : "no", status: airplay ? .ok : .info))
        rows.append(Row(label: "Other AirPlay/video routes visible", value: routeDetector.multipleRoutesDetected ? "yes" : "no",
                        status: routeDetector.multipleRoutesDetected ? .ok : .warn))
        rows.append(Row(label: "CarPlay template scene", value: carPlayConnected ? "connected" : "not connected",
                        status: carPlayConnected ? .ok : .info))
        if let v = carPlaySupportsVideo {
            rows.append(Row(label: "Car supportsVideoPlayback", value: v ? "YES" : "NO", status: v ? .ok : .bad))
        }
        let roles = UIApplication.shared.openSessions.map { $0.role.rawValue }
        rows.append(Row(label: "Open scene sessions", value: roles.joined(separator: ", "), status: .info))
        let ext = roles.contains(UISceneSession.Role.windowExternalDisplayNonInteractive.rawValue)
        rows.append(Row(label: "External display scene", value: ext ? "connected" : "none", status: ext ? .ok : .info))
        let p = PlaybackEngine.shared
        rows.append(Row(label: "AVPlayer external playback", value: p.isExternalPlaybackActive ? "ACTIVE (video leaving the phone)" : "inactive",
                        status: p.isExternalPlaybackActive ? .ok : .info))
        return rows
    }

    /// Full text dump for the log / clipboard.
    func report() -> String {
        refresh()
        let s = signing.map { "  \($0.label): \($0.value)" }.joined(separator: "\n")
        let c = connections.map { "  \($0.label): \($0.value)" }.joined(separator: "\n")
        return "SIGNING\n\(s)\nCONNECTIONS\n\(c)"
    }
}
