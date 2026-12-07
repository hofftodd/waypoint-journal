import SwiftUI
import JournalCore
import JournalStore

/// A photo at its own shape, nothing cropped, with its caption under it. It's as wide as
/// it's offered; `maxHeight` (for a photo on its own) makes a tall one narrower instead.
struct WholePhoto: View {
    let image: PlatformImage
    let caption: String
    var maxHeight: CGFloat?

    /// The photo's larger rendition when `large`, or else its thumbnail. Nil without either.
    init?(_ photo: JournalPhoto, large: Bool, maxHeight: CGFloat? = nil) {
        guard let image = (large ? photo.displayImage ?? photo.thumbnail : photo.thumbnail).flatMap(PlatformImage.init(data:)),
              image.size.width > 0, image.size.height > 0 else { return nil }
        self.image = image
        caption = photo.caption
        self.maxHeight = maxHeight
    }

    /// Width over height.
    var aspect: CGFloat { image.size.width / image.size.height }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(platformImage: image).resizable().aspectRatio(aspect, contentMode: .fit)
                .frame(maxHeight: maxHeight)
            if !caption.isEmpty {
                Text(caption).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// A day's photos in rows that fill the width, each at its own shape (`PhotoRows`).
struct PhotoRowsView: View {
    let photos: [WholePhoto]

    var body: some View {
        JustifiedRows {
            ForEach(Array(photos.enumerated()), id: \.offset) { _, photo in
                photo.layoutValue(key: PhotoAspect.self, value: photo.aspect)
            }
        }
    }
}

private struct PhotoAspect: LayoutValueKey {
    static let defaultValue: CGFloat = 1.5
}

/// Places each photo where `PhotoRows` puts it. A row is as tall as its tallest photo
/// with its caption.
private struct JustifiedRows: Layout {
    var spacing: CGFloat = 8

    private func rows(_ proposal: ProposedViewSize, _ subviews: Subviews) -> [(items: [PhotoRows.Item], height: CGFloat)] {
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        return PhotoRows.rows(aspects: subviews.map { Double($0[PhotoAspect.self]) }, width: width, spacing: spacing).map { row in
            (row, row.map { subviews[$0.index].sizeThatFits(ProposedViewSize(width: $0.width, height: nil)).height }.max() ?? 0)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(proposal, subviews)
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        return CGSize(width: width, height: rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(ProposedViewSize(bounds.size), subviews) {
            var x = bounds.minX
            for item in row.items {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(width: item.width, height: nil))
                x += item.width + spacing
            }
            y += row.height + spacing
        }
    }
}
