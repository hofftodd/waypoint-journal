import Foundation

/// Lays a day's photos out in rows at their own shapes, each row filling the width, as a
/// photo library does (docs/plan.md, Day photos). Nothing is cropped: fixed frames two
/// across lost most of a portrait photo.
public enum PhotoRows {
    public struct Item: Hashable, Sendable {
        /// Position in the list of photos given.
        public var index: Int
        public var width: Double
        public var height: Double
    }

    /// The row height to aim for at a given width: taller on a page than on a phone.
    public static func targetHeight(for width: Double) -> Double { min(300, max(200, width * 0.42)) }

    /// - Parameter aspects: each photo's width over its height, in order.
    /// - Returns: the rows, top to bottom. Every row but a short last one is exactly
    ///   `width` wide, gaps included.
    public static func rows(aspects: [Double], width: Double, spacing: Double = 8, targetHeight: Double? = nil) -> [[Item]] {
        guard width > 0 else { return [] }
        let target = targetHeight ?? Self.targetHeight(for: width)
        // A sliver or a banner would wreck its row; an unreadable photo is taken as 3:2.
        let aspects = aspects.map { $0.isFinite && $0 > 0 ? min(4, max(0.4, $0)) : 1.5 }
        func height(_ row: [Int]) -> Double {
            // At least a point of photos, however narrow the width and many the gaps.
            max(1, width - spacing * Double(row.count - 1)) / row.reduce(0) { $0 + aspects[$1] }
        }
        var rows: [[Item]] = []
        func close(_ row: [Int], last: Bool = false) {
            // A row too short to fill the width at a sensible height (the last photo on its
            // own) stays at about the target height and doesn't reach the right edge.
            let h = min(height(row), target * (last ? 1.25 : 1.6))
            rows.append(row.map { Item(index: $0, width: h * aspects[$0], height: h) })
        }
        var current: [Int] = []
        for index in aspects.indices {
            let with = current + [index]
            if height(with) > target { current = with; continue }
            // This photo brings the row down to the target or under it. End the row
            // before it or after it, whichever leaves the row nearer the target.
            if !current.isEmpty, abs(height(current) - target) < abs(height(with) - target) {
                close(current)
                current = [index]
                if height(current) <= target { close(current); current = [] }
            } else {
                close(with)
                current = []
            }
        }
        if !current.isEmpty { close(current, last: true) }
        return rows
    }
}
