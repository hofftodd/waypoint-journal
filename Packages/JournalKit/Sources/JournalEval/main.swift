import Foundation
import SwiftData
import JournalCore
import JournalStore
import JournalPlatform

// journal-eval: runs the app's own AI steps (choose the activity, research the place, write
// the summary) over a set of days, once per model, and writes a report to compare them
// (docs/models.md). Nothing here is a copy of the app's logic: it calls ActivityChooser,
// DiscoveryRunner and DayWriter, so what it measures is what the app would do.
//
//   swift run journal-eval --model apple.device --model qwen3.8-flash-next@http://studio.local:8080 \
//       [--real-days 3] [--only research] [--case deschutes] [--check] --out report.md
//
// Every run ends with regression checks (EvalChecks): pages each day must read, names its
// summary must use, quotes that must be on their pages, and no postcode or street address
// anywhere. With --check a failed check exits with status 1. The same checks run without a
// model or the network in the tests (JournalCoreTests/EvalChecksTests, JournalPlatformTests).

// MARK: - Cases

struct Case: Codable {
    struct Stop: Codable { var name: String; var category: String?; var minutes: Double }
    var id: String
    var name: String
    var activity: ActivityKind
    var date: String                       // yyyy-MM-dd
    var latitude: Double
    var longitude: Double
    var stops: [Stop] = []
    var motionMinutes: [String: Double] = [:]
    var trackKm: Double?
    var climbMetres: Double?
    var speedMPS: Double?
    var skiRuns: Int?
    var kmFromHome: Double?
    /// What the day's run must get right whatever the model (`--check`).
    var expect = EvalChecks.Expectations()

    /// Noon local time on the date: the ISO parser alone gives midnight UTC, which is the
    /// evening before in American time zones (the first runs wrote "Friday" for a Saturday).
    var day: Date {
        let parts = date.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return .now }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .now
    }
    var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }

    var signals: DaySignals {
        var track: TrackSummary?
        if let trackKm {
            var t = TrackSummary()
            t.distanceMetres = trackKm * 1000
            t.elevationGainMetres = climbMetres ?? 0
            t.averageMovingSpeedMPS = speedMPS ?? 0
            t.skiRuns = skiRuns ?? 0
            track = t
        }
        var motion: [MotionKind: Double] = [:]
        for (key, minutes) in motionMinutes { if let kind = MotionKind(rawValue: key) { motion[kind] = minutes * 60 } }
        var s = DaySignals(date: day, coordinate: coordinate,
                           visits: stops.map { VisitSignal(name: $0.name, poiCategory: $0.category, durationSeconds: $0.minutes * 60, coordinate: coordinate) },
                           track: track)
        s.motion = motion
        s.furthestFromHomeMetres = kmFromHome.map { $0 * 1000 }
        return s
    }
}

