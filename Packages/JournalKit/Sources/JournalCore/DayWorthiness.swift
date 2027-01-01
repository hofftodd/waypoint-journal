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

    /// How far from home an ordinary day goes: the median, over days with any stop, of the
    /// day's furthest stop. Nil until there are `minDays` such days. A commute sets it, so
    /// "further than usual" means further than work.
    public static func usualReach(_ stopsByDay: [[Coordinate]], home: Coordinate, minDays: Int = 5) -> Double? {
        let reaches = stopsByDay.compactMap { $0.map { $0.distance(to: home) }.max() }.sorted()
        guard reaches.count >= minDays else { return nil }
        return reaches[reaches.count / 2]
    }
}

/// What the app knows about a day it hasn't made an entry for yet.
public struct DayEvidence: Sendable {
    public var home: Coordinate?
    /// Recorded positions through the day (background fixes, recordings, workout routes).
    public var positions: [Coordinate]
    /// Stops of 20 minutes or more.
    public var stops: [Coordinate]
    /// Stops of an hour or more: somewhere the user spent time, not an errand.
    public var longStops: [Coordinate]
    /// Places the user goes most days, and places they said aren't trips; nothing there counts.
    public var routinePlaces: [Coordinate]
    /// How far an ordinary day goes (`HomeEstimate.usualReach`), when known.
    public var usualReachMetres: Double?
    /// Where the night after the day was spent, once it's known (the next morning).
    public var night: Coordinate?
    public var workouts: [WorkoutSignal]
    /// Where the day's photos were taken (nil for photos with no location).
    public var photoLocations: [Coordinate?]
    /// The date falls inside a trip the user set up.
    public var inTrip: Bool

    public init(home: Coordinate? = nil, positions: [Coordinate] = [], stops: [Coordinate] = [],
                longStops: [Coordinate] = [], routinePlaces: [Coordinate] = [], usualReachMetres: Double? = nil,
                night: Coordinate? = nil, workouts: [WorkoutSignal] = [],
                photoLocations: [Coordinate?] = [], inTrip: Bool = false) {
        self.home = home; self.positions = positions; self.stops = stops; self.longStops = longStops
        self.routinePlaces = routinePlaces; self.usualReachMetres = usualReachMetres; self.night = night
        self.workouts = workouts; self.photoLocations = photoLocations; self.inTrip = inTrip
    }

    /// Furthest the day went from home, when home is known.
    public var furthestFromHome: Double? {
        guard let home else { return nil }
        return (positions + stops).map { $0.distance(to: home) }.max()
    }
}

/// What to do about a day with no entry (docs/plan.md, Capture → Which days get an entry).
public enum DayVerdict: Equatable, Sendable {
    /// Clearly a day out: make the entry. The reason is logged.
    case entry(String)
    /// Might be: ask the user. What was seen, to finish "You …", and where.
    case ask(String, at: Coordinate?)
    /// Home, work, errands: nothing.
    case none
}

/// Decides whether a day gets an entry. Only days that are clearly away from the day-to-day
/// get one on their own; doubtful ones are asked about; home, work and errands get nothing.
/// The user can always add a day themselves.
public enum DayWorthiness {
    /// Near home, for naming the day's activity (`ActivityInference`).
    public static let awayMetres: Double = 5_000
    /// This far from home is a trip whatever else is known.
    public static let tripMetres: Double = 80_000
    /// A day out starts at least this far from home, and further than usual (`outingMetres`).
    public static let minimumOutingMetres: Double = 15_000
    /// A stop this close to home is home; this close to a routine place is that place.
    static let homeRadius: Double = 300
    static let routineRadius: Double = 500

    /// How far from home counts as a day out for this user: half as far again as usual.
    public static func outingMetres(_ e: DayEvidence) -> Double {
        max(minimumOutingMetres, (e.usualReachMetres ?? 0) * 1.5)
    }

    /// How far from home is a trip for this user: 80 km, or twice as far as usual if that's
    /// more, so a long commute isn't a trip every working day.
    public static func tripThresholdMetres(_ e: DayEvidence) -> Double {
        max(tripMetres, (e.usualReachMetres ?? 0) * 2)
    }

    /// Workouts that could make a day: 20 minutes or more, of a kind the journal has.
    /// With `outdoor`, only one with a route (an indoor session earlier doesn't hide a hike later).
    static func journalWorkout(_ e: DayEvidence, outdoor: Bool = false) -> WorkoutSignal? {
        e.workouts.first { $0.durationSeconds >= 20 * 60 && $0.kind != nil && (!outdoor || ($0.hasRoute && !$0.wasIndoors)) }
    }

    public static func verdict(_ e: DayEvidence) -> DayVerdict {
        if e.inTrip { return .entry("part of a trip") }
        // Without a home there's no telling a day out from a day in, so only trips and
        // workouts count. The phone learns home after a few nights.
        guard let home = e.home else {
            // Only one that went somewhere: an indoor ride makes a day at home, wherever home is.
            if let w = journalWorkout(e, outdoor: true) { return .entry("\(w.name) workout") }
            return .none
        }
        let isRoutine = { (c: Coordinate) in
            c.distance(to: home) <= homeRadius || e.routinePlaces.contains { $0.distance(to: c) <= routineRadius }
        }
        let outing = outingMetres(e)
        // How far the day went from home, leaving out home, work and other routine places.
        let reach = (e.positions + e.stops).filter { !isRoutine($0) }.map { $0.distance(to: home) }.max() ?? 0
        // A workout makes the day only when it went somewhere: an indoor workout (no route)
        // or a ride round the neighbourhood is a day at home. On a work day (an hour or more
        // at a routine place that isn't home) it has to go as far as a day out, so a ride to
        // the office isn't an entry.
        if let w = journalWorkout(e, outdoor: true) {
            let atWork = e.longStops.contains { $0.distance(to: home) > homeRadius && isRoutine($0) }
            if reach >= (atWork ? outing : awayMetres) { return .entry("\(w.name) workout") }
        }
        if let night = e.night, night.distance(to: home) >= awayMetres, !isRoutine(night) {
            return .entry("a night away from home")
        }
        if reach >= tripThresholdMetres(e) {
            return .entry(String(format: "%.0f km from home", reach / 1000))
        }
        let away = { (c: Coordinate) in !isRoutine(c) && c.distance(to: home) >= outing }
        if let stop = e.longStops.filter(away).max(by: { $0.distance(to: home) < $1.distance(to: home) }) {
            return .ask(String(format: "spent a while %.0f km from home", stop.distance(to: home) / 1000), at: stop)
        }
        let photosAway = e.photoLocations.compactMap { $0 }.filter(away)
        if photosAway.count >= 5, let first = photosAway.first {
            return .ask(String(format: "took %d photos %.0f km from home", photosAway.count, first.distance(to: home) / 1000), at: first)
        }
        return .none
    }
}
