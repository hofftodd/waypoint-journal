import Testing
@testable import JournalCore

struct MarkdownTests {
    @Test func blocksOfAJournalEntry() {
        let source = """
        # Ben Lomond

        Up the track from Tiki Trail,
        then the **saddle** in cloud.

        ## Kit
        - boots
        - rain shell
          - hood up
        1. summit
        2) descent

        > Kea on the ridge.
        > Two of them.

        ---
        Back for *pies*.
        """
        #expect(Markdown.blocks(source) == [
            .heading(level: 1, text: "Ben Lomond"),
            .paragraph("Up the track from Tiki Trail,\nthen the **saddle** in cloud."),
            .heading(level: 2, text: "Kit"),
            .listItem(number: nil, depth: 0, text: "boots"),
            .listItem(number: nil, depth: 0, text: "rain shell"),
            .listItem(number: nil, depth: 1, text: "hood up"),
            .listItem(number: 1, depth: 0, text: "summit"),
            .listItem(number: 2, depth: 0, text: "descent"),
            .quote("Kea on the ridge.\nTwo of them."),
            .rule,
            .paragraph("Back for *pies*."),
        ])
    }

    @Test func plainWritingIsParagraphs() {
        #expect(Markdown.blocks("Caught two.\n\n#nofilter and 3.5 lb") == [
            .paragraph("Caught two."), .paragraph("#nofilter and 3.5 lb"),
        ])
    }

    @Test func plainTextDropsMarks() {
        #expect(Markdown.plainText("# Day\n\n**Big** fish on a [hopper](https://x.y).\n\n---\n- one") ==
                "Day\nBig fish on a hopper.\none")
    }
}

struct DayWriterCleanTests {
    @Test func cutsEchoedFactsAfterTheSummary() {
        let raw = "We walked the River Trail. The hike covered 5 miles and was easy.  ), 5 mi, Easy, Muddy trail, Drizzle"
        #expect(DayWriter.clean(raw) == "We walked the River Trail. The hike covered 5 miles and was easy.")
    }

    @Test func keepsBalancedBracketsAndDropsAFragment() {
        #expect(DayWriter.clean("We fished (mostly nymphs) all day. Then") == "We fished (mostly nymphs) all day.")
        #expect(DayWriter.clean("no sentence here") == "")
    }
}
