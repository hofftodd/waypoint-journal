import SwiftUI
import JournalCore
import JournalStore
import JournalPlatform

/// A photo cropped to fill its frame around the photo's focus (faces, or what stands out)
/// in place of its middle, which cut people's heads off. Give it a frame: it takes all the
/// space it's offered.
struct FocusedImage: View {
    let image: PlatformImage
    let id: UUID
    /// What `PhotoFocusCache` looks at to find the focus, the first time the photo is shown.
    let thumbnail: Data?

    /// The photo's larger rendition when `large`, or else its thumbnail. Nil without either.
    init?(_ photo: JournalPhoto?, large: Bool = false) {
        guard let photo, let image = (large ? photo.displayImage ?? photo.thumbnail : photo.thumbnail).flatMap(PlatformImage.init(data:)) else { return nil }
        self.image = image
        id = photo.id
        thumbnail = photo.thumbnail ?? photo.displayImage
    }

    var body: some View {
        let focus = PhotoFocusCache.shared.focus(of: id)
        GeometryReader { geometry in
            let p = CropFocus.placement(imageWidth: image.size.width, imageHeight: image.size.height,
                                        frameWidth: geometry.size.width, frameHeight: geometry.size.height, focus: focus)
            Image(platformImage: image).resizable()
                .frame(width: p.width, height: p.height)
                .offset(x: p.x, y: p.y)
        }
        .clipped()
        .task(id: id) { await PhotoFocusCache.shared.find(id, in: thumbnail) }
    }
}

/// A header as wide as it's offered and no taller than `maxHeight`, and never narrower in
/// shape than 3:2: on a phone a 420-point header was taller than it was wide, which left
/// room for a sliver of a landscape photo.
struct HeaderFrame: Layout {
    var maxHeight: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // No width offered, or an unbounded one (a sideways scroll view): a sensible size.
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 600
        return CGSize(width: width, height: min(maxHeight, width * 2 / 3))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for subview in subviews { subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size)) }
    }
}
