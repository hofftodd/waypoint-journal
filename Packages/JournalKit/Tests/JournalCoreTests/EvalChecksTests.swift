import Foundation
import Testing
@testable import JournalCore

/// The regression checks `journal-eval --check` runs, on recorded runs of the Rogue day:
/// one as the app did it before the fixes of 2026-12-07 (docs/models.md), one after.
struct EvalChecksTests {
    let stops = ["Grave Creek Boat Ramp", "97532", "61065 Minaret Cir"]
    let rogue = EvalChecks.Expectations(pages: [.init("Rogue River", count: 2), .init("Grave Creek")], summaryNames: ["Rogue River"])

    func recorded(_ name: String) throws -> EvalChecks.Run {
        try JSONDecoder().decode(EvalChecks.Run.self, from: Fixture.data(name))
    }

    @Test func aGoodRunOfTheRogueDayPasses() throws {
        let failures = EvalChecks.check(try recorded("eval-rogue-after.json"), stops: stops, expecting: rogue)
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test func theRunBeforeTheFixesFailsEveryCheck() throws {
        let failures = EvalChecks.check(try recorded("eval-rogue-before.json"), stops: stops, expecting: rogue)
        #expect(Set(failures.map(\.check)) == ["research", "quote", "summary", "address"])

        // Only Grave Creek and the ranger station were read.
        #expect(failures.filter { $0.check == "research" }.map(\.detail)
                == ["expected 2 pages about Rogue River, found none (read: Grave Creek (Oregon); Rand Ranger Station)"])
        // An invented quote, and a fact citing a page that wasn't read.
        #expect(failures.filter { $0.check == "quote" }.count == 2)
        #expect(failures.contains(.init(check: "summary", detail: "doesn't name Rogue River")))
        // The postcode and the street address, each once, wherever they appear.
        #expect(failures.filter { $0.check == "address" }.map(\.detail).sorted()
                == ["\"61065 Minaret Cir\" appears in the report", "\"97532\" appears in the report"])
    }

    @Test func stepsThatDidntRunArentChecked() throws {
        let run = try recorded("eval-rogue-before.json")
        let writingOnly = EvalChecks.check(run, stops: stops, expecting: rogue, researched: false)
        #expect(!writingOnly.contains { $0.check == "research" || $0.check == "quote" })
        let researchOnly = EvalChecks.check(run, stops: stops, expecting: rogue, wrote: false)
        #expect(!researchOnly.contains { $0.check == "summary" })
    }

    // MARK: Pages

    @Test func pagesAreCountedByName() {
        let read = ["Grave Creek (Oregon)", "Rogue River (Oregon)", "Rogue River"]
        #expect(EvalChecks.pages(read, meet: rogue.pages).isEmpty)
        #expect(EvalChecks.pages(Array(read.prefix(2)), meet: rogue.pages).map(\.detail)
                == ["expected 2 pages about Rogue River, found 1 (read: Grave Creek (Oregon); Rogue River (Oregon))"])
        #expect(EvalChecks.pages([], meet: [.init("Grave Creek")]).map(\.detail) == ["expected a page about Grave Creek, found none"])
    }

    // MARK: Quotes

    @Test func aQuoteIsCheckedAsTheVerifierChecksIt() {
        let texts = ["Rogue River (Oregon)": "In 1968 the river was named Wild and Scenic \u{2014} one of the first."]
        func fact(_ quote: String, source: String = "Rogue River (Oregon)") -> EvalChecks.KeptFact {
            .init(label: "Wild and Scenic", value: "1968", quote: quote, source: source)
        }
        // Spacing, case and dashes folded, as FactVerifier folds them.
        #expect(EvalChecks.quotes(of: [fact("in 1968 the river  was named Wild and Scenic - one")], pageTexts: texts).isEmpty)
        #expect(EvalChecks.quotes(of: [fact("In 1969 the river was named Wild and Scenic")], pageTexts: texts).count == 1)
        #expect(EvalChecks.quotes(of: [fact("1968")], pageTexts: texts).count == 1)          // too short to show anything
        #expect(EvalChecks.quotes(of: [fact("In 1968 the river", source: "Rogue River")], pageTexts: texts).map(\.detail)
                == ["Wild and Scenic: its page \"Rogue River\" wasn't read"])
    }

    // MARK: Summary

    @Test func theSummaryMustNameTheRiver() {
        #expect(EvalChecks.summary("We rafted the rogue river from Grave Creek.", names: ["Rogue River"]).isEmpty)
        #expect(EvalChecks.summary("We rafted from Grave Creek.", names: ["Rogue River"]).count == 1)
        #expect(EvalChecks.summary(nil, names: ["Rogue River"]).map(\.detail) == ["none was written"])
        #expect(EvalChecks.summary(nil, names: []).isEmpty)
    }

    // MARK: Addresses

    @Test func addressStopsAreFoundWherever() {
        #expect(EvalChecks.addresses(in: "Places: Smith Rock State Park; 97760; 61065 Minaret Cir", stops: ["97760", "61065 Minaret Cir", "Smith Rock State Park"])
                == ["97760", "61065 Minaret Cir"])
        // Whole words only: a stop "9810" isn't in "19810".
        #expect(EvalChecks.addresses(in: "Flow was 19810 cfs.", stops: ["9810"]).isEmpty)
    }

    @Test func addressShapesAreFoundWithoutTheStops() {
        #expect(EvalChecks.addresses(in: "We met at 12B Frankton Road, then left.") == ["12B Frankton Road"])
        #expect(EvalChecks.addresses(in: "Lunch at 100 NW Wall St. in Bend.") == ["100 NW Wall St"])
        #expect(EvalChecks.addresses(in: "Terrebonne, OR 97760 is close.") == ["OR 97760"])
        #expect(EvalChecks.addresses(in: "Mail to 97760-1234.") == ["97760-1234"])
    }

    @Test func proseWithNumbersIsNotAnAddress() {
        for text in ["We hiked 8 km along the trail to the falls.", "The river ran at 12000 cfs.", "We drove 300 km on Highway 97.",
                     "Mt. Bachelor's summit is 9065 ft.", "We stopped at 10 Barrel Brewing.", "Camped at Mile 12 Camp.",
                     "We fished 7 Mile Creek.", "It was 2026 and the road was closed."] {
            #expect(EvalChecks.addresses(in: text).isEmpty, "\(text)")
        }
    }
}
