import SwiftUI

struct EventsView: View {
    let settings: AppSettings
    @State private var events: [CamEvent] = []
    @State private var error: String?
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List(events) { event in
                HStack(spacing: 12) {
                    EventPicture(settings: settings, event: event).frame(width: 84, height: 60)
                    VStack(alignment: .leading) {
                        Text(event.title).font(.headline)
                        Text(event.cameraName).foregroundStyle(.secondary)
                        Text(event.date, format: .dateTime.weekday().hour().minute()).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .overlay {
                if events.isEmpty {
                    if isLoading { ProgressView() }
                    else { ContentUnavailableView(error == nil ? "No events yet" : "Couldn't load events", systemImage: "clock", description: Text(error ?? "")) }
                }
            }
            .navigationTitle("Events")
            .refreshable { await load() }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            events = try await EventLoader.recent(settings, limit: 40)
            error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        isLoading = false
    }
}

struct EventPicture: View {
    let settings: AppSettings
    let event: CamEvent
    @State private var image: UIImage?

    var body: some View {
        EventThumb(event: event, image: image).task(id: event.id) {
            guard let path = event.imagePath else { return }
            image = (try? await HAClient(server: settings.server).image(path: path, maxPixels: 300)).flatMap(UIImage.init(data:))
        }
    }
}
