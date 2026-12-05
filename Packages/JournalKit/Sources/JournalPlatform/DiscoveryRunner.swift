import Foundation
import PDFKit
import OSLog
import JournalCore
import JournalStore

/// Researches a day's place and activity (docs/plan.md, Discovery → Pipeline) and applies
/// what survives verification: facts, field values, extra fields, and wilderness camps.
@MainActor
public struct DiscoveryRunner {
    let http: any HTTPClient
    let chain: ResearchModelChain
    let wikipedia: WikipediaProvider
    let wikivoyage: WikipediaProvider
    let overpass: OverpassProvider
    let maxPages = 6
    static let log = Logger(subsystem: "com.hoffmannet.WaypointJournal", category: "discovery")

    public init(http: any HTTPClient = URLSessionHTTPClient(), chain: ResearchModelChain) {
        self.http = http
        self.chain = chain
        wikipedia = WikipediaProvider(http: http)
        wikivoyage = WikipediaProvider(http: http, host: "en.wikivoyage.org", id: "wikivoyage")
        overpass = OverpassProvider(http: http)
    }

    /// Nights on this day that research could help name.
    static func wantsCamps(_ day: JournalDay) -> Bool {
        guard [.rafting, .hiking, .camping, .biking].contains(day.activity) else { return false }
        return (day.overnight?.confidence ?? .unknown) < .researched
    }

    /// What a run did, for the log and for comparing models (`journal-eval`).
    public struct Report: Sendable {
        public var queries: [String] = []
        public var pages: [String] = []
        /// Model that read each page (nil when none could).
        public var readers: [String?] = []
        public var chunksRead = 0
        public var invalidReplies = 0
        /// Facts the models proposed, and how many passed the quote check.
        public var proposed = 0
        public var verified = 0
        /// Verified facts that named a field but didn't fit it (a sentence for a number).
        public var misfits = 0
        public var camps = 0
        public init() {}
    }

    @discardableResult
    public func run(for day: JournalDay, at coordinate: Coordinate) async throws -> Report {
        var report = Report()
        // 2. Gather
        let features = (try? await overpass.features(near: coordinate, within: 5000)) ?? []
        let specs = ActivityCatalog.fields(for: day.activity)
        let unfilled = Dictionary(uniqueKeysWithValues: specs
            .filter { !$0.source.isMeasured && $0.kind.takesAFact && day.fields[$0.id] == nil }
            .map { ($0.id, $0.label) })
        let context = DiscoveryContext(activity: day.activity, date: day.date, coordinate: coordinate,
                                       placeNames: day.sortedVisits.compactMap(\.name),
                                       features: features, unfilledFields: unfilled,
                                       lookingForCamps: Self.wantsCamps(day))

        // 3. Plan, then search
        let plan = try await DiscoverySteps.plan(context, using: chain)
        report.queries = plan.queries
        // Pages known to be about here: within 10 km, or linked from a nearby map feature.
        var results: [SearchResult] = (try? await wikipedia.nearby(coordinate, radiusMetres: 10000, limit: 3)) ?? []
        let linked = features.compactMap(\.wikipedia).filter { $0.hasPrefix("en:") }.map { String($0.dropFirst(3)) }
        results += linked.prefix(2).map { SearchResult(title: $0, url: URL(string: "https://en.wikipedia.org/wiki/\($0.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0)")!, snippet: "", providerID: "wikipedia") }

        // Text search ignores location, so its pages must show they're about here.
        let nearbyNames = features.map(\.name) + context.placeNames + day.fieldTexts
        for query in plan.queries {
            for (provider, limit) in [(wikipedia, 4), (wikivoyage, 2)] {
                let found = (try? await provider.search(query, near: coordinate, limit: limit)) ?? []
                let where_ = (try? await provider.coordinates(of: found.map(\.title))) ?? [:]
                for result in found {
                    if PageRelevance.isAboutHere(title: result.title, pageCoordinate: where_[result.title],
                                                 day: coordinate, nearbyNames: nearbyNames) {
                        results.append(result)
                    } else {
                        Self.log.info("Skipped \(result.title, privacy: .public): not about here")
                    }
                }
            }
        }
        var seen = Set<String>()
        let pages = results.filter { seen.insert($0.title.lowercased()).inserted }.prefix(maxPages)

        // 4–6. Fetch, extract, verify
        var facts: [DiscoveredFact] = []
        var camps: [CampListing] = []
        var extraFields: [SuggestedField] = []
        var unreachable = Set<String>()
        for result in pages {
            guard let page = await fetch(result) else { continue }
            if context.lookingForCamps {
                // Common guide formats need no model (CampListParser); the model covers the rest.
                camps += CampListParser.parse(page.text, sourceURL: page.url,
                                              utmZone: TripCamps.utmZone(for: coordinate),
                                              northernHemisphere: coordinate.latitude >= 0)
            }
            let reading = await DiscoverySteps.read(page, for: context, using: chain, unreachable: &unreachable)
            report.pages.append(page.title)
            report.readers.append(reading.modelID)
            report.chunksRead += reading.chunksRead
            report.invalidReplies += reading.invalidReplies
            for extraction in reading.extractions {
                report.proposed += extraction.facts.count
                for candidate in extraction.facts {
                    if case .success(let fact) = FactVerifier.verify(candidate, page: page, day: day.interval, timeZone: day.timeZone) {
                        facts.append(fact)
                        report.verified += 1
                        if let id = fact.fieldID, let spec = specs.first(where: { $0.id == id }), FactFit.value(fact, for: spec) == nil {
                            report.misfits += 1
                        }
                    }
                }
                camps += extraction.camps.filter { FactVerifier.verify($0, page: page) }
                extraFields += extraction.suggestedFields
            }
        }
        report.camps = camps.count
        Self.log.info("research: \(report.pages.count) pages, \(report.proposed) facts proposed, \(report.verified) verified, \(report.misfits) misfits, read by \(Set(report.readers.compactMap { $0 }).sorted().joined(separator: ", "), privacy: .public)")

        // 7–8. Merge and apply
        apply(facts: facts, fields: extraFields, to: day)
        if !camps.isEmpty {
            // On a trip, every night is aligned against the trip's camp lists together;
            // a day on its own can only match by coordinate.
            if let trip = day.trip, let modelContext = day.modelContext {
                TripCamps.add(camps, to: trip, in: modelContext)
            } else {
                applyCamps(camps, to: day)
            }
        }
        return report
    }