/// Public places of the kinds the journal is for. Real days are added with --real-days.
let builtIn: [Case] = [
    Case(id: "deschutes", name: "Fishing the Deschutes at Maupin", activity: .fishing, date: "2026-10-10",
         latitude: 45.1751, longitude: -121.0812,
         stops: [.init(name: "Maupin City Park", category: "MKPOICategoryPark", minutes: 40), .init(name: "Deschutes River", category: nil, minutes: 300)],
         motionMinutes: ["stationary": 260, "walking": 70, "automotive": 150], kmFromHome: 150),
    Case(id: "bachelor", name: "Skiing at Mt. Bachelor", activity: .skiing, date: "2026-02-14",
         latitude: 43.9793, longitude: -121.6885,
         stops: [.init(name: "Mt. Bachelor", category: "MKPOICategorySkiing", minutes: 330)],
         motionMinutes: ["stationary": 120, "automotive": 70], trackKm: 38, climbMetres: 4200, speedMPS: 6.5, skiRuns: 14, kmFromHome: 35),
    Case(id: "tumalo", name: "Hiking at Tumalo Falls", activity: .hiking, date: "2026-08-08",
         latitude: 44.0323, longitude: -121.5667,
         stops: [.init(name: "Tumalo Falls", category: "MKPOICategoryNationalPark", minutes: 35)],
         motionMinutes: ["walking": 190, "automotive": 60], trackKm: 11.5, climbMetres: 420, speedMPS: 1.2, kmFromHome: 22),
    // The postcode stands for a stop with nothing better to be named by: it must reach no
    // search and no summary (PlaceNames). The day once read only Grave Creek and the ranger
    // station, and its summary had the day on Grave Creek.
    Case(id: "rogue", name: "Rafting the Rogue from Grave Creek", activity: .rafting, date: "2026-07-18",
         latitude: 42.6486, longitude: -123.5853,
         stops: [.init(name: "Grave Creek Boat Ramp", category: nil, minutes: 50), .init(name: "97532", category: nil, minutes: 10)],
         motionMinutes: ["stationary": 400, "automotive": 90], trackKm: 19, climbMetres: 20, speedMPS: 1.6, kmFromHome: 300,
         expect: .init(pages: [.init("Rogue River", count: 2), .init("Grave Creek")], summaryNames: ["Rogue River"])),
    Case(id: "routeburn", name: "Routeburn Track to Lake Mackenzie", activity: .hiking, date: "2026-12-23",
         latitude: -44.7672, longitude: 168.1733,
         stops: [.init(name: "Lake Mackenzie Hut", category: nil, minutes: 600)],
         motionMinutes: ["walking": 320], trackKm: 15, climbMetres: 800, speedMPS: 1.0, kmFromHome: 12000),
    Case(id: "mataura", name: "Fishing the Mataura near Gore", activity: .fishing, date: "2026-12-27",
         latitude: -46.0988, longitude: 168.9458,
         stops: [.init(name: "Mataura River", category: nil, minutes: 280), .init(name: "Gore", category: nil, minutes: 60)],
         motionMinutes: ["stationary": 250, "walking": 60, "automotive": 80], kmFromHome: 12000),
    Case(id: "queenstown", name: "A day in Queenstown", activity: .travel, date: "2026-12-16",
         latitude: -45.0312, longitude: 168.6626,
         stops: [.init(name: "Queenstown Gardens", category: "MKPOICategoryPark", minutes: 50), .init(name: "Fergburger", category: "MKPOICategoryRestaurant", minutes: 45)],
         motionMinutes: ["walking": 110, "stationary": 200], kmFromHome: 12000),
]

// MARK: - Arguments

var modelSpecs: [String] = []
var outPath = "journal-eval-report.md"
var only: Set<String> = []
var caseFilter: Set<String> = []
var realDays = 0
var serverContext = 32_768
var serverTimeout: TimeInterval = 600
var failOnCheck = false
var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    func value() -> String { arguments.isEmpty ? "" : arguments.removeFirst() }
    switch flag {
    case "--model": modelSpecs.append(value())
    case "--out": outPath = value()
    case "--only": only.insert(value())
    case "--case": caseFilter.insert(value())
    case "--real-days": realDays = Int(value()) ?? 0
    case "--context": serverContext = Int(value()) ?? serverContext
    case "--timeout": serverTimeout = TimeInterval(value()) ?? serverTimeout
    case "--check": failOnCheck = true
    default:
        print("""
        usage: journal-eval --model <spec> [--model <spec> …] [--out report.md]
          <spec>        apple.device | apple.pcc | haiku | sonnet | opus (each optionally @low, @medium or @high) | NAME@http://host:port (an OpenAI-compatible server)
                        Keys come from the keychain: services journal-eval-anthropic and journal-eval-server.
          --real-days N also use the N most recent days of the journal on this Mac (read only)
          --only STEP   activity | research | writing (repeatable; default all)
          --case ID     \(builtIn.map(\.id).joined(separator: " | ")) (repeatable; default all)
          --context N   context window of the server models, in tokens (default 32768)
          --timeout S   seconds to wait for one server reply (default 600)
          --check       exit with status 1 if any regression check fails (they're always in the report)
        """)
        exit(flag == "--help" ? 0 : 2)
    }
}
if modelSpecs.isEmpty { modelSpecs = ["apple.device"] }

