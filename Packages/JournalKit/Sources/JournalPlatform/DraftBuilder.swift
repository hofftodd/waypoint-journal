import Foundation
import SwiftData
import JournalCore
import JournalStore

/// Builds or refreshes a day's draft (docs/plan.md, Capture → 8 pm draft): track summary,
/// the night after it, the activity choice, photo suggestions, then queues the lookups.
/// Works offline: everything here except naming the night from map data runs on device.
@MainActor
public struct DraftBuilder {
    let container: ModelContainer
    let enrichment: EnrichmentRunner
    let overpass = OverpassProvider(http: URLSessionHTTPClient())

    public init(container: ModelContainer, enrichment: EnrichmentRunner) {
        self.container = container
        self.enrichment = enrichment
    }

    /// What a build found, for telling the user.
    public struct Report: Sendable {
        /// Workouts in Apple Health that overlap the day (none on the Mac, which can't read them).
        public var workouts: [WorkoutSignal] = []
        /// Whether Health could be asked at all (iPhone, setting on).
        public var healthChecked = false
    }

    /// `force` (Update with AI) chooses the activity again even when nothing new came in;
    /// otherwise it's chosen once per set of inputs (docs/plan.md, When AI runs again).
    @discardableResult
    public func build(_ day: JournalDay, force: Bool = false) async -> Report {
        let context = container.mainContext
        // Apple Health first: a workout's route becomes recorded fixes for everything below.
        let workouts = await HealthWorkouts.workouts(for: day, in: context)
        let points = DaySignalsBuilder.samples(for: day, in: context)

        // Track: summary from the day's fixes; a recorded track wins over sparse background fixes.
        if points.count >= 10 { day.trackSummary = TrackAnalysis.summarize(points) }
        if day.coordinate == nil {
            day.coordinate = day.sortedVisits.max { ($0.duration ?? 0) < ($1.duration ?? 0) }?.coordinate ?? points.first?.coordinate
        }

        await updateNight(day, in: context)

        // Activity: on-device model with rules as evidence (never overrides the user's pick).
        if day.activitySource != .user, force || !day.ranOnCurrentBasis("activity") {
            let photos = await PhotoScanner().candidates(in: day.interval)
            var signals = await DaySignalsBuilder.signals(for: day, photos: photos, in: context)
            signals.workouts = workouts
            signals.furthestFromHomeMetres = DayGate.furthestFromHome(day, points: points, in: context)
            day.activityGuesses = ActivityInference.guesses(signals)
            if let choice = await ActivityChooser.choose(signals, using: IntelligenceSettings.load().modelChain(for: .activity)) {
                day.suggestActivity(choice.kind, source: choice.decidedBy == "rules" ? .rules : .ai, reason: choice.reason)
            }
            await suggestPhotos(photos, for: day, in: context)
            day.recordRun("activity")
        }

        fillTrackFields(day)
        fillWorkoutFields(day, workouts: workouts)
        day.clearDismissedFactValues()
        var values = day.fields
        values.removeMisfits(specs: ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs)
        if values != day.fields { day.fields = values }
        try? context.save()
        enrichment.enqueue(for: day)
        return Report(workouts: workouts, healthChecked: HealthWorkouts.isAvailable && IntelligenceSettings.load().useHealthWorkouts)
    }

    /// The night after `day`: locate from fixes 21:00–06:00, then name from nearby map data
    /// when online. Never replaces a confirmed night.
    func updateNight(_ day: JournalDay, in context: ModelContext) async {
        guard day.overnight?.confidence != .confirmed else { return }
        let nightStart = day.interval.end.addingTimeInterval(-3 * 3600)        // 21:00
        let nightEnd = day.interval.end.addingTimeInterval(6 * 3600)           // 06:00 next day
        let descriptor = FetchDescriptor<LocationSample>(
            predicate: #Predicate { $0.timestamp >= nightStart && $0.timestamp < nightEnd },
            sortBy: [SortDescriptor(\.timestamp)])
        let nightPoints = ((try? context.fetch(descriptor)) ?? []).map(\.trackPoint)
        guard let spot = OvernightInference.locate(points: nightPoints, evening: day.date, timeZone: day.timeZone) else { return }
        let features = (try? await overpass.features(near: spot.coordinate, within: 5000)) ?? []
        day.suggestOvernight(OvernightInference.name(location: spot.coordinate, hours: spot.hours, features: features))
        // A newly located night may now line up with camp lists found earlier in the trip.
        if let trip = day.trip { TripCamps.align(trip, in: context) }
    }

