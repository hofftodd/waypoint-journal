import Foundation

/// The part of a day that was its activity (docs/plan.md, Activity span): the watch workouts
/// that count toward it, or a ski tour's first climb to its last descent. A ski day that
/// ended with a drive to the shops keeps the drive and the shops out of the activity's
/// numbers and its place.
public enum ActivitySpan {
    /// The activity's stretches of the day, or nil when nothing marks them (no workout of
    /// that kind, no tour): then the whole day is the activity.
    public static func intervals(kind: ActivityKind, workouts: [WorkoutSignal], track: TrackSummary?) -> [DateInterval]? {
        let matching = workouts.filter { $0.counts(toward: kind) && $0.end > $0.start }
        if !matching.isEmpty { return matching.map { DateInterval(start: $0.start, end: $0.end) } }
        if kind == .backcountrySkiing, let legs = track?.tourLegs, let first = legs.first, let last = legs.last,
           last.end > first.start {
            return [DateInterval(start: first.start, end: last.end)]
        }
        return nil
    }

    /// The points inside the spans.
    public static func points(_ points: [TrackPoint], in spans: [DateInterval]) -> [TrackPoint] {
        points.filter { p in spans.contains { $0.contains(p.time) } }
    }

    /// Which of the day's stops names the activity's place: the one that overlaps the spans
    /// most, else the closest in time within `within` seconds (the trailhead before a hike, the
    /// car park after a tour). Nil when every stop is further away than that: the shops two
    /// hours after skiing aren't where the skiing was. Stops without times are skipped.
    public static func placeIndex(stops: [(arrival: Date?, departure: Date?)], spans: [DateInterval],
                                  within: TimeInterval = 3600) -> Int? {
        var best: (index: Int, overlap: Double, gap: Double)?
        for (i, stop) in stops.enumerated() {
            guard let arrival = stop.arrival else { continue }
            let departure = max(stop.departure ?? arrival, arrival)
            var overlap = 0.0, gap = Double.infinity
            for span in spans {
                overlap += max(0, min(departure, span.end).timeIntervalSince(max(arrival, span.start)))
                gap = min(gap, max(0, arrival.timeIntervalSince(span.end), span.start.timeIntervalSince(departure)))
            }
            guard gap <= within else { continue }
            if let b = best, (b.overlap, -b.gap) >= (overlap, -gap) { continue }
            best = (i, overlap, gap)
        }
        return best?.index
    }
}