/// Token meters of the models that report usage, by model id.
var meters: [String: (meter: UsageMeter, price: ModelPrice)] = [:]

@MainActor func model(for spec: String) -> any ResearchModel {
    switch spec {
    case let claude where ["haiku", "sonnet", "opus"].contains(where: { claude.hasPrefix($0) }):
        guard let key = secret(environment: "ANTHROPIC_API_KEY", keychainService: "journal-eval-anthropic") else {
            print("""
            No Anthropic API key. Put one in the keychain (it asks for the key without showing it):
              security add-generic-password -U -a "$USER" -s journal-eval-anthropic -w
            """); exit(2)
        }
        // Model id and dollars per million tokens (input, output).
        let known: [String: (id: String, price: ModelPrice)] = [
            "haiku": (AnthropicModel.haikuID, AnthropicModel.haikuPrice),
            "sonnet": (AnthropicModel.sonnetID, AnthropicModel.sonnetPrice),
            "opus": (AnthropicModel.opusID, AnthropicModel.opusPrice),
        ]
        let parts = claude.split(separator: "@").map(String.init)
        guard let chosen = known[parts[0]], parts.count == 1 || ["low", "medium", "high"].contains(parts[1]) else {
            print("Can't read model \(spec): expected haiku, sonnet or opus, optionally @low, @medium or @high"); exit(2)
        }
        let meter = UsageMeter()
        // Sonnet and Opus turn on the API's server-side fallback themselves (AnthropicModel.init).
        let model = AnthropicModel(model: chosen.id, apiKey: key, effort: parts.count > 1 ? parts[1] : nil, onUsage: { meter.add($0) })
        meters[model.id] = (meter, chosen.price)
        return model
    case "apple.device": return AppleResearchModel(.onDevice)
    case "apple.pcc": return AppleResearchModel(.privateCloudCompute)
    default:
        let parts = spec.split(separator: "@", maxSplits: 1).map(String.init)
        guard parts.count == 2, let url = URL(string: parts[1]) else {
            print("Can't read model \(spec): expected NAME@http://host:port"); exit(2)
        }
        return OpenAICompatibleModel(baseURLs: [url], model: parts[0], apiKey: secret(environment: "JOURNAL_EVAL_API_KEY", keychainService: "journal-eval-server"),
                                     contextTokens: serverContext, timeout: serverTimeout)
    }
}

// MARK: - Real days (read only, through sqlite3)

@MainActor func recentRealDays(_ count: Int) -> [Case] {
    guard count > 0 else { return [] }
    let store = NSHomeDirectory() + "/Library/Containers/com.hoffmannet.WaypointJournal/Data/Library/Application Support/Journal.store"
    func query(_ sql: String) -> [[String: Any]] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        process.arguments = ["-readonly", "-json", "file:\(store)?mode=ro", sql]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        guard (try? process.run()) != nil else { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]] ?? []
    }
    let rows = query("""
        select Z_PK pk, date(ZDATE + 978307200, 'unixepoch', 'localtime') day, ZTITLE title, ZACTIVITYRAW activity,
               ZLATITUDE lat, ZLONGITUDE lon from ZJOURNALDAY
        where ZLATITUDE is not null order by ZDATE desc limit \(count)
        """)
    return rows.enumerated().compactMap { index, row in
        guard let lat = row["lat"] as? Double, let lon = row["lon"] as? Double, let day = row["day"] as? String,
              let pk = row["pk"] as? Int else { return nil }
        let stops = query("select ZNAME name, (ZDEPARTURE - ZARRIVAL) / 60.0 minutes from ZPLACEVISIT where ZDAY = \(pk) and ZNAME is not null")
            .compactMap { s in (s["name"] as? String).map { Case.Stop(name: $0, category: nil, minutes: s["minutes"] as? Double ?? 30) } }
        let activity = (row["activity"] as? String).flatMap(ActivityKind.init(rawValue:)) ?? .travel
        return Case(id: "real\(index + 1)", name: "Your journal, \(day)" + ((row["title"] as? String).map { $0.isEmpty ? "" : " (\($0))" } ?? ""),
                    activity: activity, date: day, latitude: lat, longitude: lon, stops: stops)
    }
}

