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
            let spans = ActivitySpan.intervals(kind: day.activity, workouts: workouts, track: day.trackSummary)
            // A ski day's photos are from the mountain, not the shops afterwards.
            let keep = day.activity.keepsToItsSpan ? spans : nil
            await suggestPhotos(photos.filter { p in keep.map { ActivitySpan.isNear(p.takenAt, p.takenAt, spans: $0) } ?? true },
                                for: day, in: context)
            day.recordRun("activity")
        }

        // The activity's own stretch of the day: its numbers and place leave out whatever
        // came after (the drive home, the shops), and the day is located where it happened.
        let spans = ActivitySpan.intervals(kind: day.activity, workouts: workouts, track: day.trackSummary)
        let activityPoints = spans.map { ActivitySpan.points(points, in: $0) }
        if day.userLocation == nil, let first = activityPoints?.first { day.coordinate = first.coordinate }
        // A day that is only its activity (a ski day): the map's line, and the stops, photos
        // and summary that go by `activitySpans`, are the activity's stretch alone. The
        // summary's numbers stay the whole day's, so what the runs were based on doesn't move.
        if points.count >= 10, var summary = day.trackSummary {
            if day.activity.keepsToItsSpan, let spans, let activityPoints, activityPoints.count >= 2 {
                summary.activitySpans = spans
                (summary.simplifiedPath, summary.pathBreaks) = TrackAnalysis.simplifiedPath(activityPoints)
            } else {
                summary.activitySpans = nil
            }
            if summary != day.trackSummary { day.trackSummary = summary }
        }
        fillTrackFields(day, spans: spans, points: activityPoints)
        fillWorkoutFields(day, workouts: workouts)
        day.clearDismissedFactValues()
        var values = day.fields
        values.removeMisfits(specs: ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs)
        if values != day.fields { day.fields = values }
        try? context.save()
        enrichment.enqueue(for: day)
        return Report(workouts: workouts, healthChecked: HealthWorkouts.isAvailable && IntelligenceSettings.load().useHealthWorkouts)
    }

    /// Find and name the night again, and nothing else (Update All Days with AI): unlike
    /// `build`, it doesn't redo the track numbers, which on the Mac, with no workouts or fixes,
    /// would trade the watch's for the synced track's.
    public func refreshNight(_ day: JournalDay) async {
        await updateNight(day, in: container.mainContext)
    }

    /// The night after `day`: locate from fixes and stops 21:00–06:00, then name from nearby map data
    /// when online. Never replaces a confirmed night.
    func updateNight(_ day: JournalDay, in context: ModelContext) async {
        guard day.overnight?.confidence != .confirmed else { return }
        let nightStart = day.interval.end.addingTimeInterval(-3 * 3600)        // 21:00
        let nightEnd = day.interval.end.addingTimeInterval(6 * 3600)           // 06:00 next day
        let descriptor = FetchDescriptor<LocationSample>(
            predicate: #Predicate { $0.timestamp >= nightStart && $0.timestamp < nightEnd },
            sortBy: [SortDescriptor(\.timestamp)])
        let nightPoints = ((try? context.fetch(descriptor)) ?? []).map(\.trackPoint)
        // The stops count too: a phone lying still in a lodge records one stop from evening to
        // morning and hardly a fix.
        let stops = day.sortedVisits.compactMap { v in
            v.arrival.map { NightStop(coordinate: v.coordinate, arrival: $0, departure: v.departure,
                                      name: v.name, poiCategory: v.poiCategory, locality: v.locality) }
        }
        guard let spot = OvernightInference.locate(points: nightPoints, stops: stops, evening: day.date,
                                                   timeZone: day.timeZone) else { return }
        let features = (try? await overpass.features(near: spot.coordinate, within: 5000)) ?? []
        // The stop where the night was, for its address.
        let stop = stops.filter { $0.coordinate.distance(to: spot.coordinate) <= 150 }
            .min { $0.coordinate.distance(to: spot.coordinate) < $1.coordinate.distance(to: spot.coordinate) }
        day.suggestOvernight(OvernightInference.name(location: spot.coordinate, hours: spot.hours,
                                                     features: features, stop: stop))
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
            case .indoorWorkout: totals.indoors ? .bool(true) : nil
            default: nil
            }
            if let v { values.setAutomatically(spec.id, v) }
        }
        day.fields = values
    }

    /// Distance, climbing, runs etc. from the activity's span of the day (`spans`, with its
    /// `points`), or from the whole day's track when nothing marks the span. The activity's
    /// place is the stop at or nearest that span.
    func fillTrackFields(_ day: JournalDay, spans: [DateInterval]?, points: [TrackPoint]?) {
        // No fixes on this device (the Mac): the span's numbers can't be worked out here, and
        // the whole day's would mix in the rest of the day, so only the place is filled.
        let t: TrackSummary? = if let points, !points.isEmpty { TrackAnalysis.summarize(points) }
            else if spans == nil { day.trackSummary } else { nil }
        let visits = day.sortedVisits
        let main: PlaceVisit? = if let user = day.userLocation { user }
            else if let spans { ActivitySpan.placeIndex(stops: visits.map { ($0.arrival, $0.departure, $0.name?.isEmpty == false) }, spans: spans).map { visits[$0] } }
            else { visits.max { ($0.duration ?? 0) < ($1.duration ?? 0) } }
        var values = day.fields
        for spec in ActivityCatalog.fields(for: day.activity) {
            let v: FieldValue? = switch spec.source {
            case .trackDistance: t.flatMap { $0.distanceMetres > 0 ? .number($0.distanceMetres) : nil }
            case .elevationGain: t.flatMap { $0.elevationGainMetres > 0 ? .number($0.elevationGainMetres) : nil }
            case .highPoint: t?.highPointMetres.map { .number($0) }
            case .movingTime, .drivingTime: t.flatMap { $0.movingTimeSeconds > 0 ? .number($0.movingTimeSeconds) : nil }
            case .maxSpeed: t.flatMap { $0.maxSpeedMPS > 0 ? .number($0.maxSpeedMPS) : nil }
            case .averageSpeed: t.flatMap { $0.averageMovingSpeedMPS > 0 ? .number($0.averageMovingSpeedMPS) : nil }
            case .skiRuns: t.flatMap { $0.skiRuns > 0 ? .integer($0.skiRuns) : nil }
            case .skiVertical: t.flatMap { $0.skiVerticalMetres > 0 ? .number($0.skiVerticalMetres) : nil }
            case .tourLaps: t.flatMap { $0.tourLaps > 0 ? .integer($0.tourLaps) : nil }
            case .skinVertical: t.flatMap { $0.skinVerticalMetres > 0 ? .number($0.skinVerticalMetres) : nil }
            case .skinTime: t.flatMap { $0.skinSeconds > 0 ? .number($0.skinSeconds) : nil }
            case .tourDescent: t.flatMap { $0.tourDescentMetres > 0 ? .number($0.tourDescentMetres) : nil }
            case .placesVisited: visits.isEmpty ? nil : .text(visits.map(\.displayName).joined(separator: "\n"))
            case .primaryPlace: main.flatMap { $0.name.map { .text($0) } }
            // The trail comes from the map once it's matched; the main place stands in until then.
            case .trailName: values[spec.id] == nil ? main.flatMap { $0.name.map { .text($0) } } : nil
            default: nil
            }
            if let v {
                values.setAutomatically(spec.id, v)
            } else if spans != nil, [.primaryPlace, .trailName].contains(spec.source),
                      case .text(let name)? = values[spec.id], visits.contains(where: { $0.name == name }), name != main?.name {
                // A stop named here by an earlier draft that isn't where the activity was
                // (the shops after skiing): the activity's own place, or nothing.
                values.setAutomatically(spec.id, main?.name.map { .text($0) })
            }
        }
        day.fields = values
    }
}
