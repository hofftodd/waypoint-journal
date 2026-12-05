import Foundation

/// What a research run is about (docs/plan.md, Discovery → Pipeline).
public struct DiscoveryContext: Codable, Hashable, Sendable {
    public var activity: ActivityKind
    public var date: Date
    public var coordinate: Coordinate
    public var placeNames: [String]          // reverse geocode, visits
    public var features: [NearbyFeature]     // OSM within 5 km
    /// Field ids the day still has no value for, with labels: ["fishing.waterTemp": "Water temp"].
    public var unfilledFields: [String: String]
    /// Set when the run is looking for wilderness camps (docs/plan.md, Nights).
    public var lookingForCamps: Bool

    public init(activity: ActivityKind, date: Date, coordinate: Coordinate, placeNames: [String], features: [NearbyFeature],
                unfilledFields: [String: String], lookingForCamps: Bool = false) {
        self.activity = activity; self.date = date; self.coordinate = coordinate; self.placeNames = placeNames
        self.features = features; self.unfilledFields = unfilledFields; self.lookingForCamps = lookingForCamps
    }

    var promptText: String {
        var lines = [
            "Activity: \(activity.title)",
            "Date: \(date.formatted(.iso8601.year().month().day()))",
            "Location: \(coordinate.formatted)",
        ]
        if !placeNames.isEmpty { lines.append("Place names: \(placeNames.joined(separator: "; "))") }
        let named = features.prefix(25).map { "\($0.name) (\($0.kind))" }
        if !named.isEmpty { lines.append("Nearby: \(named.joined(separator: "; "))") }
        if !unfilledFields.isEmpty {
            lines.append("Still unknown: " + unfilledFields.sorted { $0.key < $1.key }.map { "\($0.value) [\($0.key)]" }.joined(separator: "; "))
        }
        if lookingForCamps { lines.append("Also find: a list of named campsites for this river or trail, with river miles or locations.") }
        return lines.joined(separator: "\n")
    }
}

public struct ResearchPlan: Codable, Hashable, Sendable {
    public var queries: [String]
    public var questions: [String]
}

public struct SuggestedField: Codable, Hashable, Sendable {
    public var label: String
    /// "text", "number", "integer", "toggle" or "choice".
    public var kind: String
    public var unit: UnitKind?
    public var choices: [String]
    public var why: String
}

/// The structured model steps of the pipeline: plan, extract, merge. Each is one small call
/// that fits a small model's context; code does the searching, fetching and checking.
public enum DiscoverySteps {
    static let instructions = """
    You research conditions and background for a traveller's journal. Work only from the \
    text you are given. Never invent facts, numbers, names or sources. If the text doesn't \
    say something, leave it out.
    """

    // MARK: 1. Plan

    static let planSchema = JSONSchema(name: "research_plan", root: JSONSchema.object([
        "queries": JSONSchema.array(JSONSchema.string("A web or encyclopedia search query, specific to this place and activity."), maxItems: 5),
        "questions": JSONSchema.array(JSONSchema.string("A question the research should answer."), maxItems: 5),
    ]))

    public static func plan(_ context: DiscoveryContext, using chain: ResearchModelChain) async throws -> ResearchPlan {
        let prompt = """
        Plan research for this journal day. Suggest searches that would find facts worth \
        recording for this activity at this place on this date: conditions that day (water, \
        snow, tides, weather events), what the place is known for, and anything in "Still unknown".

        \(context.promptText)
        """
        let (data, _) = try await chain.respond(instructions: instructions, prompt: prompt, schema: planSchema)
        var plan = try JSONDecoder().decode(ResearchPlan.self, from: data)
        plan.queries = Array(plan.queries.prefix(5))
        return plan
    }