    func suggestPhotos(_ candidates: [PhotoCandidate], for day: JournalDay, in context: ModelContext) async {
        let already = Set(day.sortedPhotos.compactMap(\.localIdentifier))
        let picks = PhotoRanking.suggest(candidates.filter { !already.contains($0.id) },
                                         visits: day.sortedVisits.map(\.coordinate))
        let start = (day.sortedPhotos.map(\.order).max() ?? -1) + 1
        for (i, pick) in picks.enumerated() {
            guard let data = await PhotoScanner.imageData(for: pick.id),
                  let photo = PhotoImport.makePhoto(data: data, localIdentifier: pick.id) else { continue }
            photo.accepted = false           // a suggestion until the user adds it
            photo.score = pick.score
            photo.suggestionReason = pick.reason
            photo.order = start + i
            context.insert(photo)
            photo.day = day
        }
    }

    /// Distance, climbing, runs etc. into fields the user hasn't edited.
    /// Workout numbers for the day's activity. The watch's distance and barometric climb
    /// replace what the phone's fixes worked out; values the user typed are never touched.
    func fillWorkoutFields(_ day: JournalDay, workouts: [WorkoutSignal]) {
        guard let totals = WorkoutTotals(workouts, kind: day.activity) else { return }
        var values = day.fields
        for spec in ActivityCatalog.fields(for: day.activity) {
            let v: FieldValue? = switch spec.source {
            // On skis the watch counts steps, so the GPS distance stands.
            case .trackDistance: day.activity == .backcountrySkiing ? nil : totals.distanceMetres.map { .number($0) }
            case .elevationGain: totals.elevationGainMetres.map { .number($0) }
            case .movingTime: totals.durationSeconds > 0 ? .number(totals.durationSeconds) : nil
            case .averageHeartRate: totals.averageHeartRate.map { .integer(Int($0.rounded())) }
            case .activeEnergy: totals.activeEnergyKcal.map { .integer(Int($0.rounded())) }
            default: nil
            }
            if let v { values.setAutomatically(spec.id, v) }
        }
        day.fields = values
    }

    func fillTrackFields(_ day: JournalDay) {
        guard let t = day.trackSummary else { return }
        var values = day.fields
        for spec in ActivityCatalog.fields(for: day.activity) {
            let v: FieldValue? = switch spec.source {
            case .trackDistance: t.distanceMetres > 0 ? .number(t.distanceMetres) : nil
            case .elevationGain: t.elevationGainMetres > 0 ? .number(t.elevationGainMetres) : nil
            case .highPoint: t.highPointMetres.map { .number($0) }
            case .movingTime, .drivingTime: t.movingTimeSeconds > 0 ? .number(t.movingTimeSeconds) : nil
            case .maxSpeed: t.maxSpeedMPS > 0 ? .number(t.maxSpeedMPS) : nil
            case .averageSpeed: t.averageMovingSpeedMPS > 0 ? .number(t.averageMovingSpeedMPS) : nil
            case .skiRuns: t.skiRuns > 0 ? .integer(t.skiRuns) : nil
            case .skiVertical: t.skiVerticalMetres > 0 ? .number(t.skiVerticalMetres) : nil
            case .tourLaps: t.tourLaps > 0 ? .integer(t.tourLaps) : nil
            case .skinVertical: t.skinVerticalMetres > 0 ? .number(t.skinVerticalMetres) : nil
            case .skinTime: t.skinSeconds > 0 ? .number(t.skinSeconds) : nil
            case .tourDescent: t.tourDescentMetres > 0 ? .number(t.tourDescentMetres) : nil
            case .placesVisited: day.sortedVisits.isEmpty ? nil : .text(day.sortedVisits.map(\.displayName).joined(separator: "\n"))
            case .primaryPlace: day.sortedVisits.max { ($0.duration ?? 0) < ($1.duration ?? 0) }.flatMap { $0.name.map { .text($0) } }
            // The trail comes from the map once it's matched; the main place stands in until then.
            case .trailName: values[spec.id] == nil ? day.sortedVisits.max { ($0.duration ?? 0) < ($1.duration ?? 0) }.flatMap { $0.name.map { .text($0) } } : nil
            default: nil
            }
            if let v { values.setAutomatically(spec.id, v) }
        }
        day.fields = values
    }
}
