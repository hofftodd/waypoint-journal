import Testing
@testable import JournalCore

struct PhotoRowsTests {
    let landscape = 4.0 / 3, portrait = 3.0 / 4

    func rowWidth(_ row: [PhotoRows.Item], spacing: Double = 8) -> Double {
        row.reduce(0) { $0 + $1.width } + spacing * Double(row.count - 1)
    }

    @Test func everyPhotoIsShownOnceAtItsOwnShape() {
        let aspects = [landscape, portrait, portrait, landscape, 1, portrait, landscape]
        let rows = PhotoRows.rows(aspects: aspects, width: 504)
        #expect(rows.flatMap { $0.map(\.index) } == Array(aspects.indices))
        for item in rows.joined() { #expect(abs(item.width / item.height - aspects[item.index]) < 1e-9) }
    }

    @Test func fullRowsFillTheWidthAndShareAHeight() {
        let rows = PhotoRows.rows(aspects: [landscape, portrait, portrait, landscape, landscape, portrait], width: 504)
        for row in rows.dropLast() {
            #expect(abs(rowWidth(row) - 504) < 1e-6)
            #expect(Set(row.map(\.height)).count == 1)
        }
        for row in rows { #expect(rowWidth(row) <= 504 + 1e-6) }
    }

    @Test func rowsStayNearTheTargetHeight() {
        // On a page: two landscapes are 186 high, nearer 212 than one alone (378) or three (122).
        let rows = PhotoRows.rows(aspects: [landscape, landscape, landscape, landscape], width: 504)
        #expect(rows.map(\.count) == [2, 2])
        #expect(abs(rows[0][0].height - 186) < 1)
        // A portrait takes less of the row than the landscape beside it.
        let mixed = PhotoRows.rows(aspects: [portrait, landscape], width: 504)
        #expect(mixed.count == 1 && mixed[0][0].width < mixed[0][1].width)
    }

    @Test func aPhotoLeftOverIsntBlownUpToFillTheWidth() {
        let rows = PhotoRows.rows(aspects: [landscape, landscape, landscape], width: 504)
        #expect(rows.map(\.count) == [2, 1])
        let last = rows[1][0]
        #expect(last.height <= PhotoRows.targetHeight(for: 504) * 1.25 + 1e-9)
        #expect(last.width < 504)
    }

    @Test func oddInputsDontBreakIt() {
        #expect(PhotoRows.rows(aspects: [], width: 504).isEmpty)
        #expect(PhotoRows.rows(aspects: [1.5], width: 0).isEmpty)
        let rows = PhotoRows.rows(aspects: [0, .nan, 40, 0.01], width: 360)
        #expect(rows.flatMap { $0 }.count == 4)
        for item in rows.joined() { #expect(item.width > 0 && item.height > 0 && item.width <= 360 + 1e-6) }
        for item in PhotoRows.rows(aspects: [1, 1, 1], width: 10, spacing: 8).joined() { #expect(item.width > 0 && item.height > 0) }
        // A panorama gets a row to itself.
        let pano = PhotoRows.rows(aspects: [3.5, landscape, landscape], width: 360)
        #expect(pano[0].count == 1)
    }
}
