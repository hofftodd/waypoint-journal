import Foundation

/// Where to crop a photo that has to fill a frame of another shape (docs/plan.md, Featured
/// photos). Cropping around the middle cut people's heads off: a portrait photo in a wide
/// header keeps only its middle band, and faces are usually above it.
public enum CropFocus {
    /// A box in the photo, in fractions of its width and height, measured from the top left.
    public struct Box: Hashable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x; self.y = y; self.width = width; self.height = height
        }
        var area: Double { width * height }
    }

    public struct Point: Hashable, Sendable {
        public var x, y: Double
        public init(x: Double, y: Double) { self.x = x; self.y = y }
        public static let centre = Point(x: 0.5, y: 0.5)
    }

    /// The point to keep in view: the middle of the faces, or else of what stands out, or
    /// else the middle of the photo. Faces much smaller than the largest are passers-by.
    public static func focus(faces: [Box], salient: [Box]) -> Point {
        let largest = faces.map(\.area).max() ?? 0
        let people = faces.filter { $0.area >= largest / 4 }
        let boxes = people.isEmpty ? salient : people
        guard let first = boxes.first else { return .centre }
        var minX = first.x, minY = first.y, maxX = first.x + first.width, maxY = first.y + first.height
        for box in boxes.dropFirst() {
            minX = min(minX, box.x); minY = min(minY, box.y)
            maxX = max(maxX, box.x + box.width); maxY = max(maxY, box.y + box.height)
        }
        return Point(x: min(max((minX + maxX) / 2, 0), 1), y: min(max((minY + maxY) / 2, 0), 1))
    }

    /// Where to draw the whole photo so that it fills the frame with the focus as near the
    /// frame's middle as the photo's edges allow. In the frame's coordinates: x and y are
    /// zero or negative.
    public static func placement(imageWidth: Double, imageHeight: Double, frameWidth: Double, frameHeight: Double,
                                 focus: Point?) -> (x: Double, y: Double, width: Double, height: Double) {
        guard imageWidth > 0, imageHeight > 0, frameWidth > 0, frameHeight > 0 else { return (0, 0, frameWidth, frameHeight) }
        let scale = max(frameWidth / imageWidth, frameHeight / imageHeight)
        let width = imageWidth * scale, height = imageHeight * scale
        let focus = focus ?? .centre
        let x = min(0, max(frameWidth - width, frameWidth / 2 - focus.x * width))
        let y = min(0, max(frameHeight - height, frameHeight / 2 - focus.y * height))
        return (x, y, width, height)
    }
}
