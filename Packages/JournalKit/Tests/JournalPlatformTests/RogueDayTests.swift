import Foundation
import SwiftData
import Testing
import JournalCore
import JournalStore
@testable import JournalPlatform

/// journal-eval's Rogue day, run through the app's own research and writing steps on
/// recorded pages (Fixtures/rogue) with a scripted model: no network and no live model, so
/// the faults found in the model comparisons (docs/models.md) stay fixed between runs.
@MainActor
struct RogueDayTests {
    static let putIn = Coordinate(latitude: 42.6486, longitude: -123.5853)
    static let expectations = EvalChecks.Expectations(pages: [.init("Rogue River", count: 2), .init("Grave Creek")],
                                                      summaryNames: ["Rogue River"])
    /// A postcode is what a stop gets named when there's nothing better nearby.
    static let stops = ["Grave Creek Boat Ramp", "97532"]

    let container: ModelContainer
    let day: JournalDay

    init() throws {
        container = try JournalStore.makeContainer(inMemory: true)
        let noon = Calendar.current.date(from: DateComponents(year: 2026, month: 7, day: 18, hour: 12))!
        day = JournalDay(date: noon)
        container.mainContext.insert(day)
        day.coordinate = Self.putIn
        day.chooseActivity(.rafting)
        for (index, name) in Self.stops.enumerated() {
            let arrival = noon.addingTimeInterval(Double(index) * 3600 - 3 * 3600)
            let visit = PlaceVisit(coordinate: Self.putIn, arrival: arrival, departure: arrival.addingTimeInterval(50 * 60))
            visit.name = name
            container.mainContext.insert(visit)
            visit.day = day
        }
    }

    /// Research, then writing with every fact kept, as journal-eval does; the run as the
    /// checks see it.
    func run(http: RecordedWeb, model: ScriptedModel, requireMap: Bool = true) async throws -> (DiscoveryRunner.Report, EvalChecks.Run) {
        let chain = ResearchModelChain([model])
        let report = try await DiscoveryRunner(http: http, chain: chain, mapRetryDelays: [0, 0])
            .run(for: day, at: Self.putIn, requireMap: requireMap)
        day.discoveredFacts = day.discoveredFacts.map { var f = $0; f.status = .accepted; return f }
        let facts = DayFacts(day)
        let writing = try await DayWriter.write(facts, using: chain)
        let run = EvalChecks.Run(
            queries: report.queries, pages: report.pages, pageTexts: try RecordedWeb.allPages(),
            facts: day.discoveredFacts.map { .init(label: $0.label, value: $0.value, quote: $0.quote, source: $0.sourceTitle) },
            places: facts.places, title: writing.title, summary: writing.summary, prompts: writing.prompts)
        return (report, run)
    }

    @Test func theRogueDayReadsTheRiverAndPassesEveryCheck() async throws {
        let http = try RecordedWeb(), model = try ScriptedModel()
        let (report, run) = try await run(http: http, model: model)

        #expect(report.pages == ["Grave Creek (Oregon)", "Rogue River (Oregon)", "Rainie Falls", "Rand Ranger Station", "Rogue River"])
        #expect(!report.mapUnavailable)
        let failures = EvalChecks.check(run, stops: Self.stops, expecting: Self.expectations)
        #expect(failures.isEmpty, "\(failures)")
    }

    @Test func aFactWhoseQuoteIsntOnThePageIsDropped() async throws {
        let (report, run) = try await run(http: try RecordedWeb(), model: try ScriptedModel())
        // The model offered "Grave Creek Rapid is rated Class V", which the page doesn't say.
        #expect(report.proposed == report.verified + 1)
        #expect(!run.facts.contains { $0.label == "Rapids" })
        #expect(EvalChecks.quotes(of: run.facts, pageTexts: run.pageTexts).isEmpty)
    }

    @Test func thePostcodeReachesNeitherTheSearchesNorTheWriter() async throws {
        let http = try RecordedWeb(), model = try ScriptedModel()
        _ = try await run(http: http, model: model)
        #expect(!http.requested.contains { $0.absoluteString.contains("97532") })
        #expect(!model.prompts.contains { $0.contains("97532") })
        let writer = try #require(model.prompts.last)
        #expect(writer.contains("Places: Grave Creek Boat Ramp\n"))
        #expect(writer.contains("Rogue River"))
    }

    @Test func aBusyMapIsWaitedOut() async throws {
        let http = try RecordedWeb(mapFailures: [502, 504])
        let (report, run) = try await run(http: http, model: try ScriptedModel())
        #expect(http.mapCalls == 3)
        #expect(report.pages.contains("Rogue River (Oregon)"))
        #expect(EvalChecks.check(run, stops: Self.stops, expecting: Self.expectations).isEmpty)
    }

    @Test func aMapThatStaysDownStopsResearchToBeTriedLater() async throws {
        let http = try RecordedWeb(mapFailures: [502, 502, 502])
        await #expect(throws: DiscoveryRunner.MapUnavailable.self) {
            _ = try await run(http: http, model: try ScriptedModel())
        }
        #expect(http.mapCalls == 3)
        // Nothing else was searched or read.
        #expect(http.requested.allSatisfy { $0.host() == "overpass-api.de" })
    }

    /// What happened before the fix, and what the checks are for: without the map, the day
    /// never learns of the river.
    @Test func withoutTheMapTheChecksCatchTheMissingRiver() async throws {
        let http = try RecordedWeb(mapFailures: [502, 502, 502])
        let (report, run) = try await run(http: http, model: try ScriptedModel(), requireMap: false)
        #expect(report.mapUnavailable)
        #expect(!report.pages.contains("Rogue River (Oregon)"))
        let failures = EvalChecks.check(run, stops: Self.stops, expecting: Self.expectations)
        #expect(failures.contains { $0.check == "research" && $0.detail.hasPrefix("expected 2 pages about Rogue River") })
        #expect(failures.contains { $0.check == "research" && $0.detail.hasPrefix("expected a page about Grave Creek") })
        #expect(failures.contains(.init(check: "summary", detail: "doesn't name Rogue River")))
    }
}

