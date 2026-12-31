import Foundation
import os
import Network
import SwiftData
import MapKit
import JournalCore
import JournalStore

/// Runs queued network lookups when a connection is usable (docs/plan.md, Offline first):
/// at launch, when the path becomes satisfied, and from a background refresh task.
/// Every lookup asks for the day's own dates, so running days later gives that day's data.
@MainActor @Observable
public final class EnrichmentRunner {
    nonisolated static let log = Logger(subsystem: "com.hoffmannet.WaypointJournal", category: "enrichment")
    @ObservationIgnored private let container: ModelContainer
    @ObservationIgnored private let registry: ProviderRegistry
    @ObservationIgnored private let weather = WeatherProvider()
    @ObservationIgnored private let openMeteo = OpenMeteoWeather(http: URLSessionHTTPClient())
    @ObservationIgnored private let overpass = OverpassProvider(http: URLSessionHTTPClient())
    @ObservationIgnored private let avalanche = AvalancheForecasts.standard(http: URLSessionHTTPClient())
    @ObservationIgnored private let monitor = NWPathMonitor()
    /// Shown in the sidebar status line.
    public private(set) var isOnline = false
    /// The network as it is this moment (the monitor's last report can lag at launch).
    public var isOnlineNow: Bool { monitor.currentPath.status == .satisfied || isOnline }
    public private(set) var running = false
    /// Why AI work is on hold, in the model's own words, while the chosen model is busy.
    public private(set) var waitingOnModel: String?
    /// Days the user asked to update, and where each update has got to (DayUpdate).
    public private(set) var updates: [UUID: DayUpdate] = [:]
    /// Tasks put off because the model is busy, so a day's update can say it's waiting.
    @ObservationIgnored private var busyTaskIDs: Set<UUID> = []
    /// The next run, when a task was put off for a few minutes (the summary waiting for the
    /// weather): without it, that task waited for the next launch or change of network.
    @ObservationIgnored private var wake: Task<Void, Never>?

