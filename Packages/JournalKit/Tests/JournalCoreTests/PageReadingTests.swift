import Foundation
import Testing
@testable import JournalCore

/// Each model reads a page in chunks sized for its own context window.
struct PageReadingTests {
    /// Answers every chunk with no facts, and counts the chunks and their sizes.
    final class FakeModel: ResearchModel, @unchecked Sendable {
        let id: String
        let window: Int
        var failure: ResearchModelError?
        private(set) var promptSizes: [Int] = []

        init(_ id: String, window: Int, failure: ResearchModelError? = nil) {
            self.id = id; self.window = window; self.failure = failure
        }

        func contextTokens() async throws -> Int { window }
        func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
            if let failure { throw failure }
            promptSizes.append(prompt.count)
            return Data(#"{"facts":[]}"#.utf8)
        }
    }

    let context = DiscoveryContext(activity: .fishing, date: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                   coordinate: Coordinate(latitude: 45.17, longitude: -121.08), placeNames: ["Maupin"],
                                   features: [], unfilledFields: [:])
    /// About 60,000 characters in short paragraphs.
    let page = SourceDocument(url: URL(string: "https://example.org/deschutes")!, title: "Deschutes River",
                              text: Array(repeating: String(repeating: "The river runs north. ", count: 20), count: 136).joined(separator: "\n"))

    /// How many pieces the 8K model's window cuts the page into (at most 4 are read).
    var smallPieces: Int { min(4, DiscoverySteps.chunks(of: page.text, contextTokens: 8_192).count) }

    @Test func aBigModelGetsThePageInOnePieceASmallOneInSeveral() async throws {
        #expect(smallPieces > 1)
        let big = FakeModel("big", window: 32_768), small = FakeModel("small", window: 8_192)
        var unreachable = Set<String>()
        let byBig = try await DiscoverySteps.read(page, for: context, using: ResearchModelChain([big, small]), unreachable: &unreachable)
        #expect(byBig.modelID == "big")
        #expect(big.promptSizes.count == 1)
        #expect(small.promptSizes.isEmpty)

        let bySmall = try await DiscoverySteps.read(page, for: context, using: ResearchModelChain([small]), unreachable: &unreachable)
        #expect(bySmall.chunksRead == smallPieces)
        #expect(small.promptSizes.allSatisfy { $0 < 8_192 * 3 })
    }

    @Test func anUnreachableModelIsSkippedForTheRestOfTheRun() async throws {
        let down = FakeModel("server", window: 32_768, failure: .unavailable("connection refused"))
        let small = FakeModel("device", window: 8_192)
        var unreachable = Set<String>()
        let reading = try await DiscoverySteps.read(page, for: context, using: ResearchModelChain([down, small]), unreachable: &unreachable)
        #expect(reading.modelID == "device")
        #expect(reading.chunksRead == smallPieces)       // chunked again for the smaller model
        #expect(unreachable == ["server"])
    }

    @Test func aBusyModelIsWaitedForNotReplaced() async {
        let busy = FakeModel("server", window: 32_768, failure: .busy("studio is reserved; try again later (HTTP 503)"))
        let small = FakeModel("device", window: 8_192)
        var unreachable = Set<String>()
        await #expect(throws: ResearchModelError.busy("studio is reserved; try again later (HTTP 503)")) {
            _ = try await DiscoverySteps.read(page, for: context, using: ResearchModelChain([busy, small]), unreachable: &unreachable)
        }
        #expect(small.promptSizes.isEmpty)               // the lesser model wasn't used
        #expect(unreachable.isEmpty)
        // The same for any single request through a chain.
        await #expect(throws: ResearchModelError.busy("studio is reserved; try again later (HTTP 503)")) {
            _ = try await ResearchModelChain([busy, small]).respond(instructions: "", prompt: "", schema: JSONSchema(name: "x", root: JSONSchema.object([:])))
        }
    }

    @Test func aBadReplyIsCountedNotFatal() async throws {
        let muddled = FakeModel("muddled", window: 8_192, failure: .invalidOutput("not JSON"))
        var unreachable = Set<String>()
        let reading = try await DiscoverySteps.read(page, for: context, using: ResearchModelChain([muddled]), unreachable: &unreachable)
        #expect(reading.modelID == "muddled")
        #expect(reading.invalidReplies == smallPieces)
        #expect(reading.extractions.isEmpty)
        #expect(unreachable.isEmpty)
    }
}

struct FallbackPlanTests {
    @Test func withoutAModelTheSearchesAreTheDaysOwnPlaces() {
        let context = DiscoveryContext(activity: .rafting, date: Date(timeIntervalSinceReferenceDate: 800_000_000),
                                       coordinate: Coordinate(latitude: 42.65, longitude: -123.59),
                                       placeNames: ["Grave Creek Boat Ramp"],
                                       features: [NearbyFeature(name: "Rogue River", kind: "waterway=river"),
                                                  NearbyFeature(name: "rogue river", kind: "waterway=river"),
                                                  NearbyFeature(name: "Grave Creek", kind: "waterway=stream")],
                                       unfilledFields: [:])
        #expect(DiscoverySteps.fallbackPlan(context).queries == ["Grave Creek Boat Ramp rafting", "Rogue River rafting", "Grave Creek rafting"])
    }
}