// MARK: - Pages fetched once, so every model reads the same web

actor CachingHTTP: HTTPClient {
    private var cache: [URL: Data] = [:]
    private let inner = URLSessionHTTPClient()

    func data(from url: URL) async throws -> Data {
        if let hit = cache[url] { return hit }
        var lastError: (any Error)?
        for attempt in 0..<3 {
            do {
                let data = try await inner.data(from: url)
                cache[url] = data
                return data
            } catch {
                lastError = error
                try? await Task.sleep(for: .seconds(Double(attempt + 1) * 5))     // map servers are often busy
            }
        }
        throw lastError ?? URLError(.badServerResponse)
    }
}

// MARK: - Results

struct StepResult: Codable {
    var model: String
    var caseID: String
    // activity
    var chose: String?
    var decidedBy: String?
    var activitySeconds: Double?
    // research
    var research: Research?
    // writing
    var title: String?
    var summary: String?
    var prompts: [String]?
    var wroteWith: String?
    var writingSeconds: Double?
    /// Tokens the model reported for this day, all steps (metered models only).
    var usage: ModelUsage?
    var dollars: Double?
    /// The places line the writer was given, and what the regression checks found.
    var places: [String]?
    var failures: [String]?

    struct Research: Codable {
        var seconds: Double
        var error: String?
        var queries: [String]
        var pages: [String]
        var chunksRead: Int
        var invalidReplies: Int
        var proposed: Int
        var verified: Int
        var misfits: Int
        var kept: [Fact]
        var fieldsFilled: [String]
        struct Fact: Codable { var label, value, source, quote: String; var url: URL }
    }
}

func seconds(_ work: () async throws -> Void) async rethrows -> Double {
    let start = ContinuousClock.now
    try await work()
    let elapsed = ContinuousClock.now - start
    return Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
}

func text(_ value: FieldValue) -> String {
    switch value {
    case .text(let t): t
    case .number(let n): String(format: "%g", n)
    case .integer(let i): "\(i)"
    case .bool(let b): b ? "yes" : "no"
    case .people(let p): p.joined(separator: ", ")
    case .catches(let c): "\(c.count) catches"
    case .waypoints(let w): w.map(\.name).joined(separator: ", ")
    }
}

// MARK: - Regression checks

/// Text of a page a fact cites, from the same cache research read it through.
func pageText(_ fact: StepResult.Research.Fact, http: any HTTPClient) async -> String? {
    guard let host = fact.url.host() else { return nil }
    if host.hasSuffix("wikipedia.org") || host.hasSuffix("wikivoyage.org") {
        let site = WikipediaProvider(http: http, host: host, id: host.hasSuffix("wikivoyage.org") ? "wikivoyage" : "wikipedia")
        return try? await site.page(title: fact.source).text
    }
    guard let data = try? await http.data(from: fact.url) else { return nil }
    guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
    return HTMLText.document(html: html, url: fact.url).text
}

