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

    /// - Parameter mapRetryDelays: seconds to wait before each further try of a busy map
    ///   service (`OverpassProvider.retryDelays`); tests pass zeros.
    public init(http: any HTTPClient = URLSessionHTTPClient(), chain: ResearchModelChain, mapRetryDelays: [Double] = [3, 8]) {
        self.http = http
        self.chain = chain
        wikipedia = WikipediaProvider(http: http)
        wikivoyage = WikipediaProvider(http: http, host: "en.wikivoyage.org", id: "wikivoyage")
        overpass = OverpassProvider(http: http, retryDelays: mapRetryDelays)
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
        /// The map service couldn't be reached, so the day's river, peak or hut wasn't known.
        public var mapUnavailable = false
        public init() {}
    }

    /// The map of what's around the day couldn't be had; research is worth trying later.
    public struct MapUnavailable: Error, CustomStringConvertible {
        public var description: String { "the map service (Overpass) is busy or unreachable" }
    }

    @discardableResult
    /// - Parameter requireMap: fail (to be tried again later) when the map service can't
    ///   be reached, not research without it. Without the map the day's subject is unknown:
    ///   a day rafting the Rogue read only about the creek at the put-in.
    public func run(for day: JournalDay, at coordinate: Coordinate, requireMap: Bool = false) async throws -> Report {
        var report = Report()
        // 2. Gather
        let features: [NearbyFeature]
        do {
            // Houses come back unnamed, for the night; research wants only named places.
            features = try await overpass.features(near: coordinate, within: 5000).filter { !$0.name.isEmpty }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            Self.log.info("research: no map features (\(String(describing: error), privacy: .public))")
            if requireMap { throw MapUnavailable() }
            features = []
            report.mapUnavailable = true
        }
        let specs = ActivityCatalog.fields(for: day.activity)
        let unfilled = Dictionary(uniqueKeysWithValues: specs
            .filter { $0.researchFills && day.fields[$0.id] == nil }
            .map { ($0.id, $0.label) })
        let context = DiscoveryContext(activity: day.activity, date: day.date, coordinate: coordinate,
                                       placeNames: PlaceNames.places(day.activityVisits.compactMap(\.name)),
                                       features: features, unfilledFields: unfilled,
                                       lookingForCamps: Self.wantsCamps(day))

        // 3. Plan, then search
        // A model that can't plan (unreachable, or a muddled reply) doesn't stop the research.
        let plan: ResearchPlan
        var planError: (any Error)?
        do {
            plan = try await DiscoverySteps.plan(context, using: chain)
        } catch is CancellationError {
            throw CancellationError()
        } catch ResearchModelError.busy(let why) {
            throw ResearchModelError.busy(why)      // wait for the model the user chose
        } catch {
            Self.log.info("research: no plan from a model (\(String(describing: error), privacy: .public)); searching for the day's place names")
            plan = DiscoverySteps.fallbackPlan(context)
            planError = error
        }
        report.queries = plan.queries
        // Which pages to read, most to the point first (docs/plan.md, Discovery → Pages):
        // the day's subject (its river, peak or hut), then what's close by, then what the
        // model's searches found. Pages of the wrong kind are dropped throughout.
        func result(_ title: String) -> SearchResult {
            let path = title.replacingOccurrences(of: " ", with: "_").addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
            return SearchResult(title: title, url: URL(string: "https://en.wikipedia.org/wiki/\(path)") ?? URL(string: "https://en.wikipedia.org/wiki/Main_Page")!,
                                snippet: "", providerID: "wikipedia")
        }
        var results: [SearchResult] = []
        func keep(_ candidates: [SearchResult], details: [String: PageDetails], limit: Int, mustBeHere: Bool) {
            var kept = 0
            for candidate in candidates where kept < limit {
                let info = details[candidate.title]
                if PageRelevance.isOffTopic(title: candidate.title, description: info?.description, for: day.activity) {
                    Self.log.info("Skipped \(candidate.title, privacy: .public): \(info?.description ?? "wrong kind of page", privacy: .public)")
                } else if mustBeHere, !PageRelevance.isAboutHere(title: candidate.title, pageCoordinate: info?.coordinate, day: coordinate, nearbyNames: nearbyNames) {
                    Self.log.info("Skipped \(candidate.title, privacy: .public): not about here")
                } else {
                    results.append(candidate)
                    kept += 1
                }
            }
        }
        let nearbyNames = features.map(\.name) + context.placeNames + day.fieldTexts

        // 1. The subject: its own page from the map, or else the page with its name.
        for feature in PageRelevance.subjects(of: day.activity, among: features).prefix(3) {
            if let tag = feature.wikipedia, tag.hasPrefix("en:") {
                results.append(result(String(tag.dropFirst(3))))
            } else if let hit = ((try? await wikipedia.search(feature.name, near: coordinate, limit: 5)) ?? [])
                        .first(where: { PageRelevance.isPage($0.title, for: feature.name) }) {
                let info = (try? await wikipedia.details(of: [hit.title])) ?? [:]
                keep([hit], details: info, limit: 1, mustBeHere: true)
            }
        }
        // The day's own stops are subjects too: "Mataura River" as a stop, when the map found
        // no river within reach of the day's coordinate.
        for name in context.placeNames.prefix(3) where !results.contains(where: { PageRelevance.isPage($0.title, for: name) }) {
            if let hit = ((try? await wikipedia.search(name, near: coordinate, limit: 5)) ?? [])
                .first(where: { PageRelevance.isPage($0.title, for: name) }) {
                let info = (try? await wikipedia.details(of: [hit.title])) ?? [:]
                keep([hit], details: info, limit: 1, mustBeHere: true)
            }
        }
        // 2. Other pages the map links to, and pages about places within 10 km.
        let linked = features.compactMap(\.wikipedia).filter { $0.hasPrefix("en:") }.map { result(String($0.dropFirst(3))) }
        let close = (try? await wikipedia.nearby(coordinate, radiusMetres: 10000, limit: 8)) ?? []
        let closeDetails = (try? await wikipedia.details(of: (linked + close).map(\.title))) ?? [:]
        keep(Array(linked.prefix(2)), details: closeDetails, limit: 2, mustBeHere: false)
        keep(close, details: closeDetails, limit: 3, mustBeHere: false)

        // 3. Text search ignores location, so its pages must show they're about here.
        for query in plan.queries {
            for (provider, limit) in [(wikipedia, 4), (wikivoyage, 2)] {
                let found = (try? await provider.search(query, near: coordinate, limit: limit)) ?? []
                let info = (try? await provider.details(of: found.map(\.title))) ?? [:]
                keep(found, details: info, limit: limit, mustBeHere: true)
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
            let reading = try await DiscoverySteps.read(page, for: context, using: chain, unreachable: &unreachable)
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
        // No model answered anything, for the plan or for any page: nothing was researched.
        // Fail, so the lookup is tried again later rather than marked done with nothing.
        if let planError, report.readers.allSatisfy({ $0 == nil }) { throw planError }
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
