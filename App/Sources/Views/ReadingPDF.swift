import SwiftUI
import JournalStore

/// Renders a reading scope to a paginated PDF: one or more pages per day, page breaks
/// between days, light appearance, US Letter or A4 by locale, 0.75 in margins. A day is
/// laid out piece by piece (`ReadingDayView.printBlocks(width:)`): a piece that doesn't fit what's
/// left of the page starts the next one, so photos and their captions stay whole.
@MainActor
enum ReadingPDF {
    static func render(_ scope: ReadingScope) throws -> URL {
        let usesLetter = ["US", "CA", "MX", "PH"].contains(Locale.current.region?.identifier ?? "")
        let page = usesLetter ? CGSize(width: 612, height: 792) : CGSize(width: 595, height: 842)
        let margin: CGFloat = 54
        let contentWidth = page.width - margin * 2
        let contentHeight = page.height - margin * 2

        let name = scope.title.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(name).pdf")
        var box = CGRect(origin: .zero, size: page)
        guard let context = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw CocoaError(.fileWriteUnknown)
        }

        var used: CGFloat = 0          // how far down the open page is filled
        var pageOpen = false
        var joinNext = false           // a sub-trip's heading stays with the day after it
        func newPage() {
            if pageOpen { context.endPDFPage() }
            context.beginPDFPage(nil)
            pageOpen = true
            used = 0
        }

        /// Puts a piece below what's on the page, `gap` points down. A piece that doesn't
        /// fit moves whole to the next page; only one taller than a page is cut.
        func draw<V: View>(_ view: V, gap: CGFloat = 16, startsPage: Bool = false) {
            let renderer = ImageRenderer(content: view
                .frame(width: contentWidth, alignment: .topLeading)
                .environment(\.colorScheme, .light))
            renderer.proposedSize = ProposedViewSize(width: contentWidth, height: nil)
            renderer.render { size, renderInContext in
                guard size.height > 0 else { return }
                if !pageOpen || (startsPage && !joinNext && used > 0) { newPage() }
                joinNext = false
                var top = used > 0 ? used + gap : 0
                if top + size.height > contentHeight, used > 0 { newPage(); top = 0 }
                var offset: CGFloat = 0
                while true {
                    let height = min(size.height - offset, contentHeight - top)
                    guard height > 0 else { break }     // never loop on a page with no room
                    context.saveGState()
                    context.translateBy(x: margin, y: page.height - margin - contentHeight)
                    context.clip(to: CGRect(x: 0, y: contentHeight - top - height, width: contentWidth, height: height))
                    context.translateBy(x: 0, y: contentHeight - top - size.height + offset)
                    renderInContext(context)
                    context.restoreGState()
                    offset += height
                    used = top + height
                    guard offset < size.height - 0.5 else { break }
                    newPage()
                    top = 0
                }
            }
        }
        func draw(_ day: JournalDay) {
            for (index, block) in ReadingDayView(day: day).printBlocks(width: contentWidth).enumerated() {
                draw(block.view, gap: block.gap, startsPage: index == 0)
            }
        }

        draw(ReadingTitleBlock(scope: scope))
        if case .trip(let trip) = scope {
            drawTrip(trip, depth: 0)
        } else {
            for day in scope.days { draw(day) }
        }
        func drawTrip(_ trip: Trip, depth: Int) {
            if !trip.entryPlainText.isEmpty {
                for (index, paragraph) in MarkdownText.printBlocks(trip.entryMarkdown).enumerated() {
                    draw(paragraph, gap: index == 0 ? 16 : 10)
                }
            }
            for row in SidebarRow.children(of: trip) {
                switch row {
                case .day(let day): draw(day)
                case .trip(let sub):
                    draw(Label(sub.name, systemImage: sub.activity?.symbol ?? "suitcase")
                        .font(.title.weight(.semibold)).fontDesign(.serif), startsPage: true)
                    joinNext = true
                    drawTrip(sub, depth: depth + 1)
                }
            }
        }

        if pageOpen { context.endPDFPage() }
        context.closePDF()
        return url
    }
}