func regressions(_ result: StepResult, for c: Case, http: any HTTPClient) async -> [EvalChecks.Failure] {
    var texts: [String: String] = [:]
    for fact in result.research?.kept ?? [] where texts[fact.source] == nil {
        texts[fact.source] = await pageText(fact, http: http)
    }
    let run = EvalChecks.Run(
        queries: result.research?.queries ?? [], pages: result.research?.pages ?? [], pageTexts: texts,
        facts: (result.research?.kept ?? []).map { .init(label: $0.label, value: $0.value, quote: $0.quote, source: $0.source) },
        places: result.places ?? [], title: result.title, summary: result.summary, prompts: result.prompts ?? [])
    // A model that couldn't be reached has nothing to check, and a summary written without
    // research (--only writing) has no facts to name the river from.
    let researched = result.research.map { $0.error == nil } ?? false
    return EvalChecks.check(run, stops: c.stops.map(\.name), expecting: c.expect,
                            researched: researched, wrote: researched && result.summary != nil)
}

// MARK: - Run

let cases = (recentRealDays(realDays) + builtIn).filter { caseFilter.isEmpty || caseFilter.contains($0.id) }
let steps = only.isEmpty ? ["activity", "research", "writing"] : only
let http = CachingHTTP()
var results: [StepResult] = []

let candidates = modelSpecs.map { model(for: $0) }
for candidate in candidates {
    let chain = ResearchModelChain([candidate])
    print("== \(candidate.id)")
    // One small question first: an unreachable model shouldn't cost a timeout per case.
    do {
        _ = try await candidate.respond(instructions: "Answer in JSON.", prompt: "Say ok.",
                                        schema: JSONSchema(name: "ok", root: JSONSchema.object(["ok": JSONSchema.boolean("true")])))
    } catch {
        print("   unavailable: \(error)")
        for c in cases { results.append(StepResult(model: candidate.id, caseID: c.id, research: steps.contains("research") ? .init(seconds: 0, error: "model unavailable: \(error)", queries: [], pages: [], chunksRead: 0, invalidReplies: 0, proposed: 0, verified: 0, misfits: 0, kept: [], fieldsFilled: []) : nil)) }
        continue
    }
    for c in cases {
        var result = StepResult(model: candidate.id, caseID: c.id)
        let usedBefore = meters[candidate.id]?.meter.usage()
        print("   \(c.id)", terminator: "")

        if steps.contains("activity") {
            var choice: ActivityChooser.Choice?
            result.activitySeconds = await seconds { choice = await ActivityChooser.choose(c.signals, using: chain) }
            result.chose = choice?.kind.rawValue
            result.decidedBy = choice?.decidedBy
            print("  activity \(choice?.kind.rawValue ?? "none")", terminator: "")
        }

        // A day as the app would have it: the place set, the activity known, nothing else.
        let container = try JournalStore.makeContainer(inMemory: true)
        let day = JournalDay(date: c.day)
        container.mainContext.insert(day)
        day.coordinate = c.coordinate
        day.chooseActivity(c.activity)
        for stop in c.stops {
            let visit = PlaceVisit(coordinate: c.coordinate, arrival: c.day.addingTimeInterval(9 * 3600), departure: c.day.addingTimeInterval(9 * 3600 + stop.minutes * 60))
            visit.name = stop.name
            container.mainContext.insert(visit)
            visit.day = day
        }

        if steps.contains("research") {
            var report = DiscoveryRunner.Report()
            var failure: String?
            let took = await seconds {
                do { report = try await DiscoveryRunner(http: http, chain: chain).run(for: day, at: c.coordinate, requireMap: true) } catch { failure = "\(error)" }
            }
            let specs = ActivityCatalog.fields(for: day.activity)
            result.research = .init(
                seconds: took, error: failure, queries: report.queries, pages: report.pages, chunksRead: report.chunksRead,
                invalidReplies: report.invalidReplies, proposed: report.proposed, verified: report.verified, misfits: report.misfits,
                kept: day.discoveredFacts.map { .init(label: $0.label, value: $0.value, source: $0.sourceTitle, quote: $0.quote, url: $0.sourceURL) },
                fieldsFilled: specs.compactMap { spec in day.fields[spec.id].map { "\(spec.label): \(text($0))" } })
            print("  research \(report.verified)/\(report.proposed) facts in \(Int(took)) s", terminator: "")
        }

        if steps.contains("writing") {
            // The writer only sees facts the user kept; keep them all, to see what it does with them.
            day.discoveredFacts = day.discoveredFacts.map { var f = $0; f.status = .accepted; return f }
            var writing: DayWriting?
            let facts = DayFacts(day)
            result.places = facts.places
            result.writingSeconds = await seconds { writing = try? await DayWriter.write(facts, using: chain) }
            result.title = writing?.title
            result.summary = writing?.summary
            result.prompts = writing?.prompts
            result.wroteWith = writing?.modelID
            print("  wrote \"\(writing?.title ?? "")\"", terminator: "")
        }
        let failures = await regressions(result, for: c, http: http)
        result.failures = failures.map(\.description)
        if !failures.isEmpty { print("  \(failures.count) checks failed", terminator: "") }
        if let metered = meters[candidate.id], let usedBefore {
            let used = metered.meter.usage() - usedBefore
            result.usage = used
            result.dollars = metered.price.dollars(used)
            print(String(format: "  $%.4f", metered.price.dollars(used)), terminator: "")
        }
        print("")
        results.append(result)
        // Saved as it goes: a long run that's stopped still leaves what it finished.
        try? JSONEncoder().encode(results).write(to: URL(fileURLWithPath: outPath + ".json"))
    }
}

