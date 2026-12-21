import AVFoundation
import UIKit
import UniformTypeIdentifiers

/// Videos imported from the Files app are copied into Documents/Media, so they stay
/// available offline and are also visible under "On My iPhone › DrivePlay" in Files.
@MainActor
final class LocalLibrary: ObservableObject {
    static let shared = LocalLibrary()

    struct Video: Identifiable, Hashable {
        var id: URL { url }
        let url: URL
        let title: String
        let size: Int64
        let added: Date
        /// AVFoundation can open this container natively (needed for AirPlay/CarPlay video).
        let avPlayable: Bool
    }

    static let importTypes: [UTType] = [
        .mpeg4Movie, .quickTimeMovie, .movie, .video, .audiovisualContent,
        UTType(filenameExtension: "mkv") ?? .movie,
        UTType(filenameExtension: "avi") ?? .movie,
        UTType(filenameExtension: "m4v") ?? .movie,
        UTType(filenameExtension: "ts") ?? .movie,
    ]
    /// Containers AVPlayer handles. MKV/AVI/WebM are not among them.
    static let avContainers: Set<String> = ["mp4", "m4v", "mov", "ts", "m3u8", "3gp"]

    @Published private(set) var videos: [Video] = []
    private var thumbnailCache = NSCache<NSURL, UIImage>()

    let mediaDir: URL = {
        let d = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Media", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    private init() { reload() }

    func reload() {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey]
        let urls = (try? fm.contentsOfDirectory(at: mediaDir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        videos = urls.compactMap { u in
            let v = try? u.resourceValues(forKeys: Set(keys))
            return Video(url: u, title: u.deletingPathExtension().lastPathComponent,
                         size: Int64(v?.fileSize ?? 0), added: v?.creationDate ?? .distantPast,
                         avPlayable: Self.avContainers.contains(u.pathExtension.lowercased()))
        }.sorted { $0.added > $1.added }
        dlog("library", "\(videos.count) local videos")
    }

    /// Copy picked files in (security-scoped URLs from the document picker).
    func importFiles(_ urls: [URL]) {
        for src in urls {
            let scoped = src.startAccessingSecurityScopedResource()
            defer { if scoped { src.stopAccessingSecurityScopedResource() } }
            var dst = mediaDir.appendingPathComponent(src.lastPathComponent)
            var n = 1
            while FileManager.default.fileExists(atPath: dst.path) {
                dst = mediaDir.appendingPathComponent("\(src.deletingPathExtension().lastPathComponent) \(n).\(src.pathExtension)")
                n += 1
            }
            do {
                try FileManager.default.copyItem(at: src, to: dst)
                dlog("library", "imported \(dst.lastPathComponent)")
            } catch {
                dlog("library", "import failed for \(src.lastPathComponent): \(error.localizedDescription)", error: true)
            }
        }
        reload()
    }

    func delete(_ video: Video) {
        try? FileManager.default.removeItem(at: video.url)
        reload()
    }

    func thumbnail(for video: Video) async -> UIImage? {
        if let c = thumbnailCache.object(forKey: video.url as NSURL) { return c }
        guard video.avPlayable else { return nil }
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: video.url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 360)
        var result = try? await gen.image(at: CMTime(seconds: 30, preferredTimescale: 1))
        if result == nil { result = try? await gen.image(at: CMTime(seconds: 1, preferredTimescale: 1)) }
        guard let cg = result?.image else { return nil }
        let img = UIImage(cgImage: cg)
        thumbnailCache.setObject(img, forKey: video.url as NSURL)
        return img
    }
}
