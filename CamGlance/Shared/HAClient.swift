import Foundation

enum HAError: LocalizedError, Equatable {
    case unauthorised, notFound, http(Int), redirected(String), notHomeAssistant, timedOut, notAnImage, disconnected, refused(String)

    var errorDescription: String? {
        switch self {
        case .unauthorised: return "Home Assistant didn't accept the access token."
        case .notFound: return "Home Assistant doesn't have that camera or picture."
        case .http(let code): return "Home Assistant answered with error \(code)."
        case .redirected(let host): return "The address sent us to \(host) instead, which may be a login page. Your token was not sent there."
        case .notHomeAssistant: return "That address answered, but it isn't Home Assistant."
        case .timedOut: return "Home Assistant took too long to answer."
        case .notAnImage: return "The camera didn't return a picture. It may be offline."
        case .disconnected: return "The connection to Home Assistant dropped."
        case .refused(let why): return why
        }
    }
}

func withTimeout<T: Sendable>(_ seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw HAError.timedOut
        }
        defer { group.cancelAll() }
        return try await group.next()!
    }
}

private final class RedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private(set) var blockedHost: String?

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url, HARequests.mayFollowRedirect(from: from, to: to) else {
            blockedHost = request.url?.host ?? "another address"
            return completionHandler(nil)
        }
        completionHandler(request)
    }
}

/// Plain requests to Home Assistant.
struct HAClient: Sendable {
    let server: ServerConfig

    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.waitsForConnectivity = false
        c.timeoutIntervalForResource = 20
        return URLSession(configuration: c)
    }()

    func data(_ request: URLRequest) async throws -> Data {
        let redirects = RedirectGuard()
        let (data, response) = try await Self.session.data(for: request, delegate: redirects)
        if let host = redirects.blockedHost { throw HAError.redirected(host) }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200..<300: return data
        case 401, 403: throw HAError.unauthorised
        case 404: throw HAError.notFound
        case let code: throw HAError.http(code)
        }
    }

    func states() async throws -> [HAState] {
        let data = try await data(HARequests.states(server))
        do { return try HAState.decodeList(data) } catch { throw HAError.notHomeAssistant }
    }

    /// Returns a shrunken JPEG and keeps it as the camera's latest picture.
    func snapshot(_ camera: CameraSetup, width: Int = 800) async throws -> Data {
        let raw = try await data(HARequests.snapshot(server, camera: camera.entityID, width: width))
        guard let jpeg = ImageTools.jpeg(raw, maxPixels: width) else { throw HAError.notAnImage }
        SharedStore.saveImage(jpeg, name: SharedStore.latestImageName(camera: camera.entityID))
        return jpeg
    }

    func image(path: String, maxPixels: Int) async throws -> Data {
        guard let jpeg = ImageTools.jpeg(try await data(HARequests.path(server, path)), maxPixels: maxPixels) else { throw HAError.notAnImage }
        return jpeg
    }
}