// MARK: - Report

func average(_ values: [Double]) -> String {
    values.isEmpty ? "–" : String(format: "%.0f s", values.reduce(0, +) / Double(values.count))
}

func cost(_ results: [StepResult]) -> String {
    let priced = results.compactMap(\.dollars)
    return priced.isEmpty ? "free" : String(format: "$%.4f", priced.reduce(0, +) / Double(priced.count))
}

var out = "# Journal model comparison\n\n\(Date.now.formatted(date: .abbreviated, time: .shortened)) · \(cases.count) days · steps: \(steps.sorted().joined(separator: ", "))\n\n"
out += "## Summary\n\n| Model | Activity right | Facts proposed | Passed quote check | Didn't fit field | Bad replies | Research time / day | Summary written by model | Writing time | Cost / day |\n|---|---|---|---|---|---|---|---|---|---|\n"
let modelIDs = candidates.map(\.id)
for id in modelIDs {
    let mine = results.filter { $0.model == id }
    let activity = mine.filter { $0.chose != nil }
    let right = activity.filter { r in cases.first { $0.id == r.caseID }?.activity.rawValue == r.chose }.count
    let byModel = activity.filter { $0.decidedBy != "rules" }.count
    let research = mine.compactMap(\.research).filter { $0.error == nil }
    let failed = mine.compactMap(\.research).filter { $0.error != nil }.count
    let written = mine.filter { $0.summary != nil }
    out += "| \(id) | \(activity.isEmpty ? "–" : "\(right)/\(activity.count) (\(byModel) by the model)") "
    out += "| \(research.map(\.proposed).reduce(0, +)) | \(research.map(\.verified).reduce(0, +)) | \(research.map(\.misfits).reduce(0, +)) "
    out += "| \(research.map(\.invalidReplies).reduce(0, +))\(failed > 0 ? " (+\(failed) days failed)" : "") | \(average(research.map(\.seconds))) "
    out += "| \(written.isEmpty ? "–" : "\(written.filter { $0.wroteWith == id }.count)/\(written.count)") | \(average(mine.compactMap(\.writingSeconds))) | \(cost(mine)) |\n"
}
out += "\n\"Passed quote check\" means the quote the model gave is really on the page. It doesn't mean the fact is about the right place or worth keeping: read the facts below for that.\n"
let failedDays = results.filter { !($0.failures ?? []).isEmpty }
out += "\n## Checks\n\n"
if failedDays.isEmpty {
    out += "Every regression check passed: pages read, summary names, quotes on their pages, no postcode or street address.\n"
} else {
    out += "| Model | Day | Failed |\n|---|---|---|\n"
    for r in failedDays { out += "| \(r.model) | \(r.caseID) | \((r.failures ?? []).joined(separator: "<br>")) |\n" }
}

