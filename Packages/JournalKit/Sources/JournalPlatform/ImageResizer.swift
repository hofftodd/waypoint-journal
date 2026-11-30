import Foundation
import ImageIO
import UniformTypeIdentifiers

/// JPEG renditions for `JournalPhoto` (docs/plan.md, Featured photos), via ImageIO so it
/// works the same on iOS and macOS and never decodes the full image.
public enum ImageResizer {
    public static let thumbnailEdge = 600
    public static let displayEdge = 2000

    /// A JPEG whose long edge is at most `maxEdge`, orientation applied. Nil for unreadable data.
    public static func jpeg(from data: Data, maxEdge: Int, quality: Double = 0.82) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
