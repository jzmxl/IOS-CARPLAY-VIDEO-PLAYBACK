import SwiftUI

/// Text over a camera picture. Big enough to read from the driver's seat.
struct CameraTile: View {
    var name: String
    var image: UIImage?
    var imageDate: Date?
    var event: CamEvent?
    var message: String?

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black
            if let image {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }.clipped().allowsHitTesting(false)
                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
            } else {
                Image(systemName: "video.slash").font(.largeTitle).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.headline).lineLimit(1)
                if let message {
                    Text(message).font(.caption).lineLimit(2)
                } else if let event {
                    Text("\(event.title) ").font(.caption.weight(.medium)) + Text(event.date, style: .time).font(.caption)
                }
            }
            .foregroundStyle(.white)
            .padding(10)
        }
        .overlay(alignment: .topTrailing) {
            if let imageDate, image != nil {
                Text(imageDate, style: .time).font(.caption2.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.black.opacity(0.55), in: Capsule()).padding(8)
                    .accessibilityLabel(Text("Picture taken at \(imageDate, style: .time)"))
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct EventsTile: View {
    struct Row: Identifiable {
        var event: CamEvent
        var image: UIImage?
        var id: String { event.id }
    }
    var rows: [Row]
    var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if rows.isEmpty {
                Label(message ?? "No events yet", systemImage: message == nil ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.subheadline).foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    EventThumb(event: row.event, image: row.image).frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(row.event.title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                        Text("\(row.event.date, style: .time) \(row.event.cameraName)").font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    Spacer(minLength: 0)
                }
            }
            if !rows.isEmpty { Spacer(minLength: 0) }
        }
        .padding(12)
    }
}

struct EventThumb: View {
    var event: CamEvent
    var image: UIImage?

    var body: some View {
        ZStack {
            Color.gray.opacity(0.25)
            if let image {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
            } else {
                Image(systemName: event.isRing ? "bell.fill" : "figure.walk").foregroundStyle(event.isRing ? .orange : .secondary)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// The Drive Mode card, on the Lock Screen and in CarPlay.
struct DriveCard: View {
    var state: DriveAttributes.ContentState
    var isSmall: Bool

    var body: some View {
        HStack(spacing: isSmall ? 10 : 14) {
            DrivePicture(state: state)
                .frame(width: isSmall ? 84 : 132, height: isSmall ? 60 : 84)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title).font(.headline).lineLimit(2).minimumScaleFactor(0.8)
                    .foregroundStyle(state.isAlert ? .orange : .primary)
                HStack(spacing: 4) {
                    if let date = state.eventDate { Text(date, style: .time) }
                    Text(state.cameraName).lineLimit(1)
                }
                .font(.subheadline).foregroundStyle(.secondary)
                if !state.isConnected {
                    Label("Reconnecting", systemImage: "wifi.slash").font(.caption).foregroundStyle(.yellow)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(isSmall ? 8 : 14)
    }
}

struct DrivePicture: View {
    var state: DriveAttributes.ContentState

    private var image: UIImage? {
        if let name = state.imageFile, let i = UIImage(contentsOfFile: SharedStore.imageURL(name).path) { return i }
        return state.tinyImage.flatMap(UIImage.init(data:))
    }

    var body: some View {
        ZStack {
            Color.gray.opacity(0.25)
            if let image {
                Color.clear.overlay { Image(uiImage: image).resizable().scaledToFill() }
            } else {
                Image(systemName: state.isAlert ? "bell.fill" : "video.fill").font(.title2)
                    .foregroundStyle(state.isAlert ? .orange : .secondary)
            }
        }
        .clipped()
        .accessibilityHidden(true)
    }
}
