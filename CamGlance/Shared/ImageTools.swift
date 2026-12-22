import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ImageTools {
    /// Shrinks while decoding, so a large camera frame never has to fit in a widget's small memory limit.
    static func shrink(_ data: Data, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceCreateThumbnailWithTransform: true,
                                        kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func jpeg(_ data: Data, maxPixels: Int, quality: Double = 0.75) -> Data? {
        shrink(data, maxPixels: maxPixels).flatMap { encode($0, type: .jpeg, quality: quality) }
    }

    /// A picture small enough to travel inside a Live Activity, whose whole state is limited to 4 KB.
    static func tiny(_ data: Data, maxBytes: Int = 2200) -> Data? {
        for pixels in [200, 160, 128, 96, 64] {
            guard let image = shrink(data, maxPixels: pixels) else { return nil }
            for type in [UTType.heic, .jpeg] {
                for quality in [0.5, 0.3, 0.15] {
                    if let d = encode(image, type: type, quality: quality), d.count <= maxBytes { return d }
                }
            }
        }
        return nil
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }
}