    public init(container: ModelContainer, registry: ProviderRegistry) {
        self.container = container
        self.registry = registry
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Self.log.info("network: \(online ? "online" : "offline", privacy: .public)")
            MainActor.assumeIsolated {      // the monitor runs on the main queue
                self?.isOnline = online
                self?.refreshUpdates()
                if online { Task { await self?.runDue() } }
            }
        }
        monitor.start(queue: .main)
    }

    // MARK: Update with AI's progress

    /// The user pressed Update with AI: the day shows it's working from now until its
    /// lookups finish or fail, whichever view or run does the work.
    /// `step` is the drafting that comes before the lookups (DraftBuilder).
    public func beginUpdate(for day: JournalDay, step: String) {
        drafting.insert(day.id)
        updates[day.id] = DayUpdate(state: .working, step: step)
    }

    /// The draft is built: redo the day's lookups, and show their progress until they're done.
    public func startUpdateLookups(for day: JournalDay) {
        drafting.remove(day.id)
        requeue(for: day)
        updates[day.id] = DayUpdate(state: .working, step: "Waiting for its turn")
        refreshUpdates()
    }

    /// The update stopped before any lookups (no location): nothing more to show.
    public func endUpdate(for day: JournalDay) {
        drafting.remove(day.id)
        updates[day.id] = nil
    }

    /// Days still drafting: they have no lookups queued yet, which isn't "finished".
    @ObservationIgnored private var drafting: Set<UUID> = []

    /// Sets each updating day's state from the lookups it has left.
    public func refreshUpdates() {
        let context = container.mainContext
        let online = isOnlineNow
        for (dayID, update) in updates where !drafting.contains(dayID) {
            if case .finished = update.state { continue }
            let tasks = (try? context.fetch(FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.dayID == dayID }))) ?? []
            let pending = tasks.map {
                DayUpdate.Pending(kind: $0.kind, attempts: $0.attempts, isExhausted: $0.isExhausted,
                                  waitsOnModel: busyTaskIDs.contains($0.id))
            }
            let state = DayUpdate.state(pending: pending, online: online, modelReason: waitingOnModel, previous: update.state)
            if state != update.state {
                Self.log.info("update \(dayID.uuidString, privacy: .public): \(String(describing: state), privacy: .public)")
                updates[dayID] = DayUpdate(state: state, step: state == .working ? update.step : nil)
            }
        }
    }

    private func showStep(_ kind: EnrichmentKind, of dayID: UUID) {
        guard let update = updates[dayID], update.isActive else { return }
        updates[dayID]?.step = DayUpdate.step(for: kind)
    }

    /// Runs again when the soonest put-off task is due, if that's within a few minutes.
    private func scheduleWake() {
        wake?.cancel()
        wake = nil
        let context = container.mainContext
        let now = Date.now
        let soon = now.addingTimeInterval(15 * 60)
        var next = FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.nextAttempt > now && $0.nextAttempt <= soon },
                                                   sortBy: [SortDescriptor(\.nextAttempt)])
        next.fetchLimit = 1
        guard let due = (try? context.fetch(next))?.first?.nextAttempt else { return }
        wake = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, due.timeIntervalSinceNow + 1)))
            guard !Task.isCancelled else { return }
            await self?.runDue()
        }
    }

    /// The user answered the activity question: keep `kind` (nil: the app's guess was right)
    /// and queue the summary and research that were waiting for the answer. Every answer
    /// goes through here, so none leaves them waiting until the next launch.
    public func answerActivity(_ kind: ActivityKind? = nil, for day: JournalDay) {
        day.chooseActivity(kind ?? day.activity)
        enqueue(for: day)
    }

    /// The user named or confirmed the night: keep it, and queue the summary again, since it
    /// says where the night was (its basis has the night's name, so it runs only if that
    /// changed). Every answer goes through here, so the old night isn't left in the summary,
    /// title and prompts until Update with AI.
    public func answerNight(_ waypoint: Waypoint, for day: JournalDay) {
        day.setOvernightByUser(waypoint)
        enqueue(for: day)
    }

    /// Queue the lookups a day needs, skipping kinds already queued for it and kinds that
    /// already ran on what the day has now (docs/plan.md, When AI runs again): opening the
    /// app doesn't redo a finished day. `requeue` (Update with AI, a new location) redoes all.
    public func enqueue(for day: JournalDay) {
        guard let coordinate = day.coordinate else { return }
        let context = container.mainContext
        let dayID = day.id
        let existing = (try? context.fetch(FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.dayID == dayID }))) ?? []
        // In the order they run: the summary and research wait for what's before them.
        var kinds: [EnrichmentKind] = [.weather]
        switch day.activity {
        case .fishing, .rafting: kinds.append(.water)
        case .skiing: kinds.append(.snow)
        case .backcountrySkiing: kinds += [.snow, .avalanche]
        default: break
        }
        // The trail a hike or ride followed, once there's a track to match against the map.
        if [.hiking, .biking].contains(day.activity), (day.trackSummary?.simplifiedPath.count ?? 0) >= 2 { kinds.append(.trail) }
        // The summary and research are written about the activity, so while the app is asking
        // the user about it they wait for the answer instead of being written twice.
        if !day.awaitsActivityAnswer() {
            kinds.append(.summary)
            if IntelligenceSettings.load().discovery != .off { kinds.append(.discovery) }
        }
        for kind in kinds where !existing.contains(where: { $0.kind == kind }) && !day.ranOnCurrentBasis(kind.rawValue) {
            context.insert(EnrichmentTask(kind: kind, dayID: day.id, coordinate: coordinate, interval: day.interval))
        }
        for visit in day.sortedVisits where visit.name == nil
            && !existing.contains(where: { $0.kind == .placeName && $0.targetID == visit.id }) {
            context.insert(EnrichmentTask(kind: .placeName, dayID: day.id, coordinate: visit.coordinate,
                                          interval: day.interval, targetID: visit.id))
        }
        try? context.save()
        if isOnline { Task { await runDue() } }
    }

    /// The day moved (the user set its location), or the user asked for Update with AI: drop
    /// its queued lookups and conditions (with the record of what ran) and do everything again.
    public func requeue(for day: JournalDay) {
        let context = container.mainContext
        let dayID = day.id
        // One by one rather than a batch delete, so a run holding these tasks sees them deleted.
        for task in (try? context.fetch(FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.dayID == dayID }))) ?? [] {
            context.delete(task)
        }
        // Keep the activity choice's record: Update with AI has just made it.
        var fresh = ConditionsSnapshot()
        fresh.basis = day.conditions.basis?.filter { $0.key == "activity" }
        day.conditions = fresh
        try? context.save()
        enqueue(for: day)
    }

    /// Run every task that is due, oldest first. Failures back off (EnrichmentTask.recordFailure).
    /// A call while a run is going makes that run go round again instead of being dropped,
    /// so tasks queued meanwhile (Update with AI, a new location) aren't left until later.
    public func runDue() async {
        guard !running else { rerunRequested = true; return }
        running = true
        defer {
            running = false
            refreshUpdates()
            scheduleWake()
        }
        repeat {
            rerunRequested = false
            await runDueOnce()
            refreshUpdates()
        } while rerunRequested && isOnlineNow
    }

    @ObservationIgnored private var rerunRequested = false

    private func runDueOnce() async {
        let context = container.mainContext
        let now = Date.now
        let due = (try? context.fetch(FetchDescriptor<EnrichmentTask>(
            predicate: #Predicate { $0.nextAttempt <= now },
            sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        // Tasks put off for another of their day's lookups: once that one is done in this
        // pass, they go again in the next instead of two minutes later.
        var putOff: [EnrichmentTask] = []
        for task in due where !task.isExhausted {
            guard isOnlineNow else { break }
            // `requeue` may have deleted it while an earlier task was running.
            guard !task.isDeleted, task.modelContext != nil else { continue }
            let dayID = task.dayID
            guard let day = try? context.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.id == dayID })).first else {
                context.delete(task); continue
            }
            // Queued before the app decided to ask about the activity: drop it unrun. The
            // answer (or the end of the wait) queues it again.
            if [.summary, .discovery].contains(task.kind), day.awaitsActivityAnswer(now: now) {
                context.delete(task); continue
            }
            showStep(task.kind, of: dayID)
            busyTaskIDs.remove(task.id)
            do {
                try await run(task, day: day)
                Self.log.info("lookup \(task.kindRaw, privacy: .public): done")
                if [.summary, .discovery].contains(task.kind) { waitingOnModel = nil }
                for waiting in putOff where waiting.dayID == dayID && !waiting.isDeleted && waiting.modelContext != nil {
                    waiting.nextAttempt = .now
                    rerunRequested = true
                }
                // Research queued before it was turned off didn't run; don't mark it done.
                if task.kind != .placeName, !(task.kind == .discovery && IntelligenceSettings.load().discovery == .off) {
                    day.recordRun(task.kindRaw)
                    // What this found may be new input for another run (weather for the
                    // summary): queue those; runs whose inputs didn't change are skipped.
                    context.delete(task)
                    enqueue(for: day)
                    continue
                }
                context.delete(task)
            } catch ResearchModelError.busy(let why) {
                // The chosen model is busy (a reserved server, a rate limit). Not a failure:
                // try again in ten minutes, however long it stays busy.
                Self.log.info("lookup \(task.kindRaw, privacy: .public): model busy, waiting: \(why, privacy: .public)")
                task.nextAttempt = .now.addingTimeInterval(600)
                waitingOnModel = why
                busyTaskIDs.insert(task.id)
            } catch is DeferredTask {
                Self.log.info("lookup \(task.kindRaw, privacy: .public): deferred")
                // Waits on another task (e.g. summary after weather): try again shortly.
                task.nextAttempt = .now.addingTimeInterval(120)
                putOff.append(task)
            } catch {
                Self.log.error("lookup \(task.kindRaw, privacy: .public) failed: \(String(describing: error), privacy: .public)")
                task.recordFailure(error)
            }
            try? context.save()
        }
    }

    private struct DeferredTask: Error {}

    private func run(_ task: EnrichmentTask, day: JournalDay) async throws {
        switch task.kind {
        case .weather:
            // WeatherKit first; Open-Meteo when WeatherKit refuses (no App Service, quota) or
            // has nothing, so the day still gets its weather.
            let summary: WeatherSummary?
            do {
                if let fromWeatherKit = try await weather.summary(at: task.coordinate, day: task.interval) {
                    summary = fromWeatherKit
                } else {
                    summary = try await openMeteo.summary(at: task.coordinate, day: task.interval, timeZone: day.timeZone)
                }
            } catch {
                Self.log.error("WeatherKit failed, using Open-Meteo: \(String(describing: error), privacy: .public)")
                summary = try await openMeteo.summary(at: task.coordinate, day: task.interval, timeZone: day.timeZone)
            }
            if let summary {
                var c = day.conditions
                c.weather = summary
                day.conditions = c
                apply(summary, to: day)
            }
        case .water:
            if let reading = try await registry.waterReading(near: task.coordinate, day: task.interval) {
                var c = day.conditions
                c.water = reading
                day.conditions = c
                apply(reading, to: day)
            }
        case .snow:
            if let report = try await registry.snowReport(near: task.coordinate, day: task.interval) {
                var c = day.conditions
                c.snow = report
                day.conditions = c
                apply(report, to: day)
            }
        case .avalanche:
            if let forecast = try await avalanche.forecast(at: task.coordinate, day: task.interval) {
                var c = day.conditions
                c.avalanche = forecast
                day.conditions = c
                apply(forecast, to: day)
            }
        case .trail:
            guard let path = day.trackSummary?.simplifiedPath, path.count >= 2 else { return }
            let trails = try await overpass.trails(along: path)
            let matches = TrailMatcher.match(track: path, trails: trails)
            Self.log.info("trail: \(trails.count) mapped nearby, \(matches.count) followed")
            if let name = TrailMatcher.description(matches) {
                fill(day) { $0 == .trailName ? .text(name) : nil }
            }
        case .placeName:
            guard let visit = day.sortedVisits.first(where: { $0.id == task.targetID }) else { return }
            let location = CLLocation(latitude: visit.latitude, longitude: visit.longitude)
            if let request = MKReverseGeocodingRequest(location: location),
               let item = try await request.mapItems.first {
                visit.name = item.name
                visit.locality = item.addressRepresentations?.cityName
                visit.poiCategory = item.pointOfInterestCategory?.rawValue
            }
        case .summary:
            // Write after the facts are in: wait while this day's weather is still queued.
            let dayID = day.id
            let pending = (try? container.mainContext.fetch(FetchDescriptor<EnrichmentTask>(
                predicate: #Predicate { $0.dayID == dayID }))) ?? []
            // Wait for the weather only while it hasn't failed; a failing lookup retries for hours.
            if pending.contains(where: { [.weather, .trail, .avalanche].contains($0.kind) && $0.attempts == 0 }) { throw DeferredTask() }
            let writing = try await DayWriter.write(DayFacts(day), using: IntelligenceSettings.load().modelChain(for: .writing))
            day.suggestTitle(writing.title)
            day.summary = writing.summary
            day.writingPrompts = writing.prompts
        case .discovery:
            let settings = IntelligenceSettings.load()
            switch settings.discovery {
            case .off: return
            case .askFirst where !day.discoveryApproved: throw DeferredTask()
            default: break
            }
            // Research after the providers ran, so it knows which fields are still empty.
            let dayID = day.id
            let pending = (try? container.mainContext.fetch(FetchDescriptor<EnrichmentTask>(
                predicate: #Predicate { $0.dayID == dayID }))) ?? []
            if pending.contains(where: { [.weather, .water, .snow, .avalanche, .placeName, .trail].contains($0.kind) && $0.attempts == 0 }) { throw DeferredTask() }
            // The first few tries wait for the map; after that, research without it beats none.
            try await DiscoveryRunner(chain: settings.modelChain(for: .research)).run(for: day, at: task.coordinate, requireMap: task.attempts < 4)
        }
    }

    // MARK: Filling fields from conditions (only fields the user hasn't edited)

    private func apply(_ w: WeatherSummary, to day: JournalDay) {
        fill(day) { source in
            switch source {
            case .weatherSummary:
                // Kinds the icons can show; WeatherKit's own words when none match.
                .text(WeatherKind.kinds(condition: w.condition, windKph: w.windKph).nonEmpty.map(WeatherKind.text(for:)) ?? w.condition)
            case .airTempHigh: w.highC.map { .number($0) }
            case .airTempLow: w.lowC.map { .number($0) }
            case .wind: w.windKph.map { kph in
                // Stored as text in the units this device uses; the user can retype it.
                let us = Locale.current.measurementSystem == .us
                let speed = us ? "\(Int((kph / 1.609).rounded())) mph" : "\(Int(kph.rounded())) km/h"
                return .text("\(speed) \(w.windDirection ?? "")".trimmingCharacters(in: .whitespaces))
            }
            default: nil
            }
        }
    }

    private func apply(_ r: WaterReading, to day: JournalDay) {
        fill(day) { source in
            switch source {
            case .waterBody: (r.gauge.waterBody ?? r.gauge.name).isEmpty ? nil : .text(r.gauge.waterBody ?? r.gauge.name)
            case .gaugeName: .text(r.gauge.name)
            case .waterTemp: r.temperature.map { .number($0.mean) }
            case .waterFlow: r.flow.map { .number($0.mean) }
            case .waterStage: r.stage.map { .number($0.mean) }
            default: nil
            }
        }
    }

    private func apply(_ s: SnowReport, to day: JournalDay) {
        fill(day) { source in
            switch source {
            case .newSnow24h: s.newSnow24hCm.map { .number($0) }
            case .snowDepth: s.depthCm.map { .number($0) }
            case .snowStation: s.source.stationName.map { .text($0) }
            default: nil
            }
        }
    }

    private func apply(_ f: AvalancheForecast, to day: JournalDay) {
        fill(day) { source in
            switch source {
            case .avalancheDanger: f.danger.map { .text(AvalancheDanger.name($0.highest)) }
            case .avalancheProblems: f.problemsText.map { .text($0) }
            default: nil
            }
        }
    }

    private func fill(_ day: JournalDay, _ value: (FieldSource) -> FieldValue?) {
        var values = day.fields
        for spec in ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs {
            if let v = value(spec.source) { values.setAutomatically(spec.id, v) }
        }
        day.fields = values
    }
}

public extension ProviderRegistry {
    /// The providers built so far, in priority order (docs/plan.md, regional providers).
    static func standard(http: any HTTPClient = URLSessionHTTPClient()) -> ProviderRegistry {
        ProviderRegistry(
            water: [USGSProvider(http: http)] + HilltopServer.newZealand.map { HilltopProvider(server: $0, http: http) },
            snow: [SnotelProvider(http: http), OpenMeteoSnowProvider(http: http)]
        )
    }
}

public extension DayFacts {
    /// What the writer may see of a day: never the entry, never photos.
    @MainActor
    init(_ day: JournalDay) {
        let system: MeasurementSystemChoice = Locale.current.measurementSystem == .us ? .us : .metric
        let specs = ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs
        // A value research put in a field is only the day's once the user keeps the fact.
        let unconfirmed = Set(day.discoveredFacts.filter { $0.status != .accepted }.compactMap(\.fieldID))
            .subtracting(day.fields.userEdited)
        let lines: [String] = specs.compactMap { spec in
            guard let value = day.fields[spec.id], !unconfirmed.contains(spec.id) else { return nil }
            let text: String? = switch value {
            case .text(let t): t
            case .integer(let i): "\(i)"
            case .bool(let b): b ? "yes" : nil
            case .people(let p): p.joined(separator: ", ")
            case .number(let n):
                if case .number(let unit) = spec.kind {
                    // Whole degrees: "38.7°F" reads as false precision in a sentence.
                    { let d = Units.display(n, unit, system: system)
                      let digits = unit == .temperature ? 0...0 : 0...1
                      return "\(d.value.formatted(.number.precision(.fractionLength(digits)))) \(d.symbol)" }()
                } else { "\(n)" }
            case .catches(let c): c.map { [$0.species, $0.method.isEmpty ? nil : "on \($0.method)"].compactMap { $0 }.joined(separator: " ") }.joined(separator: "; ")
            case .waypoints(let w): w.filter { !$0.isSuggested }.map { $0.name.isEmpty ? $0.kind.title : $0.name }.joined(separator: "; ")
            }
            guard let text, !text.isEmpty else { return nil }
            return "\(spec.label): \(text)"
        }
        let weather = day.conditions.weather.map { w in
            [w.condition,
             w.highC.map { let d = Units.display($0, .temperature, system: system); return "high \(Int(d.value.rounded()))\(d.symbol)" },
             w.lowC.map { let d = Units.display($0, .temperature, system: system); return "low \(Int(d.value.rounded()))\(d.symbol)" }]
                .compactMap { $0 }.joined(separator: ", ")
        }
        let night = day.overnight.flatMap { $0.confidence >= .described && !$0.waypoint.name.isEmpty
            ? "Stayed at \($0.waypoint.name)" : nil }
        self.init(date: day.date, activity: day.activity, tripPath: day.trip?.path.map(\.name) ?? [],
                  places: PlaceNames.places(day.activityVisits.compactMap(\.name)), weather: weather, fieldLines: lines, night: night,
                  travel: day.travelAfter(system: system),
                  facts: day.discoveredFacts.filter { $0.status == .accepted }.map { "\($0.label): \($0.value)" })
    }
}

private extension Array {
    var nonEmpty: Self? { isEmpty ? nil : self }
}
