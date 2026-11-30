import Foundation

/// Where the user lives, worked out from where their phone spends the night
/// (docs/plan.md, Capture → Which days get an entry). No setting to fill in.
public enum HomeEstimate {
    /// The spot slept at most often among `nights` (one position per night, about 3 am).
    /// Needs at least 3 nights there, and half of all the nights, so a week away doesn't
    /// move home to the campground.
    public static func home(from nights: [Coordinate], radius: Double = 300) -> Coordinate? {
        guard nights.count >= 3 else { return nil }
        var best: (center: Coordinate, count: Int)?
        for candidate in nights {
            let near = nights.filter { $0.distance(to: candidate) <= radius }
            if near.count > (best?.count ?? 0) {
                let lat = near.map(\.latitude).reduce(0, +) / Double(near.count)
                let lon = near.map(\.longitude).reduce(0, +) / Double(near.count)
                best = (Coordinate(latitude: lat, longitude: lon), near.count)
            }
        }
        guard let best, best.count >= 3, Double(best.count) >= Double(nights.count) / 2 else { return nil }
        return best.center
    }

    /// Places the user goes most days (work, the gym, school runs): any spot stopped at on
    /// `minDays` or more different days in the window.
    public static func routinePlaces(_ stopsByDay: [[Coordinate]], minDays: Int = 4, radius: Double = 300) -> [Coordinate] {
        var places: [(Coordinate, Set<Int>)] = []
        for (dayIndex, stops) in stopsByDay.enumerated() {
            for stop in stops {
                if let i = places.firstIndex(where: { $0.0.distance(to: stop) <= radius }) {
                    places[i].1.insert(dayIndex)
                } else {
                    places.append((stop, [dayIndex]))
                }
            }
        }
        return places.filter { $0.1.count >= minDays }.map(\.0)
    }
}

/// What the app knows about a day it hasn't made an entry for yet.
public struct DayEvidence: Sendable {
    public var home: Coordinate?
    /// Recorded positions through the day (background fixes, recordings, workout routes).
    public var positions: [Coordinate]
    /// Stops of 20 minutes or more.
    public var stops: [Coordinate]
    /// Places the user goes most days; stops there don't count.
    public var routinePlaces: [Coordinate]
    public var workouts: [WorkoutSignal]
    /// Where the day's photos were taken (nil for photos with no location).
    public var photoLocations: [Coordinate?]
    /// The date falls inside a trip the user set up.
    public var inTrip: Bool

    public init(home: Coordinate? = nil, positions: [Coordinate] = [], stops: [Coordinate] = [],
                routinePlaces: [Coordinate] = [], workouts: [WorkoutSignal] = [],
                photoLocations: [Coordinate?] = [], inTrip: Bool = false) {
        self.home = home; self.positions = positions; self.stops = stops; self.routinePlaces = routinePlaces
        self.workouts = workouts; self.photoLocations = photoLocations; self.inTrip = inTrip
    }

    /// Furthest the day went from home, when home is known.
    public var furthestFromHome: Double? {
        guard let home else { return nil }
        return (positions + stops).map { $0.distance(to: home) }.max()
    }
}

/// Decides whether a day gets an entry on its own. A quiet day at home doesn't; the user can
/// always add one. Each rule gives its reason, which the app logs.
public enum DayWorthiness {
    /// Further than this from home is an outing.
    public static let awayMetres: Double = 5_000
    /// A stop this close to home is home.
    static let homeRadius: Double = 300

    public static func reason(_ e: DayEvidence) -> String? {
        if e.inTrip { return "part of a trip" }
        if let w = e.workouts.first(where: { $0.durationSeconds >= 20 * 60 && $0.kind != nil }) {
            return "\(w.name) workout"
        }
        guard let home = e.home else {
            // Without a home there's no telling a day out from a day in, so only trips and
            // workouts count. The phone learns home after a few nights.
            return nil
        }
        if let far = e.furthestFromHome, far >= awayMetres {
            return String(format: "%.0f km from home", far / 1000)
        }
        let isRoutine = { (c: Coordinate) in
            c.distance(to: home) <= homeRadius || e.routinePlaces.contains { $0.distance(to: c) <= homeRadius }
        }
        if e.stops.contains(where: { !isRoutine($0) }) { return "a stop somewhere new" }
        let photosAway = e.photoLocations.compactMap { $0 }.filter { $0.distance(to: home) > 1_000 }
        if photosAway.count >= 3 { return "\(photosAway.count) photos away from home" }
        return nil
    }

    public static func isWorthAnEntry(_ e: DayEvidence) -> Bool { reason(e) != nil }
}