for id in modelIDs {
    let mine = results.filter { $0.model == id && $0.usage != nil }
    guard !mine.isEmpty, let total = mine.compactMap(\.usage).reduce(nil, { ($0 ?? ModelUsage()) + $1 }) else { continue }
    let dollars = mine.compactMap(\.dollars).reduce(0, +), perDay = dollars / Double(mine.count)
    out += "\n## Cost of \(id)\n\n"
    out += "- **This run:** \(mine.count) days, \(total.calls) requests, \(total.inputTokens.formatted()) input and \(total.outputTokens.formatted()) output tokens, \(String(format: "$%.4f", dollars)).\n"
    out += "- **Per journaled day:** \(String(format: "$%.4f", perDay)) (\((total.inputTokens / mine.count).formatted()) input, \((total.outputTokens / mine.count).formatted()) output tokens), for all three steps run once.\n"
    out += "- **Per year:** \(String(format: "$%.2f", perDay * 50)) for 50 days away, \(String(format: "$%.2f", perDay * 150)) for 150. The app re-runs steps when a day's inputs change, so allow two to three times that.\n"
}

for c in cases {
    out += "\n## \(c.name)\n\n\(c.activity.title) · \(c.date) · \(String(format: "%.3f, %.3f", c.latitude, c.longitude))\n"
    for id in modelIDs {
        guard let r = results.first(where: { $0.model == id && $0.caseID == c.id }) else { continue }
        out += "\n### \(id)\n\n"
        if let chose = r.chose {
            out += "- **Activity:** \(chose)\(chose == c.activity.rawValue ? "" : " (expected \(c.activity.rawValue))"), decided by \(r.decidedBy ?? "?")\n"
        }
        if let research = r.research {
            if let error = research.error { out += "- **Research failed:** \(error)\n" }
            out += "- **Research:** \(research.pages.count) pages, \(research.proposed) facts proposed, \(research.verified) passed the quote check, \(research.misfits) didn't fit their field, \(research.invalidReplies) bad replies, \(Int(research.seconds)) s\n"
            if !research.queries.isEmpty { out += "- **Searched for:** \(research.queries.joined(separator: "; "))\n" }
            if !research.pages.isEmpty { out += "- **Read:** \(research.pages.joined(separator: "; "))\n" }
            if !research.fieldsFilled.isEmpty { out += "- **Fields filled:** \(research.fieldsFilled.joined(separator: "; "))\n" }
            if !research.kept.isEmpty {
                out += "- **Facts kept:**\n" + research.kept.map { "  - \($0.label): \($0.value) *(\($0.source))*\n" }.joined()
            }
        }
        if let summary = r.summary {
            out += "- **Title:** \(r.title ?? "")\(r.wroteWith == id ? "" : " *(the app's template: the model's reply couldn't be used)*")\n"
            out += "- **Summary:** \(summary)\n"
            if let prompts = r.prompts, !prompts.isEmpty { out += "- **Prompts:** \(prompts.joined(separator: " / "))\n" }
        }
        if let failures = r.failures, !failures.isEmpty {
            out += "- **Checks failed:**\n" + failures.map { "  - \($0)\n" }.joined()
        }
        if let usage = r.usage, let dollars = r.dollars {
            out += "- **Cost:** \(String(format: "$%.4f", dollars)) (\(usage.calls) requests, \(usage.inputTokens.formatted()) in, \(usage.outputTokens.formatted()) out)\n"
        }
    }
}
try out.write(to: URL(fileURLWithPath: outPath), atomically: true, encoding: .utf8)
print("Report: \(outPath)")
if !failedDays.isEmpty {
    print("\(failedDays.count) of \(results.count) days failed a regression check (see Checks in the report)")
    if failOnCheck { exit(1) }
}