    /// Searches to make when no model could plan any: the day's own place names, with the
    /// activity. Research then still reads the subject's page and what's nearby.
    public static func fallbackPlan(_ context: DiscoveryContext) -> ResearchPlan {
        let names = (context.placeNames + context.features.prefix(3).map(\.name)).reduce(into: [String]()) { out, name in
            if !out.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) { out.append(name) }
        }
        return ResearchPlan(queries: names.prefix(3).map { "\($0) \(context.activity.title.lowercased())" }, questions: [])
    }

    // MARK: 2. Extract (one chunk of one page)

    static let extractSchema = JSONSchema(name: "extracted", root: JSONSchema.object([
        "facts": JSONSchema.array(JSONSchema.object([
            "label": JSONSchema.string("Short label, e.g. \"Low tide\", \"Species\", \"Water temperature\"."),
            "value": JSONSchema.string("The value as the page states it."),
            "number": JSONSchema.number("The value as a number in SI units (°C, m³/s, cm, m), or null.", nullable: true),
            "unit": JSONSchema.string("The unit kind of `number`.", enum: UnitKind.allCases.map(\.rawValue)),
            "scope": JSONSchema.string("day: true of this date only; place: true of the place on any day.", enum: ["day", "place"]),
            "fieldID": JSONSchema.string("The [field id] from Still unknown that this fills, or \"\"."),
            "quote": JSONSchema.string("The exact sentence or table row from the text that states it, copied character for character."),
            "appliesTo": JSONSchema.string("For day facts, the date the text gives (yyyy-MM-dd), or \"\"."),
        ]), maxItems: 8),
        "suggestedFields": JSONSchema.array(JSONSchema.object([
            "label": JSONSchema.string("A field worth recording for this activity here, not already listed."),
            "kind": JSONSchema.string(enum: ["text", "number", "integer", "toggle", "choice"]),
            "unit": JSONSchema.string(enum: UnitKind.allCases.map(\.rawValue)),
            "choices": JSONSchema.array(JSONSchema.string(), maxItems: 8),
            "why": JSONSchema.string("One short reason."),
        ]), maxItems: 3),
        "camps": JSONSchema.array(JSONSchema.object([
            "name": JSONSchema.string(),
            "riverMile": JSONSchema.number("River or trail mile as printed, or null.", nullable: true),
            "kilometres": JSONSchema.boolean("True if the text gives kilometres rather than miles."),
            "side": JSONSchema.string(enum: ["left", "right", ""]),
            "description": JSONSchema.string(),
            "quote": JSONSchema.string("The exact text listing this camp."),
        ]), maxItems: 40),
    ]))

    public struct Extraction: Sendable {
        public var facts: [CandidateFact]
        public var suggestedFields: [SuggestedField]
        public var camps: [CampListing]
    }

    private struct RawExtraction: Decodable {
        struct Fact: Decodable { var label, value: String; var number: Double?; var unit: String?; var scope: String; var fieldID: String?; var quote: String; var appliesTo: String? }
        struct Camp: Decodable { var name: String; var riverMile: Double?; var kilometres: Bool?; var side: String?; var description: String?; var quote: String }
        var facts: [Fact]
        var suggestedFields: [SuggestedField]?
        var camps: [Camp]?
    }

    public static func extract(_ context: DiscoveryContext, chunk: String, from page: SourceDocument,
                               using chain: ResearchModelChain) async throws -> Extraction {
        let prompt = """
        From the page text below, pull out facts useful for this journal day. Every fact needs \
        a quote copied exactly from the text. \(context.lookingForCamps ? "List every named campsite the text gives." : "Leave camps empty.")

        \(context.promptText)

        Page: \(page.title) (\(page.url.host() ?? ""))
        ---
        \(chunk)
        ---
        """
        let (data, _) = try await chain.respond(instructions: instructions, prompt: prompt, schema: extractSchema)
        let raw = try JSONDecoder().decode(RawExtraction.self, from: data)
        let dayFormat = Date.ISO8601FormatStyle().year().month().day()
        return Extraction(
            facts: raw.facts.map { f in
                CandidateFact(label: f.label, value: f.value, number: f.number, unit: f.unit.flatMap(UnitKind.init(rawValue:)),
                              scope: FactScope(rawValue: f.scope) ?? .place,
                              fieldID: (f.fieldID?.isEmpty ?? true) ? nil : f.fieldID, quote: f.quote,
                              appliesTo: f.appliesTo.flatMap { try? dayFormat.parse($0) })
            },
            suggestedFields: raw.suggestedFields ?? [],
            camps: (raw.camps ?? []).map { c in
                CampListing(name: c.name, riverMile: c.riverMile, milesAreKilometres: c.kilometres ?? false,
                            side: c.side.flatMap(RiverSide.init(rawValue:)), description: c.description ?? "",
                            sourceURL: page.url, quote: c.quote)
            }
        )
    }

    // MARK: 2b. Extract from a whole page

    /// What reading one page gave, and which model read it.
    public struct PageReading: Sendable {
        public var extractions: [Extraction] = []
        /// The model that read the page; nil when none could.
        public var modelID: String?
        public var chunksRead = 0
        /// Chunks whose reply wasn't the JSON asked for.
        public var invalidReplies = 0
    }

    /// Reads a page with the first model in `chain` that works, cutting the text to that
    /// model's own context window: a 32K model gets the page in a piece or two, the 8K
    /// on-device model in several (sizing every model's chunks for the smallest wasted the
    /// big ones). A model that can't be reached is added to `unreachable` and skipped for
    /// the rest of the run; the next model starts the page again with its own chunks.
    /// Throws only when a model is busy (`ResearchModelError.busy`): the research should
    /// wait for it rather than carry on with a lesser one.
    public static func read(_ page: SourceDocument, for context: DiscoveryContext, using chain: ResearchModelChain,
                            maxChunks: Int = 4, unreachable: inout Set<String>) async throws -> PageReading {
        for model in chain.models where !unreachable.contains(model.id) {
            guard let window = try? await model.contextTokens() else {
                unreachable.insert(model.id)
                continue
            }
            var reading = PageReading(modelID: model.id)
            var gaveUp = false
            for chunk in chunks(of: page.text, contextTokens: window).prefix(maxChunks) {
                do {
                    reading.extractions.append(try await extract(context, chunk: chunk, from: page, using: ResearchModelChain([model])))
                    reading.chunksRead += 1
                } catch is CancellationError {
                    return reading
                } catch ResearchModelError.invalidOutput {
                    reading.invalidReplies += 1
                    reading.chunksRead += 1
                } catch ResearchModelError.busy(let why) {
                    throw ResearchModelError.busy(why)
                } catch {
                    gaveUp = true
                    break
                }
            }
            // It answered for some of the page: keep that rather than start again.
            if !gaveUp || reading.chunksRead > 0 { return reading }
            unreachable.insert(model.id)
        }
        return PageReading()
    }

    /// Split page text into chunks that fit the model: about 3 characters per token, leaving
    /// room for the prompt and the answer.
    public static func chunks(of text: String, contextTokens: Int) -> [String] {
        let budget = max(1500, (contextTokens - 1500) * 3)
        var out: [String] = []
        var current = ""
        for paragraph in text.components(separatedBy: "\n") {
            if current.count + paragraph.count + 1 > budget, !current.isEmpty {
                out.append(current); current = ""
            }
            if paragraph.count > budget {
                var rest = Substring(paragraph)
                while !rest.isEmpty { out.append(String(rest.prefix(budget))); rest = rest.dropFirst(budget) }
            } else {
                current += (current.isEmpty ? "" : "\n") + paragraph
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
