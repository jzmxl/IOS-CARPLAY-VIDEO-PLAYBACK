import Foundation
import os

/// In-memory + on-disk diagnostic log. Every line also goes to the unified log
/// (subsystem "com.driveplay"), so you can watch it live in Console.app on your Mac
/// with the iPhone connected: filter on "subsystem:com.driveplay".
@MainActor
final class DiagnosticsLog: ObservableObject {
    static let shared = DiagnosticsLog()

    struct Entry: Identifiable {
        let id = UUID()
        let date: Date
        let category: String
        let message: String
        let isError: Bool
    }

    @Published private(set) var entries: [Entry] = []
    private let maxEntries = 2000
    private let fileURL: URL

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        fileURL = docs.appendingPathComponent("driveplay-diagnostics.log")
        try? FileManager.default.removeItem(at: fileURL) // one log per launch
    }

    nonisolated static func log(_ category: String, _ message: String, error: Bool = false) {
        let logger = Logger(subsystem: "com.driveplay", category: category)
        if error { logger.error("\(message, privacy: .public)") } else { logger.info("\(message, privacy: .public)") }
        Task { @MainActor in shared.append(category: category, message: message, error: error) }
    }

    private func append(category: String, message: String, error: Bool) {
        let e = Entry(date: Date(), category: category, message: message, isError: error)
        entries.append(e)
        if entries.count > maxEntries { entries.removeFirst(entries.count - maxEntries) }
        let line = "\(Self.formatter.string(from: e.date)) [\(category)]\(error ? " ERROR" : "") \(message)\n"
        if let data = line.data(using: .utf8) {
            if let h = try? FileHandle(forWritingTo: fileURL) {
                h.seekToEndOfFile(); h.write(data); try? h.close()
            } else {
                try? data.write(to: fileURL)
            }
        }
    }

    /// File you can share from the Diagnostics tab (AirDrop/Files) for analysis.
    var exportURL: URL { fileURL }

    func clear() { entries.removeAll(); try? FileManager.default.removeItem(at: fileURL) }

    static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()
}

/// Short alias used throughout the app.
func dlog(_ category: String, _ message: String, error: Bool = false) {
    DiagnosticsLog.log(category, message, error: error)
}
