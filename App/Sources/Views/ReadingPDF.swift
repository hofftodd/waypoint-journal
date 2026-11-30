import SwiftUI
import JournalStore

/// Renders a reading scope to a paginated PDF: one or more pages per day, page breaks
/// between days, light appearance, US Letter or A4 by locale, 0.75 in margins.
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

        func draw<V: View>(_ view: V) {
            let renderer = ImageRenderer(content: view
                .frame(width: contentWidth, alignment: .topLeading)
                .environment(\.colorScheme, .light))
            renderer.proposedSize = ProposedViewSize(width: contentWidth, height: nil)
            renderer.render { size, renderInContext in
                // Slice tall content into pages.
                var offset: CGFloat = 0
                repeat {
                    context.beginPDFPage(nil)
                    context.saveGState()
                    context.translateBy(x: margin, y: page.height - margin - contentHeight)
                    context.clip(to: CGRect(x: 0, y: 0, width: contentWidth, height: contentHeight))
                    context.translateBy(x: 0, y: contentHeight - size.height + offset)
                    renderInContext(context)
                    context.restoreGState()
                    context.endPDFPage()
                    offset += contentHeight
                } while offset < size.height
            }
        }

        draw(ReadingTitleBlock(scope: scope))
        if case .trip(let trip) = scope {
            drawTrip(trip, depth: 0)
        } else {
            for day in scope.days { draw(ReadingDayView(day: day)) }
        }
        func drawTrip(_ trip: Trip, depth: Int) {
            if !trip.entryPlainText.isEmpty {
                draw(Text(trip.entry).font(.body).fontDesign(.serif).lineSpacing(6))
            }
            for row in SidebarRow.children(of: trip) {
                switch row {
                case .day(let day): draw(ReadingDayView(day: day))
                case .trip(let sub):
                    draw(Label(sub.name, systemImage: sub.activity?.symbol ?? "suitcase")
                        .font(.title.weight(.semibold)).fontDesign(.serif))
                    drawTrip(sub, depth: depth + 1)
                }
            }
        }

        context.closePDF()
        return url
    }
}