// MARK: - The recorded web

/// Serves the fixtures as the map service, Wikipedia and Wikivoyage would answer, and
/// records every request. The map can be made to turn requests away first.
final class RecordedWeb: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var mapFailures: [Int]
    private var _requested: [URL] = []
    private var _mapCalls = 0

    init(mapFailures: [Int] = []) throws { self.mapFailures = mapFailures }

    var requested: [URL] { lock.withLock { _requested } }
    var mapCalls: Int { lock.withLock { _mapCalls } }

    static func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/rogue"))
        return try Data(contentsOf: url)
    }

    static func pages(_ site: String) throws -> [String: String] {
        try JSONDecoder().decode([String: String].self, from: fixture("\(site)-pages"))
    }

    /// Every recorded page's text, by title: what the quote check reads facts against.
    static func allPages() throws -> [String: String] {
        try pages("wikipedia").merging(pages("wikivoyage")) { a, _ in a }
    }

    func data(from url: URL) async throws -> Data {
        let failure: Int? = lock.withLock {
            _requested.append(url)
            guard url.host() == "overpass-api.de" else { return nil }
            _mapCalls += 1
            return mapFailures.isEmpty ? nil : mapFailures.removeFirst()
        }
        if let failure { throw HTTPError.status(failure, url) }

        let host = url.host() ?? ""
        if host == "overpass-api.de" { return try Self.fixture("overpass") }
        let site = host == "en.wikivoyage.org" ? "wikivoyage" : host == "en.wikipedia.org" ? "wikipedia" : nil
        guard let site else { throw HTTPError.status(404, url) }
        let query = Dictionary(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map { ($0.name, $0.value ?? "") } ?? [],
                               uniquingKeysWith: { a, _ in a })

        if query["list"] == "geosearch" {
            return site == "wikipedia" ? try Self.fixture("wikipedia-geosearch") : Data(#"{"query":{"geosearch":[]}}"#.utf8)
        }
        if query["list"] == "search" {
            let titles = try JSONDecoder().decode([String: [String]].self, from: Self.fixture("\(site)-search"))[query["srsearch"] ?? ""] ?? []
            return try JSONSerialization.data(withJSONObject: ["query": ["search": titles.map { ["title": $0, "snippet": ""] }]])
        }
        if query["prop"] == "coordinates|description" { return try Self.fixture("\(site)-details") }
        if query["prop"] == "extracts", let title = query["titles"] {
            guard let text = try Self.pages(site)[title] else {
                return try JSONSerialization.data(withJSONObject: ["query": ["pages": ["-1": ["title": title, "missing": ""]]]])
            }
            return try JSONSerialization.data(withJSONObject: ["query": ["pages": ["1": ["title": title, "extract": text]]]])
        }
        throw HTTPError.status(404, url)
    }
}

// MARK: - The scripted model

/// Answers each step as a careful model would, from fixtures: a plan with one search, the
/// facts in Fixtures/rogue/model-facts.json for each page (one with a quote the page doesn't
/// have), and a summary that uses only the places and facts it's given.
final class ScriptedModel: ResearchModel, @unchecked Sendable {
    let id = "scripted"
    private let facts: [String: [[String: String]]]
    private let lock = NSLock()
    private var _prompts: [String] = []

    init() throws {
        facts = try JSONDecoder().decode([String: [[String: String]]].self, from: RecordedWeb.fixture("model-facts"))
    }

    var prompts: [String] { lock.withLock { _prompts } }

    func contextTokens() async throws -> Int { 32_768 }

    func respond(instructions: String, prompt: String, schema: JSONSchema) async throws -> Data {
        lock.withLock { _prompts.append(prompt) }
        let reply: [String: Any]
        switch schema.name {
        case "research_plan":
            reply = ["queries": ["Rogue River rafting"], "questions": []]
        case "extracted":
            // "Page: Grave Creek (Oregon) (en.wikipedia.org)": the title is all but the host.
            let line = prompt.split(separator: "\n").first { $0.hasPrefix("Page: ") }.map { String($0.dropFirst(6)) } ?? ""
            let title = line.range(of: " (", options: .backwards).map { String(line[..<$0.lowerBound]) } ?? line
            let found = (facts[title] ?? []).map { f -> [String: Any] in
                ["label": f["label"]!, "value": f["value"]!, "number": NSNull(), "unit": "none", "scope": "place",
                 "fieldID": "", "quote": f["quote"]!, "appliesTo": ""]
            }
            reply = ["facts": found, "suggestedFields": [], "camps": []]
        case "day_writing":
            let lines = prompt.split(separator: "\n").map(String.init)
            let place = lines.first { $0.hasPrefix("Places: ") }.map { String($0.dropFirst(8)).components(separatedBy: "; ")[0] } ?? "the river"
            let about = lines.first { $0.hasPrefix("About the place") }
                .map { String($0[$0.index(after: $0.firstIndex(of: ":")!)...]).components(separatedBy: "; ").prefix(2) } ?? []
            var summary = "We put in at \(place) and rafted downstream."
            for fact in about { summary += " \(fact.trimmingCharacters(in: .whitespaces))." }
            reply = ["title": "Rafting from \(place)", "summary": summary, "prompts": ["Which rapid will you remember from \(place)?"]]
        default:
            throw ResearchModelError.invalidOutput("unexpected step \(schema.name)")
        }
        return try JSONSerialization.data(withJSONObject: reply)
    }
}
