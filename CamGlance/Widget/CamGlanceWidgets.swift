import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

@main
struct CamGlanceWidgets: WidgetBundle {
    var body: some Widget {
        CameraWidget()
        EventsWidget()
        DriveActivityWidget()
    }
}

// MARK: Camera

struct CameraEntity: AppEntity {
    var id: String
    var name: String

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Camera"
    static var defaultQuery = CameraQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CameraQuery: EntityQuery {
    func suggestedEntities() async throws -> [CameraEntity] {
        (SharedStore.loadSettings()?.cameras ?? []).map { CameraEntity(id: $0.entityID, name: $0.name) }
    }
    func entities(for identifiers: [String]) async throws -> [CameraEntity] {
        try await suggestedEntities().filter { identifiers.contains($0.id) }
    }
}

struct CameraWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Camera"
    static var description = IntentDescription("The latest picture and event from one camera.")

    @Parameter(title: "Camera") var camera: CameraEntity?
    @Parameter(title: "Setup code", description: "Only needed if the widget says to open CamGlance. Copy it from CamGlance › Settings.")
    var setupCode: String?
}

struct CameraEntry: TimelineEntry {
    var date: Date
    var camera: WidgetLoader.Camera
}

struct CameraProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> CameraEntry { CameraEntry(date: .now, camera: .init(name: "Front Door")) }

    func snapshot(for intent: CameraWidgetIntent, in context: Context) async -> CameraEntry { await entry(intent) }

    func timeline(for intent: CameraWidgetIntent, in context: Context) async -> Timeline<CameraEntry> {
        Timeline(entries: [await entry(intent)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    private func entry(_ intent: CameraWidgetIntent) async -> CameraEntry {
        let settings = WidgetLoader.settings(code: intent.setupCode)
        return CameraEntry(date: .now, camera: await WidgetLoader.camera(settings, id: intent.camera?.id))
    }
}

struct CameraWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "camera", intent: CameraWidgetIntent.self, provider: CameraProvider()) { entry in
            let c = entry.camera
            CameraTile(name: c.name, image: c.image, imageDate: c.imageDate, event: c.event, message: c.message)
                .containerBackground(.black, for: .widget)
                .widgetURL(c.id.flatMap { URL(string: "camglance://camera/\($0)") })
        }
        .configurationDisplayName("Camera")
        .description("The latest picture and event from one camera.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: Events

struct EventsWidgetIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "Events"
    static var description = IntentDescription("The latest events from your cameras.")

    @Parameter(title: "Setup code", description: "Only needed if the widget says to open CamGlance. Copy it from CamGlance › Settings.")
    var setupCode: String?
}

struct EventsEntry: TimelineEntry {
    var date: Date
    var rows: [EventsTile.Row]
    var message: String?
}

struct EventsProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> EventsEntry { EventsEntry(date: .now, rows: [], message: nil) }

    func snapshot(for intent: EventsWidgetIntent, in context: Context) async -> EventsEntry { await entry(intent) }

    func timeline(for intent: EventsWidgetIntent, in context: Context) async -> Timeline<EventsEntry> {
        Timeline(entries: [await entry(intent)], policy: .after(.now.addingTimeInterval(15 * 60)))
    }

    private func entry(_ intent: EventsWidgetIntent) async -> EventsEntry {
        let result = await WidgetLoader.events(WidgetLoader.settings(code: intent.setupCode))
        return EventsEntry(date: .now, rows: result.rows, message: result.message)
    }
}

struct EventsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "events", intent: EventsWidgetIntent.self, provider: EventsProvider()) { entry in
            EventsTile(rows: entry.rows, message: entry.message)
                .containerBackground(.background, for: .widget)
                .widgetURL(URL(string: "camglance://events"))
        }
        .configurationDisplayName("Camera Events")
        .description("The latest events from your cameras.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

// MARK: Drive Mode

struct DriveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DriveAttributes.self) { context in
            DriveActivityView(state: context.state)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.center) { DriveCard(state: context.state, isSmall: false) }
            } compactLeading: {
                Image(systemName: context.state.isAlert ? "bell.fill" : "video.fill").foregroundStyle(.orange)
            } compactTrailing: {
                if let date = context.state.eventDate { Text(date, style: .time).font(.caption2) }
            } minimal: {
                Image(systemName: context.state.isAlert ? "bell.fill" : "video.fill").foregroundStyle(.orange)
            }
        }
        // The small family is the layout CarPlay uses.
        .supplementalActivityFamilies([.small])
    }
}

struct DriveActivityView: View {
    @Environment(\.activityFamily) private var family
    var state: DriveAttributes.ContentState

    var body: some View { DriveCard(state: state, isSmall: family == .small) }
}
