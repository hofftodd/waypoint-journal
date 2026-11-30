import Foundation
import Network
import SwiftData
import MapKit
import JournalCore
import JournalStore

/// Runs queued network lookups when a connection is usable (docs/plan.md, Offline first):
/// at launch, when the path becomes satisfied, and from a background refresh task.
/// Every lookup asks for the day's own dates, so running days later gives that day's data.
@MainActor
public final class EnrichmentRunner {
    private let container: ModelContainer
    private let registry: ProviderRegistry
    private let weather = WeatherProvider()
    private let monitor = NWPathMonitor()
    private var isOnline = false
    private var running = false

    public init(container: ModelContainer, registry: ProviderRegistry) {
        self.container = container
        self.registry = registry
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                self?.isOnline = online
                if online { await self?.runDue() }
            }
        }
        monitor.start(queue: .main)
    }

    /// Queue the lookups a day needs, skipping kinds already queued for it.
    public func enqueue(for day: JournalDay) {
        guard let coordinate = day.coordinate else { return }
        let context = container.mainContext
        let dayID = day.id
        let existing = (try? context.fetch(FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.dayID == dayID }))) ?? []
        var kinds: [EnrichmentKind] = [.weather, .summary, .discovery]
        switch day.activity {
        case .fishing, .rafting: kinds.append(.water)
        case .skiing: kinds.append(.snow)
        default: break
        }
        for kind in kinds where !existing.contains(where: { $0.kind == kind }) {
            context.insert(EnrichmentTask(kind: kind, dayID: day.id, coordinate: coordinate, interval: day.interval))
        }
        for visit in day.visits ?? [] where visit.name == nil
            && !existing.contains(where: { $0.kind == .placeName && $0.targetID == visit.id }) {
            context.insert(EnrichmentTask(kind: .placeName, dayID: day.id, coordinate: visit.coordinate,
                                          interval: day.interval, targetID: visit.id))
        }
        try? context.save()
        if isOnline { Task { await runDue() } }
    }

    /// Run every task that is due, oldest first. Failures back off (EnrichmentTask.recordFailure).
    public func runDue() async {
        guard !running else { return }
        running = true
        defer { running = false }
        let context = container.mainContext
        let now = Date.now
        let due = (try? context.fetch(FetchDescriptor<EnrichmentTask>(
            predicate: #Predicate { $0.nextAttempt <= now },
            sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        for task in due where !task.isExhausted {
            guard isOnline else { break }
            let dayID = task.dayID
            guard let day = try? context.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.id == dayID })).first else {
                context.delete(task); continue
            }
            do {
                try await run(task, day: day)
                context.delete(task)
            } catch is DeferredTask {
                // Waits on another task (e.g. summary after weather): try again shortly.
                task.nextAttempt = .now.addingTimeInterval(120)
            } catch {
                task.recordFailure(error)
            }
            try? context.save()
        }
    }

    private struct DeferredTask: Error {}

    private func run(_ task: EnrichmentTask, day: JournalDay) async throws {
        switch task.kind {
        case .weather:
            if let summary = try await weather.summary(at: task.coordinate, day: task.interval) {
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
        case .placeName:
            guard let visit = (day.visits ?? []).first(where: { $0.id == task.targetID }) else { return }
            let location = CLLocation(latitude: visit.latitude, longitude: visit.longitude)
            if let request = MKReverseGeocodingRequest(location: location),
               let item = try await request.mapItems.first {
                visit.name = item.name
                visit.locality = item.addressRepresentations?.cityName
                visit.poiCategory = item.pointOfInterestCategory?.rawValue
            }
        case .summary, .discovery:
            // Wired to the writer and DiscoveryRunner once those land (docs/plan.md, Discovery).
            throw DeferredTask()
        }
    }

    // MARK: Filling fields from conditions (only fields the user hasn't edited)

    private func apply(_ w: WeatherSummary, to day: JournalDay) {
        fill(day) { source in
            switch source {
            case .weatherSummary: .text(w.condition)
            case .airTempHigh: w.highC.map { .number($0) }
            case .airTempLow: w.lowC.map { .number($0) }
            case .wind: w.windKph.map { .text("\(Int($0.rounded())) km/h \(w.windDirection ?? "")".trimmingCharacters(in: .whitespaces)) }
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
            snow: []
        )
    }
}
