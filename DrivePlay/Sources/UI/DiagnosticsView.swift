import SwiftUI

struct DiagnosticsView: View {
    @ObservedObject private var probe = CapabilityProbe.shared
    @ObservedObject private var log = DiagnosticsLog.shared
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                Section("Signing & entitlements") { rows(probe.signing) }
                Section("Connections (refresh while in the car)") { rows(probe.connections) }
                Section("What to test in the car") {
                    Text(Self.checklist).font(.footnote).foregroundStyle(.secondary)
                }
                Section("Log (\(log.entries.count))") {
                    ForEach(log.entries.reversed()) { e in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(DiagnosticsLog.formatter.string(from: e.date))  \(e.category)")
                                .font(.caption2.monospaced()).foregroundStyle(.secondary)
                            Text(e.message).font(.caption.monospaced())
                                .foregroundStyle(e.isError ? .red : .primary).textSelection(.enabled)
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("Diagnostics")
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { probe.refresh(); dlog("diag", probe.report()) } label: { Image(systemName: "arrow.clockwise") }
                    ShareLink(item: log.exportURL) { Image(systemName: "square.and.arrow.up") }
                    Button {
                        UIPasteboard.general.string = probe.report() + "\n\nLOG\n" +
                            log.entries.map { "\(DiagnosticsLog.formatter.string(from: $0.date)) [\($0.category)] \($0.message)" }.joined(separator: "\n")
                        copied = true
                    } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                }
            }
            .onAppear { probe.refresh() }
        }
    }

    @ViewBuilder private func rows(_ rows: [CapabilityProbe.Row]) -> some View {
        ForEach(rows) { r in
            HStack(alignment: .firstTextBaseline) {
                Circle().fill(color(r.status)).frame(width: 8, height: 8)
                Text(r.label).font(.subheadline)
                Spacer()
                Text(r.value).font(.caption.monospaced()).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
            }
        }
    }

    private func color(_ s: CapabilityProbe.Row.Status) -> Color {
        switch s { case .ok: .green; case .warn: .orange; case .bad: .red; case .info: .gray }
    }

    static let checklist = """
    1. Park, connect wireless CarPlay, open DrivePlay on the iPhone.
    2. Play an MP4 from Library, go to Player, tap the AirPlay button.
    3. Note every device listed (screenshot it). Is the car listed as a video destination?
    4. If yes, select it: "AVPlayer external playback" should turn ACTIVE and video should appear on the car display.
    5. Tap ↻ here, then Copy (or Share the log) and send it back for analysis.
    DrivePlayCarPlay build only: DrivePlay should appear on the CarPlay home screen; open it there and pick a video.
    """
}
