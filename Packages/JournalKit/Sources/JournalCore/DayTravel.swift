import Foundation

/// The trip that ends a day after its activity (docs/plan.md, Summary and prompts): the
/// Hump Ridge's last day ended with a 3.5 h drive to a house near Queenstown, and a summary
/// without it read as if the walk had ended there. Pure; works from synced stops only.
public enum DayTravel {
    public struct Stop: Sendable, Hashable {
        public var coordinate: Coordinate
        public var arrival: Date
        public var departure: Date?
        /// What to call it: its city, or its name.
        public var place: String?

        public init(coordinate: Coordinate, arrival: Date, departure: Date? = nil, place: String? = nil) {
            self.coordinate = coordinate; self.arrival = arrival; self.departure = departure; self.place = place
        }
    }

    /// Closer than this, it's the drive home from the trailhead's town, not worth a line.
    static let minMetres = 50_000.0
    /// Average speeds, over the straight line, that read as a drive.
    static let drivingKph = 20.0...150.0

    /// "Drove about 3.5 h to Queenstown, 147 km away" (in `system`'s units), or nil when the day didn't end far
    /// from its activity. `spans` are the activity's stretches (nil: the whole day was the
    /// activity, so nothing came after). `night` names where the day ended when the night
    /// was spent within 1 km of the last stop.
    public static func after(spans: [DateInterval]?, stops: [Stop],
                             night: (name: String, coordinate: Coordinate)? = nil,
                             system: MeasurementSystemChoice = .metric) -> String? {
        guard let spans, let end = spans.map(\.end).max() else { return nil }
        let sorted = stops.sorted { $0.arrival < $1.arrival }
        // Where the activity finished: its last stop (the car park after the walk).
        guard let finish = sorted.last(where: { ActivitySpan.isNear($0.arrival, $0.departure ?? $0.arrival, spans: spans) }) else { return nil }
        let later = sorted.filter { $0.arrival > finish.arrival && !ActivitySpan.isNear($0.arrival, $0.departure ?? $0.arrival, spans: spans) }
        guard let destination = later.last else { return nil }
        let metres = finish.coordinate.distance(to: destination.coordinate)
        guard metres >= minMetres else { return nil }

        // Time on the move: from leaving the activity to arriving, less the stops on the way.
        let left = max(end, finish.departure ?? end)
        let stopped = later.dropLast().reduce(0.0) { sum, stop in
            sum + max(0, (stop.departure ?? stop.arrival).timeIntervalSince(max(stop.arrival, left)))
        }
        let hours = (destination.arrival.timeIntervalSince(left) - stopped) / 3600
        guard hours > 0 else { return nil }

        let verb = drivingKph.contains(metres / 1000 / hours) ? "Drove" : "Travelled"
        let away = Units.display(metres, .distance, system: system)
        let halfHours = max(0.5, (hours * 2).rounded() / 2)
        let duration = halfHours == halfHours.rounded() ? "\(Int(halfHours)) h" : String(format: "%.1f h", halfHours)
        let name = night.flatMap { $0.coordinate.distance(to: destination.coordinate) <= 1000 ? $0.name : nil }
            ?? destination.place
        let to = name.map { " to \($0)" } ?? ""
        return "\(verb) about \(duration)\(to), \(Int(away.value.rounded())) \(away.symbol) away"
    }
}
