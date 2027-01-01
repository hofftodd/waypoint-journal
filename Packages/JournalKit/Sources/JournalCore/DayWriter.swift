import Foundation

/// The facts the writer sees for one day: plain values, no photos, never the user's entry.
public struct DayFacts: Codable, Hashable, Sendable {
    public var date: Date
    public var activity: ActivityKind
    public var tripPath: [String]          // ["New Zealand 2026", "Routeburn"]
    public var places: [String]
    public var weather: String?            // "Partly cloudy, 18°C / 6°C, wind 20 km/h NW"
    public var fieldLines: [String]        // "Fish caught: brown trout 52 cm on a cicada"
    public var night: String?              // "Camped at Lake Mackenzie Hut"
    public var travel: String?             // "Drove about 3.5 h to Queenstown, 147 km away"
    public var facts: [String]             // accepted discovered facts, "label: value"

    public init(date: Date, activity: ActivityKind, tripPath: [String] = [], places: [String] = [], weather: String? = nil,
                fieldLines: [String] = [], night: String? = nil, travel: String? = nil, facts: [String] = []) {
        self.date = date; self.activity = activity; self.tripPath = tripPath; self.places = places
        self.weather = weather; self.fieldLines = fieldLines; self.night = night; self.travel = travel; self.facts = facts
    }

    /// The facts as the prompt text.
    public var promptText: String {
        var lines = ["Date: \(date.formatted(date: .complete, time: .omitted))", "Activity: \(activity.title)"]
        if !tripPath.isEmpty { lines.append("Trip: \(tripPath.joined(separator: " › "))") }
        if !places.isEmpty { lines.append("Places: \(places.joined(separator: "; "))") }
        if let weather { lines.append("Weather: \(weather)") }
        lines += fieldLines
        if let travel { lines.append("After the activity: \(travel)") }
        if let night { lines.append("Night: \(night)") }
        if !facts.isEmpty { lines.append("About the place (from reference pages, not from the traveller's day): " + facts.joined(separator: "; ")) }
        return lines.joined(separator: "\n")
    }
}

public struct DayWriting: Codable, Hashable, Sendable {
    public var title: String
    public var summary: String
    public var prompts: [String]
    /// Which model wrote it ("template" for the fallback).
    public var modelID: String
}

/// Title, summary and writing prompts for a day (docs/plan.md, Summary and prompts).
/// The summary is separate from the user's entry and never written into it.
public enum DayWriter {
    /// Part of what a summary is based on (`runBasis`): raised when what the writer is given
    /// changes for every day, so the summaries written before are written again once. 2: whole
    /// feet and metres ("3,906.7 feet" before).
    public static let basisVersion = 2

    static let schema = JSONSchema(name: "day_writing", root: JSONSchema.object([
        "title": JSONSchema.string("A short title for the day, 2 to 6 words, no date."),
        "summary": JSONSchema.string("3 to 5 plain sentences in the first person plural, only from the facts given."),
        "prompts": JSONSchema.array(JSONSchema.string("A question that helps the traveller write about this day."), maxItems: 3),
    ]))

    static let instructions = """
    You help a traveller keep a journal. From the facts given, write a short title, a 3 to 5 \
    sentence summary and up to 3 writing prompts. Use only the facts given; never invent \
    names, numbers, people, sights, feelings or events. Plain, warm, specific language; no \
    exclamation marks.

    The lines before "About the place" are what the traveller did and recorded that day. \
    "About the place" is background from reference pages: true of the place in general, not \
    something the traveller saw, did, caught or noted. Use at most two of those facts, only \
    ones that fit the date and activity, and word them as background about the place, never \
    as the traveller's experience.

    A line "After the activity" is travel at the end of the day, after the activity: mention it, \
    so the summary doesn't read as if the activity ended where the night was.

    "Indoor: yes" means the activity was indoors (a trainer or a gym): don't describe weather, \
    scenery or a route as part of it.

    Prompts are open questions about what the traveller did that day, naming the day's own \
    places. Don't ask about things that only appear under "About the place".
    """


    /// Falls back to the template when no model can write. Throws only when the model is
    /// busy (`ResearchModelError.busy`), so the caller can wait for it.
    public static func write(_ facts: DayFacts, using chain: ResearchModelChain) async throws -> DayWriting {
        let reply: (data: Data, modelID: String)?
        do {
            reply = try await chain.respond(instructions: instructions, prompt: facts.promptText, schema: schema)
        } catch ResearchModelError.busy(let why) {
            throw ResearchModelError.busy(why)
        } catch {
            reply = nil
        }
        if let (data, modelID) = reply,
           let raw = try? JSONDecoder().decode(Raw.self, from: data),
           !raw.title.isEmpty, case let summary = clean(raw.summary), !summary.isEmpty {
            return DayWriting(title: raw.title, summary: summary, prompts: Array(raw.prompts.prefix(3)), modelID: modelID)
        }
        return template(facts)
    }

    private struct Raw: Decodable { var title: String; var summary: String; var prompts: [String] }

    /// Complete sentences only. Small models sometimes run on past the summary and echo the
    /// facts they were given ("…was easy.  ), 5 mi, Easy, Muddy trail"): cut at a stray
    /// closing bracket, then back to the last full stop.
    public static func clean(_ text: String) -> String {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var depth = 0
        for (i, ch) in zip(t.indices, t) {
            if ch == "(" { depth += 1 }
            if ch == ")" {
                if depth == 0 { t = String(t[..<i]); break }
                depth -= 1
            }
        }
        if let end = t.lastIndex(where: { ".!?".contains($0) }) { t = String(t[...end]) } else { return "" }
        return t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    /// Plain fallback when no model is available.
    public static func template(_ facts: DayFacts) -> DayWriting {
        let place = facts.places.first
        let title = [[.travel, .home].contains(facts.activity) ? nil : facts.activity.title, place].compactMap { $0 }.joined(separator: " at ")
        var sentences: [String] = []
        if let place {
            let others = facts.places.dropFirst().prefix(3)
            sentences.append(others.isEmpty ? "We spent the day around \(place)." : "We went from \(place) to \(others.joined(separator: ", ")).")
        }
        if let w = facts.weather { sentences.append("Weather: \(w).") }
        if let t = facts.travel { sentences.append("\(t).") }
        if let n = facts.night { sentences.append("\(n).") }
        let prompts: [String] = switch facts.activity {
        case .home: ["What was the best part of today?", "What's on your mind?"]
        case .fishing: ["What worked today, and what didn't?", "Which fish will you remember?"]
        case .skiing: ["What was the best run of the day?", "How was the snow?"]
        case .backcountrySkiing: ["Which run was worth the climb?", "What did the snowpack tell you?"]
        case .hiking: ["What was the hardest part of the trail?", "What did you see from the top?"]
        case .biking: ["Where did you stop along the way?", "How did the legs feel?"]
        case .rafting: ["Which rapid will you remember?", "What was camp like tonight?"]
        case .camping: ["What was the campsite like?", "What did you cook?"]
        case .roadTrip: ["What was the best view from the road?", "Where did you stop?"]
        case .travel: ["What surprised you today?", "What would you tell a friend about today?"]
        }
        return DayWriting(title: title.isEmpty ? facts.date.formatted(.dateTime.weekday(.wide)) : title,
                          summary: sentences.joined(separator: " "), prompts: prompts, modelID: "template")
    }
}
