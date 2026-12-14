import Foundation

/// The part of a day that was its activity (docs/plan.md, Activity span): the watch workouts
/// that count toward it, or a ski tour's first climb to its last descent. A ski day that
/// ended with a drive to the shops keeps the drive and the shops out of the activity's
/// numbers and its place.
public enum ActivitySpan {
    /// The activity's stretches of the day, in order and not overlapping, or nil when nothing
    /// marks them (no workout of that kind, no tour): then the whole day is the activity. A
    /// tour counts from its first climb to its last descent even where the workout started
    /// late or stopped early; two tours more than an hour apart (a drive between trailheads)
    /// are two spans.
    public static func intervals(kind: ActivityKind, workouts: [WorkoutSignal], track: TrackSummary?) -> [DateInterval]? {
        var spans = workouts.filter { $0.counts(toward: kind) && $0.end > $0.start }
            .map { DateInterval(start: $0.start, end: $0.end) }
        if kind == .backcountrySkiing, let legs = track?.tourLegs {
            var tours: [DateInterval] = []
            var previous: TourLeg?
            for leg in legs.sorted(by: { $0.start < $1.start }) where leg.end > leg.start {
                // A climb and the run off its top are one tour however long the break between
                // (coffee at the summit lodge); otherwise legs over an hour apart are two tours.
                let sameLap = previous.map { $0.kind == .skin && leg.kind == .ski && TrackAnalysis.isLap(top: $0, run: leg) } ?? false
                if let last = tours.last, sameLap || leg.start.timeIntervalSince(last.end) <= 3600 {
                    tours[tours.count - 1] = DateInterval(start: last.start, end: max(last.end, leg.end))
                } else {
                    tours.append(DateInterval(start: leg.start, end: leg.end))
                }
                previous = leg
            }
            spans += tours
        }
        guard !spans.isEmpty else { return nil }
        var merged: [DateInterval] = []
        for span in spans.sorted(by: { $0.start < $1.start }) {
            if let previous = merged.last, span.start <= previous.end {
                merged[merged.count - 1] = DateInterval(start: previous.start, end: max(previous.end, span.end))
            } else {
                merged.append(span)
            }
        }
        return merged
    }

    /// The spans an entry keeps to, on any device: those saved by the device that had the
    /// fixes, else a tour's own (which the synced track summary carries).
    public static func saved(kind: ActivityKind, track: TrackSummary?) -> [DateInterval]? {
        guard kind.keepsToItsSpan else { return nil }
        if let spans = track?.activitySpans, !spans.isEmpty { return spans }
        return intervals(kind: kind, workouts: [], track: track)
    }

    /// The points inside the spans.
    public static func points(_ points: [TrackPoint], in spans: [DateInterval]) -> [TrackPoint] {
        points.filter { p in spans.contains { $0.contains(p.time) } }
    }

    /// How far from the spans something from `start` to `end` happened: 0 when it overlaps
    /// them, otherwise the seconds to the nearest one; plus how many seconds overlap.
    public static func distance(from start: Date, to end: Date, spans: [DateInterval]) -> (gap: TimeInterval, overlap: TimeInterval) {
        let end = max(end, start)
        var overlap = 0.0, gap = Double.infinity
        for span in spans {
            overlap += max(0, min(end, span.end).timeIntervalSince(max(start, span.start)))
            gap = min(gap, max(0, start.timeIntervalSince(span.end), span.start.timeIntervalSince(end)))
        }
        return (gap, overlap)
    }

    /// Whether something from `start` to `end` belongs to the activity: during it, or within
    /// `within` seconds (the car park before, back at the car after). Twenty minutes: a stop
    /// at home 35 minutes after a tour is not part of it.
    public static func isNear(_ start: Date, _ end: Date, spans: [DateInterval], within: TimeInterval = 1200) -> Bool {
        distance(from: start, to: end, spans: spans).gap <= within
    }

    /// Which of the day's stops names the activity's place, among those overlapping the spans
    /// or within `within` seconds of them (the trailhead before a hike, the car park after a
    /// tour): a stop with a name before one without, then the one overlapping most, then the
    /// closest in time. Nil when every stop is further away than that: the shops two hours
    /// after skiing aren't where the skiing was. Stops without times are skipped.
    public static func placeIndex(stops: [(arrival: Date?, departure: Date?, named: Bool)], spans: [DateInterval],
                                  within: TimeInterval = 1200) -> Int? {
        var best: (index: Int, named: Bool, overlap: Double, gap: Double)?
        for (i, stop) in stops.enumerated() {
            guard let arrival = stop.arrival else { continue }
            let (gap, overlap) = distance(from: arrival, to: stop.departure ?? arrival, spans: spans)
            guard gap <= within else { continue }
            if let b = best, (b.named ? 1 : 0, b.overlap, -b.gap) >= (stop.named ? 1 : 0, overlap, -gap) { continue }
            best = (i, stop.named, overlap, gap)
        }
        return best?.index
    }
}
