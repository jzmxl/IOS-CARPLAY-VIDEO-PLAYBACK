import Foundation

/// Resume positions + playback history, persisted as JSON in Application Support.
/// Keys are stable per file (relative path inside Documents) or per URL for streams.
@MainActor
final class ResumeStore: ObservableObject {
    static let shared = ResumeStore()

    struct Record: Codable, Identifiable {
        var id: String { key }
        let key: String
        var title: String
        var position: Double
        var duration: Double
        var lastPlayed: Date
        var finished: Bool
        var progress: Double { duration > 0 ? min(1, position / duration) : 0 }
    }

    @Published private(set) var records: [String: Record] = [:]
    private let url: URL

    private init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        url = dir.appendingPathComponent("history.json")
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: Record].self, from: data) {
            records = decoded
        }
    }

    static func key(for url: URL) -> String {
        guard url.isFileURL else { return url.absoluteString }
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].standardizedFileURL.path
        let p = url.standardizedFileURL.path
        return p.hasPrefix(docs) ? "file:" + String(p.dropFirst(docs.count)) : p
    }

    func position(for url: URL) -> Double? {
        guard let r = records[Self.key(for: url)], !r.finished else { return nil }
        return r.position
    }

    func recordOpened(url: URL, title: String) {
        let k = Self.key(for: url)
        var r = records[k] ?? Record(key: k, title: title, position: 0, duration: 0, lastPlayed: Date(), finished: false)
        r.title = title
        r.lastPlayed = Date()
        r.finished = false
        records[k] = r
        persist()
    }

    func save(position: Double, duration: Double, for url: URL) {
        let k = Self.key(for: url)
        guard var r = records[k] else { return }
        r.position = position
        if duration > 0 { r.duration = duration }
        // Treat the last 3% (credits) as finished, like Apple TV.
        if r.duration > 0, position / r.duration > 0.97 { r.finished = true }
        records[k] = r
        persist()
    }

    func markFinished(_ url: URL) {
        let k = Self.key(for: url)
        records[k]?.finished = true
        persist()
    }

    var continueWatching: [Record] {
        records.values.filter { !$0.finished && $0.position > 5 }.sorted { $0.lastPlayed > $1.lastPlayed }
    }

    var history: [Record] { records.values.sorted { $0.lastPlayed > $1.lastPlayed } }

    func clearHistory() { records.removeAll(); persist() }

    private func persist() {
        if let data = try? JSONEncoder().encode(records) { try? data.write(to: url, options: .atomic) }
    }
}
