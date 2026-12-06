import Foundation
import Observation
import Vision
import JournalCore

/// Finds the point of a photo to keep in view when it's cropped (`CropFocus`): faces first,
/// then what stands out. On the device, with Apple's Vision; nothing leaves it.
public enum PhotoFocus {
    /// The focus of a JPEG rendition (the 600 px thumbnail is plenty). The middle when
    /// nothing is found or the image can't be read.
    public static func find(in data: Data) -> CropFocus.Point {
        let faces = VNDetectFaceRectanglesRequest()
        let saliency = VNGenerateAttentionBasedSaliencyImageRequest()
        let handler = VNImageRequestHandler(data: data, options: [:])
        // Each on its own: one failing (saliency has no model on some simulators) keeps the other.
        try? handler.perform([faces])
        try? handler.perform([saliency])
        // Vision measures from the bottom left; the journal from the top left.
        func box(_ r: CGRect) -> CropFocus.Box {
            CropFocus.Box(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
        }
        return CropFocus.focus(faces: (faces.results ?? []).map { box($0.boundingBox) },
                               salient: (saliency.results?.first?.salientObjects ?? []).map { box($0.boundingBox) })
    }
}

/// The focus of each photo this device has looked at, by the photo's id. Kept on the
/// device, not in the journal: every device finds the same point for itself, and a new
/// synced attribute would need a CloudKit schema deployment (ARCHITECTURE.md).
@MainActor @Observable
public final class PhotoFocusCache {
    public static let shared = PhotoFocusCache()
    private static let key = "photoFocus"

    private var points: [String: [Double]]
    @ObservationIgnored private var looking: Set<UUID> = []

    init() {
        points = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: [Double]].self, from: $0) } ?? [:]
    }

    /// Nil until the photo has been looked at (`find`).
    public func focus(of id: UUID) -> CropFocus.Point? {
        guard let p = points[id.uuidString], p.count == 2 else { return nil }
        return CropFocus.Point(x: p[0], y: p[1])
    }

    /// Looks at a photo once, off the main thread, and remembers what it found.
    public func find(_ id: UUID, in rendition: Data?) async {
        guard points[id.uuidString] == nil, let rendition, looking.insert(id).inserted else { return }
        let focus = await Task.detached(priority: .utility) { PhotoFocus.find(in: rendition) }.value
        looking.remove(id)
        points[id.uuidString] = [focus.x, focus.y]
        UserDefaults.standard.set(try? JSONEncoder().encode(points), forKey: Self.key)
    }
}
