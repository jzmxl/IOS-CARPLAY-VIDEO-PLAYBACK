import Foundation

/// One connection to Home Assistant's live API.
actor HASocket {
    private let server: ServerConfig
    private var task: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var nextID = 1
    /// When Home Assistant last sent anything.
    private(set) var lastHeard: Date?
    private var waiting: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var streams: [Int: AsyncThrowingStream<JSONValue, Error>.Continuation] = [:]

    init(server: ServerConfig) { self.server = server }

    func connect() async throws {
        let task = URLSession.shared.webSocketTask(with: server.webSocketURL)
        task.maximumMessageSize = 16 * 1024 * 1024
        self.task = task
        task.resume()
        do {
            try await withTimeout(12) { [token = server.token] in
                guard try await Self.receive(task) == .authRequired else { throw HAError.notHomeAssistant }
                let auth = try JSONEncoder().encode(["type": "auth", "access_token": token])
                try await task.send(.string(String(decoding: auth, as: UTF8.self)))
                switch try await Self.receive(task) {
                case .authOK: return
                case .authInvalid: throw HAError.unauthorised
                default: throw HAError.notHomeAssistant
                }
            }
        } catch {
            task.cancel()
            throw error
        }
        reader = Task { [weak self] in
            do {
                while true { await self?.handle(try await Self.receive(task)) }
            } catch { await self?.fail(HAError.disconnected) }
        }
    }

    func command(_ type: String, _ fields: [String: JSONValue] = [:], timeout: Double = 12) async throws -> JSONValue {
        guard let task else { throw HAError.disconnected }
        let id = takeID()
        let text = String(decoding: try HAMessage.command(id: id, type: type, fields: fields), as: UTF8.self)
        let timer = Task {
            try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            self.finish(id, .failure(HAError.timedOut))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            Task {
                do { try await task.send(.string(text)) } catch { self.finish(id, .failure(HAError.disconnected)) }
            }
        }
    }

    /// Live state changes for the given entities. Works for non-admin users, unlike trigger subscriptions.
    func subscribe(entities: [String]) async throws -> AsyncThrowingStream<JSONValue, Error> {
        let id = nextID
        let (stream, continuation) = AsyncThrowingStream<JSONValue, Error>.makeStream()
        streams[id] = continuation
        _ = try await command("subscribe_entities", ["entity_ids": .array(entities.map(JSONValue.string))])
        return stream
    }

    func close() {
        fail(HAError.disconnected)
    }

    private func takeID() -> Int {
        defer { nextID += 1 }
        return nextID
    }

    private static func receive(_ task: URLSessionWebSocketTask) async throws -> HAMessage {
        // receive() ignores cancellation, so a timeout has to close the socket to end the wait.
        let message = try await withTaskCancellationHandler { try await task.receive() } onCancel: { task.cancel() }
        switch message {
        case .string(let s): return HAMessage.parse(Data(s.utf8))
        case .data(let d): return HAMessage.parse(d)
        @unknown default: return .other
        }
    }

    private func handle(_ message: HAMessage) {
        lastHeard = Date()
        switch message {
        case .result(let id, let value): finish(id, .success(value))
        case .failure(let id, let why): finish(id, .failure(HAError.refused(why)))
        case .event(let id, let value): streams[id]?.yield(value)
        default: break
        }
    }

    private func finish(_ id: Int, _ result: Result<JSONValue, Error>) {
        waiting.removeValue(forKey: id)?.resume(with: result)
    }

    private func fail(_ error: Error) {
        reader?.cancel()
        task?.cancel(with: .goingAway, reason: nil)
        task = nil
        for c in waiting.values { c.resume(throwing: error) }
        waiting = [:]
        for s in streams.values { s.finish(throwing: error) }
        streams = [:]
    }
}