    /// Wikipedia and Wikivoyage pages come from their APIs as plain text; anything else is
    /// fetched and reduced to text (HTML or PDF).
    private func fetch(_ result: SearchResult) async -> SourceDocument? {
        if result.providerID == "wikipedia" || result.providerID == "wikivoyage" {
            let api = result.providerID == "wikipedia" ? wikipedia : wikivoyage
            return try? await api.page(title: result.title)
        }
        guard let data = try? await http.data(from: result.url) else { return nil }
        if data.starts(with: Data("%PDF".utf8)), let pdf = PDFDocument(data: data), let text = pdf.string {
            return SourceDocument(url: result.url, title: result.title, text: text)
        }
        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        return HTMLText.document(html: html, url: result.url)
    }

    private func apply(facts: [DiscoveredFact], fields: [SuggestedField], to day: JournalDay) {
        // Dedupe by label (keep the first, which came from the most relevant page); skip ones dismissed before.
        let dismissed = Set(day.discoveredFacts.filter { $0.status == .dismissed }.map { $0.label.lowercased() })
        var existing = Set(day.discoveredFacts.map { $0.label.lowercased() })
        var merged = day.discoveredFacts
        for fact in facts where !dismissed.contains(fact.label.lowercased()) && existing.insert(fact.label.lowercased()).inserted {
            merged.append(fact)
            if merged.filter({ $0.status != .dismissed }).count >= 12 { break }
        }
        day.discoveredFacts = merged

        // Facts that name a field fill it when they fit it, unless the user already did.
        let specs = ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs
        var values = day.fields
        for fact in merged where fact.status != .dismissed {
            guard let id = fact.fieldID, let spec = specs.first(where: { $0.id == id }),
                  let value = FactFit.value(fact, for: spec) else { continue }
            values.setAutomatically(id, value)
        }
        values.removeMisfits(specs: specs)
        day.fields = values

        // Up to 5 suggested fields that aren't already in the catalog.
        let taken = Set((ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs).map { $0.label.lowercased() })
        var extras = day.extraFieldSpecs
        for f in fields where !taken.contains(f.label.lowercased()) && extras.count < 5 {
            let kind: FieldKind = switch f.kind {
            case "number": .number(f.unit ?? .none)
            case "integer": .integer
            case "toggle": .toggle
            case "choice" where !f.choices.isEmpty: .choice(f.choices)
            default: .text
            }
            let id = "\(day.activity.rawValue).extra.\(f.label.lowercased().filter { $0.isLetter || $0.isNumber })"
            guard !extras.contains(where: { $0.id == id }) else { continue }
            extras.append(FieldSpec(id, f.label, kind, section: "Found for this place"))
        }
        day.extraFieldSpecs = extras
    }

    /// Match a night outside any trip to a researched camp list, by coordinate only.
    private func applyCamps(_ camps: [CampListing], to day: JournalDay) {
        guard let stay = day.overnight, let c = stay.waypoint.coordinate else { return }
        let nearest = camps.compactMap { camp in camp.coordinate.map { (camp, $0.distance(to: c)) } }
            .filter { $0.1 <= 300 }.min { $0.1 < $1.1 }?.0
        guard let camp = nearest else { return }
        var w = stay.waypoint
        w.name = camp.name
        w.notes = camp.description
        day.suggestOvernight(OvernightStay(waypoint: w, confidence: .researched,
                                           reason: "Matches \(camp.name) on a camp list (\(camp.sourceURL.host() ?? "source"))",
                                           hoursAtLocation: stay.hoursAtLocation))
    }
}

private extension JournalDay {
    /// Text the user or the draft put in the day's fields ("River Trail: Aspen Camp to
    /// almost Benham Falls"), for telling whether a page names something on the day.
    var fieldTexts: [String] {
        fields.values.values.compactMap { if case .text(let t) = $0 { t } else { nil } } + [title]
    }
}
