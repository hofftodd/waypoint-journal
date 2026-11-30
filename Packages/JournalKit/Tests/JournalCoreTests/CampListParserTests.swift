import Foundation
import Testing
@testable import JournalCore

struct CampListParserTests {
    private let salmonURL = URL(string: "https://www.fs.usda.gov/rm/supc/main-salmon/campsites")!
    private let rogueURL = URL(string: "https://www.blm.gov/rogue-river/campsite-atlas")!

    private func fixture(_ name: String) throws -> String {
        String(decoding: try Fixture.data(name), as: UTF8.self)
    }

    @Test func salmonTableRows() throws {
        let text = try fixture("camps-main-salmon-usfs.txt")
        let camps = CampListParser.parse(text, sourceURL: salmonURL)

        #expect(camps.count >= 28)
        #expect(camps.first?.name == "Lunch Bar")
        #expect(camps.first?.riverMile == 2.5)
        #expect(camps.first?.side == .left)
        #expect(camps.first?.description == "Small beach, early shade. Capacity 10 at low water, 10 at high water.")
        #expect(camps.first?.quote == "2.5 Lunch Bar L 10 10 Small beach, early shade.")

        // Apostrophes and multi-word names survive.
        let teeth = try #require(camps.first { $0.name == "Upper Devil's Teeth" })
        #expect(teeth.riverMile == 12.9)
        #expect(teeth.side == .right)

        // An integer mile, and a name with a digit in it.
        #expect(try #require(camps.first { $0.name == "Otter Beach" }).riverMile == 10)
        #expect(try #require(camps.first { $0.name == "T-Bone Creek" }).side == .right)

        // Headers and the trailing "77.6 Long Tom Creek Bar …" line (no bank, no capacities) are ignored.
        #expect(camps.allSatisfy { $0.side != nil && $0.riverMile != nil })
        #expect(camps.first { $0.name.contains("Long Tom") } == nil)
        #expect(camps.first { $0.name.contains("River Mile") } == nil)

        // The list runs downstream, and every quote is on the page.
        let miles = camps.compactMap(\.riverMile)
        #expect(zip(miles, miles.dropFirst()).allSatisfy { $0 <= $1 })
        #expect(camps.allSatisfy { text.contains($0.quote) })
    }

    @Test func rogueAtlasBlocks() throws {
        let text = try fixture("camps-rogue-blm-atlas.txt")
        let camps = CampListParser.parse(text, sourceURL: rogueURL, utmZone: 10)

        #expect(camps.count == 26)   // 23 with "UTM", 3 printed without the label (Too Tires, BLS, Buck)
        #expect(camps.allSatisfy { $0.coordinate != nil })

        let rainie = try #require(camps.first { $0.name == "Rainie Falls Right" })
        #expect(rainie.riverMile == 1.7)
        #expect(rainie.side == .right)
        let position = try #require(rainie.coordinate)
        #expect(abs(position.latitude - 42.65) < 0.01)
        #expect(abs(position.longitude - (-123.62)) < 0.01)
        #expect(rainie.description == "Small sand beach set back from the river behind a willow stand "
            + "with 2 small landing areas. Up to 12 people, 6 tents; flows 1200-4000 cfs; trail access yes.")

        // ".71R": no leading zero, bank against the mile.
        let sanderson = try #require(camps.first { $0.name == "Lower Sanderson" })
        #expect(sanderson.riverMile == 0.71)
        #expect(sanderson.side == .right)
        // "2.09 R": a space between the mile and the bank.
        let whoo = try #require(camps.first { $0.name == "Whoo Beach" })
        #expect(whoo.riverMile == 2.09)
        #expect(whoo.side == .right)
        // A flow range given as a threshold, and no trail access.
        let fishermans = try #require(camps.first { $0.name == "Upper Fishermans Haven" })
        #expect(fishermans.description.contains("flows >1500 cfs; trail access no."))

        // The description runs over the wrapped lines and stops before the page number.
        let gravel = try #require(camps.first { $0.name == "Gravel Slide" })
        #expect(gravel.quote.hasSuffix("climb to sand camping between bedrock outcrops 50\u{2019} above\nriver."))
        #expect(!gravel.quote.contains("SAND ROCK"))
        #expect(!gravel.description.contains("\n"))

        // Every quote is verbatim text from the page, and starts at the NAME line.
        #expect(camps.allSatisfy { text.contains($0.quote) })
        #expect(camps.allSatisfy { $0.quote.hasPrefix("LOCATION:") == false })

        // Without a UTM zone the blocks still parse, just without a position.
        #expect(CampListParser.parse(text, sourceURL: rogueURL).allSatisfy { $0.coordinate == nil })
    }

    @Test func utmOnTheCentralMeridian() {
        // Zone 33 spans 12°–18° E, so 500000 E, 0 N is the equator at 15° E.
        let north = UTM.coordinate(zone: 33, northernHemisphere: true, easting: 500_000, northing: 0)
        #expect(abs(north.latitude) < 1e-6)
        #expect(abs(north.longitude - 15) < 1e-6)

        // In the south the equator sits at the false northing; zone 59's meridian is 171°.
        let south = UTM.coordinate(zone: 59, northernHemisphere: false, easting: 500_000, northing: 10_000_000)
        #expect(abs(south.latitude) < 1e-6)
        #expect(abs(south.longitude - 171) < 1e-6)
    }

    @Test func utmRogueRiverCamp() {
        // Rainie Falls Right, the atlas block above.
        let camp = UTM.coordinate(zone: 10, northernHemisphere: true, easting: 449_765, northing: 4_722_071)
        #expect(abs(camp.latitude - 42.65) < 0.01)
        #expect(abs(camp.longitude - (-123.62)) < 0.01)
    }
}
