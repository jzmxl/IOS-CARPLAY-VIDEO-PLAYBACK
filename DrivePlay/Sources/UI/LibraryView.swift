import SwiftUI

struct LibraryView: View {
    @ObservedObject private var library = LocalLibrary.shared
    @ObservedObject private var resume = ResumeStore.shared
    @State private var importing = false
    @State private var urlText = ""
    var openPlayer: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 160), spacing: 14)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !resume.continueWatching.isEmpty { continueWatching }
                    streamURLCard
                    localFiles
                }
                .padding()
            }
            .background(Theme.background.ignoresSafeArea())
            .navigationTitle("DrivePlay")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { importing = true } label: { Label("Import", systemImage: "plus") }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: LocalLibrary.importTypes,
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): library.importFiles(urls)
                case .failure(let e): dlog("library", "picker error \(e.localizedDescription)", error: true)
                }
            }
            .refreshable { library.reload() }
        }
    }

    private var continueWatching: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Continue Watching").font(.title3.bold())
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(resume.continueWatching) { rec in
                        if let v = library.videos.first(where: { ResumeStore.key(for: $0.url) == rec.key }) {
                            Button { play(v) } label: {
                                VideoCard(video: v, progress: rec.progress).frame(width: 220)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var streamURLCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Play a URL").font(.headline)
            Text("Direct MP4 / HLS (.m3u8) link — e.g. a Jellyfin stream URL.").font(.footnote).foregroundStyle(.secondary)
            HStack {
                TextField("https://…", text: $urlText)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .textFieldStyle(.roundedBorder)
                Button("Play") {
                    guard let u = URL(string: urlText.trimmingCharacters(in: .whitespaces)), u.scheme != nil else { return }
                    PlaybackEngine.shared.play(url: u, title: u.lastPathComponent)
                    openPlayer()
                }.buttonStyle(.borderedProminent)
            }
        }
        .padding().card()
    }

    private var localFiles: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Local Files").font(.title3.bold())
            if library.videos.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "square.and.arrow.down.on.square").font(.largeTitle).foregroundStyle(Theme.gradient)
                    Text("Import videos from the Files app").font(.headline)
                    Text("MP4, MOV and M4V play everywhere including AirPlay/CarPlay video. MKV/AVI are imported but need remuxing (Phase 3).")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Import Videos") { importing = true }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity).padding(28).card()
            } else {
                LazyVGrid(columns: columns, spacing: 14) {
                    ForEach(library.videos) { v in
                        Button { play(v) } label: {
                            VideoCard(video: v, progress: resume.records[ResumeStore.key(for: v.url)]?.progress ?? 0)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button(role: .destructive) { library.delete(v) } label: { Label("Delete", systemImage: "trash") }
                        }
                    }
                }
            }
        }
    }

    private func play(_ v: LocalLibrary.Video) {
        PlaybackEngine.shared.play(url: v.url, title: v.title)
        openPlayer()
    }
}

struct VideoCard: View {
    let video: LocalLibrary.Video
    let progress: Double
    @State private var thumb: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                Rectangle().fill(Theme.card)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        if let thumb { Image(uiImage: thumb).resizable().scaledToFill() }
                        else { Image(systemName: "film").font(.title).foregroundStyle(.secondary) }
                    }
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if progress > 0 {
                            ProgressView(value: progress).tint(Theme.accent).padding(.horizontal, 6).padding(.bottom, 4)
                        }
                    }
                if !video.avPlayable {
                    Text(video.url.pathExtension.uppercased())
                        .font(.caption2.bold()).padding(4)
                        .background(.orange.opacity(0.8), in: RoundedRectangle(cornerRadius: 4)).padding(6)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(video.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(ByteCountFormatter.string(fromByteCount: video.size, countStyle: .file)).font(.caption).foregroundStyle(.secondary)
        }
        .task { thumb = await LocalLibrary.shared.thumbnail(for: video) }
    }
}
