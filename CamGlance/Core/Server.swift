import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum ServerAddressError: Error, Equatable, LocalizedError {
    case empty, invalid, insecure(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return "Enter your Home Assistant address."
        case .invalid: return "That doesn't look like a web address. Try something like https://ha.example.com"
        case .insecure(let host): return "Use https:// for \(host). Plain http would send your token unprotected over the internet."
        }
    }
}

public enum ServerAddress {
    /// Turns what someone types into a base URL. Plain http is only allowed on private networks.
    public static func normalise(_ text: String) throws -> URL {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ServerAddressError.empty }
        guard !trimmed.contains(where: \.isWhitespace) else { throw ServerAddressError.invalid }
        let hasScheme = trimmed.contains("://")
        guard var parts = URLComponents(string: hasScheme ? trimmed : "https://" + trimmed),
              let host = parts.host, !host.isEmpty, let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { throw ServerAddressError.invalid }
        let isPrivate = isPrivateHost(host)
        if scheme == "http" && !isPrivate { throw ServerAddressError.insecure(host) }
        parts.scheme = hasScheme ? scheme : (isPrivate ? "http" : "https")
        parts.path = ""
        parts.query = nil
        parts.fragment = nil
        parts.user = nil
        parts.password = nil
        guard let url = parts.url else { throw ServerAddressError.invalid }
        return url
    }

    static func isPrivateHost(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if h.contains(":") { return h == "::1" || h.hasPrefix("fe80:") || h.hasPrefix("fc") || h.hasPrefix("fd") }
        if h == "localhost" || h.hasSuffix(".local") || h.hasSuffix(".home.arpa") || !h.contains(".") { return true }
        let octets = h.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        guard octets.count == 4, let a = octets[0], let b = octets[1], octets[2] != nil, octets[3] != nil else { return false }
        // 100.64.0.0/10 is what Tailscale and similar private networks use.
        return a == 10 || a == 127 || (a == 192 && b == 168) || (a == 172 && (16...31).contains(b))
            || (a == 100 && (64...127).contains(b))
    }
}

public struct ServerConfig: Codable, Equatable, Sendable {
    public var baseURL: URL
    public var token: String

    public init(baseURL: URL, token: String) {
        self.baseURL = baseURL
        self.token = token
    }

    public var webSocketURL: URL {
        var c = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        c.scheme = c.scheme == "http" ? "ws" : "wss"
        c.path = "/api/websocket"
        return c.url!
    }

    /// Resolves a path such as "/api/hls/…" that Home Assistant returned.
    public func url(path: String) -> URL? { URL(string: path, relativeTo: baseURL)?.absoluteURL }
}

public enum HARequests {
    public static func states(_ s: ServerConfig) -> URLRequest { get(s, "/api/states") }

    public static func snapshot(_ s: ServerConfig, camera: String, width: Int) -> URLRequest {
        get(s, "/api/camera_proxy/\(camera)?width=\(width)&height=\(width * 9 / 16)")
    }

    public static func history(_ s: ServerConfig, entities: [String], since: Date) -> URLRequest {
        let start = ISO8601DateFormatter().string(from: since)
        return get(s, "/api/history/period/\(start)?filter_entity_id=\(entities.joined(separator: ","))&minimal_response&no_attributes")
    }

    public static func path(_ s: ServerConfig, _ path: String) -> URLRequest { get(s, path) }

    public static func eventImagePath(id: String, instance: String) -> String {
        let prefix = instance == "frigate" ? "/api/frigate" : "/api/frigate/\(instance)"
        return "\(prefix)/notifications/\(id)/thumbnail.jpg"
    }

    /// The token must never follow a redirect to another host, or to plain http.
    public static func mayFollowRedirect(from: URL, to: URL) -> Bool {
        from.host?.lowercased() == to.host?.lowercased() && !(from.scheme == "https" && to.scheme != "https")
    }

    private static func get(_ s: ServerConfig, _ path: String) -> URLRequest {
        var r = URLRequest(url: s.url(path: path) ?? s.baseURL)
        r.setValue("Bearer \(s.token)", forHTTPHeaderField: "Authorization")
        r.cachePolicy = .reloadIgnoringLocalCacheData
        r.timeoutInterval = 12
        return r
    }
}
