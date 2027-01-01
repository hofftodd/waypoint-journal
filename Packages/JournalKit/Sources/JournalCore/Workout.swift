import Foundation

/// A workout from Apple Health (docs/plan.md, Capture → Workouts): recorded on purpose by
/// the user (usually on Apple Watch), so its type is the strongest activity evidence there
/// is, and its numbers beat what the phone's GPS can work out.
public struct WorkoutSignal: Codable, Hashable, Sendable {
    /// The activity the workout type implies; nil for types with no module (yoga, strength…).
    public var kind: ActivityKind?
    /// Apple's name for the type, e.g. "Hiking", "Cycling", "Paddle sports".
    public var name: String
    public var start: Date
    public var end: Date
    public var distanceMetres: Double?
    /// From the watch's barometer: better than GPS altitude.
    public var elevationGainMetres: Double?
    public var activeEnergyKcal: Double?
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    /// The app or device that recorded it, e.g. "Workout" or "Strava".
    public var source: String?
    public var hasRoute: Bool
    /// Apple Health's indoor flag, when the recording app set it (a trainer ride, a
    /// treadmill); nil when it didn't say.
    public var isIndoor: Bool?

    public init(kind: ActivityKind?, name: String, start: Date, end: Date, distanceMetres: Double? = nil,
                elevationGainMetres: Double? = nil, activeEnergyKcal: Double? = nil, averageHeartRate: Double? = nil,
                maxHeartRate: Double? = nil, source: String? = nil, hasRoute: Bool = false, isIndoor: Bool? = nil) {
        self.kind = kind; self.name = name; self.start = start; self.end = end
        self.distanceMetres = distanceMetres; self.elevationGainMetres = elevationGainMetres
        self.activeEnergyKcal = activeEnergyKcal; self.averageHeartRate = averageHeartRate
        self.maxHeartRate = maxHeartRate; self.source = source; self.hasRoute = hasRoute
        self.isIndoor = isIndoor
    }

    public var durationSeconds: Double { end.timeIntervalSince(start) }

    /// Whether this workout counts toward a day of `kind`. On a day that is a hike, a walk
    /// counts too: a short flat walk doesn't make a day a hike, but once it is one, the watch
    /// recorded it. Apple has no backcountry type, so a tour is logged as a hike (or a ski
    /// workout): on a backcountry day those count.
    public func counts(toward kind: ActivityKind) -> Bool {
        self.kind == kind
            || (kind == .hiking && self.kind == nil && name == "Walking")
            || (kind == .backcountrySkiing && [.hiking, .skiing].contains(self.kind))
    }
}

/// The day's workouts of one activity added together, for the activity's fields.
public extension WorkoutSignal {
    /// Indoors: Health says so, or, when it doesn't say, there's neither a route nor a
    /// distance (an outdoor ride from an app that keeps no route still has its distance).
    var wasIndoors: Bool { isIndoor ?? (!hasRoute && (distanceMetres ?? 0) == 0) }
}

public struct WorkoutTotals: Hashable, Sendable {
    public var count: Int
    public var durationSeconds: Double
    public var distanceMetres: Double?
    public var elevationGainMetres: Double?
    public var activeEnergyKcal: Double?
    /// Weighted by each workout's duration.
    public var averageHeartRate: Double?
    public var maxHeartRate: Double?
    /// Every one of them was indoors (`WorkoutSignal.wasIndoors`).
    public var indoors: Bool

    /// Totals of the workouts that count toward `kind` (`WorkoutSignal.counts(toward:)`);
    /// nil when there are none.
    public init?(_ workouts: [WorkoutSignal], kind: ActivityKind) {
        let matching = workouts.filter { $0.counts(toward: kind) }
        guard !matching.isEmpty else { return nil }
        func sum(_ value: (WorkoutSignal) -> Double?) -> Double? {
            let values = matching.compactMap(value)
            return values.isEmpty ? nil : values.reduce(0, +)
        }
        count = matching.count
        durationSeconds = matching.map(\.durationSeconds).reduce(0, +)
        distanceMetres = sum(\.distanceMetres)
        elevationGainMetres = sum(\.elevationGainMetres)
        activeEnergyKcal = sum(\.activeEnergyKcal)
        let withHeart = matching.filter { $0.averageHeartRate != nil && $0.durationSeconds > 0 }
        let heartSeconds = withHeart.map(\.durationSeconds).reduce(0, +)
        averageHeartRate = heartSeconds > 0
            ? withHeart.map { $0.averageHeartRate! * $0.durationSeconds }.reduce(0, +) / heartSeconds : nil
        maxHeartRate = matching.compactMap(\.maxHeartRate).max()
        indoors = matching.allSatisfy(\.wasIndoors)
    }
}
