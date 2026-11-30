import Foundation
import SwiftData
import OSLog
import JournalCore
import JournalStore

/// Which days get an entry on their own (docs/plan.md, Capture → Which days get an entry).
/// A quiet day at home doesn't. Stops are logged on the device whether or not there's a
/// day for them yet, so a day that turns out to be worth an entry (a workout synced later,
/// photos from a walk) still gets its stops.
@MainActor
public enum DayGate {
    private static let log = Logger(subsystem: "com.hoffmannet.WaypointJournal", category: "days")

    // MARK: The stop log (device-only, 30 days)

    struct LoggedStop: Codable {
        var latitude: Double, longitude: Double
        var arrival: Date?, departure: Date?
        var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
        var time: Date { arrival ?? departure ?? .distantPast }
        var duration: Double? { arrival.flatMap { a in departure.map { $0.timeIntervalSince(a) } } }
    }

    private static let stopsKey = "loggedStops"

    static var loggedStops: [LoggedStop] {
        get {
            guard let data = UserDefaults.standard.data(forKey: stopsKey) else { return [] }
            return (try? JSONDecoder().decode([LoggedStop].self, from: data)) ?? []
        }
        set {
            let cutoff = Date.now.addingTimeInterval(-30 * 86_400)
            let kept = newValue.filter { $0.time >= cutoff }.suffix(2000)
            UserDefaults.standard.set(try? JSONEncoder().encode(Array(kept)), forKey: stopsKey)
        }
    }

    /// Records a visit from Core Location: updates the arrival it belongs to, or adds it.
    public static func logStop(_ c: Coordinate, arrival: Date?, departure: Date?) {
        var stops = loggedStops
        if let i = stops.firstIndex(where: { $0.coordinate.distance(to: c) < 100 && $0.arrival == arrival }) {
            stops[i].departure = departure
        } else {
            stops.append(LoggedStop(latitude: c.latitude, longitude: c.longitude, arrival: arrival, departure: departure))
        }
        loggedStops = stops
    }

    // MARK: Home

    private static let homeKey = "estimatedHome"
    private static let homeDateKey = "estimatedHomeDate"

    /// Where the phone spends most nights over the last 30, worked out at most once a day.
    public static func home(in context: ModelContext) -> Coordinate? {
        let defaults = UserDefaults.standard
        if let at = defaults.object(forKey: homeDateKey) as? Date, Date.now.timeIntervalSince(at) < 86_400 {
            return (defaults.array(forKey: homeKey) as? [Double]).flatMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil }
        }
        let calendar = Calendar.current
        var nights: [Coordinate] = []
        for back in 0..<30 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: .now)),
                  let from = calendar.date(byAdding: .hour, value: 1, to: day),
                  let to = calendar.date(byAdding: .hour, value: 5, to: day) else { continue }
            let descriptor = FetchDescriptor<LocationSample>(
                predicate: #Predicate { $0.timestamp >= from && $0.timestamp < to },
                sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
            if let sample = try? context.fetch(descriptor).first { nights.append(sample.trackPoint.coordinate) }
        }
        // Stops that span 3 am count as nights too (the phone often logs no fixes overnight).
        for stop in loggedStops {
            guard let a = stop.arrival else { continue }
            let threeAM = calendar.date(byAdding: .hour, value: 3, to: calendar.startOfDay(for: a.addingTimeInterval(86_400)))!
            if a < threeAM, (stop.departure ?? .distantFuture) > threeAM { nights.append(stop.coordinate) }
        }
        let home = HomeEstimate.home(from: nights)
        defaults.set(home.map { [$0.latitude, $0.longitude] }, forKey: homeKey)
        defaults.set(Date.now, forKey: homeDateKey)
        if let home { log.info("Home estimated from \(nights.count) nights: \(home.latitude, privacy: .private), \(home.longitude, privacy: .private)") }
        return home
    }

    // MARK: The decision

    /// The day for `date`, if there is one or it's worth making one. `full` also asks Apple
    /// Health and Photos, which is slower; capture callbacks pass false.
    public static func day(for date: Date, full: Bool, in context: ModelContext) async -> JournalDay? {
        if DismissedDays.contains(date) { return nil }
        if let existing = DayStore.existingDay(for: date, in: context) { return existing }
        #if os(iOS)
        let interval = Calendar.current.dateInterval(of: .day, for: date)!
        let evidence = await evidence(for: interval, full: full, in: context)
        guard let reason = DayWorthiness.reason(evidence) else { return nil }
        log.info("New day for \(interval.start.formatted(date: .abbreviated, time: .omitted)): \(reason)")
        let day = DayStore.day(for: date, in: context)
        attachLoggedStops(to: day, in: context)
        return day
        #else
        // The Mac records no places; the iPhone makes the days and they arrive through iCloud.
        return nil
        #endif
    }

    /// How far the day went from home, for the activity choice.
    public static func furthestFromHome(_ day: JournalDay, points: [TrackPoint], in context: ModelContext) -> Double? {
        DayEvidence(home: home(in: context), positions: points.map(\.coordinate),
                    stops: day.sortedVisits.map(\.coordinate)).furthestFromHome
    }

    static func evidence(for interval: DateInterval, full: Bool, in context: ModelContext) async -> DayEvidence {
        let start = interval.start, end = interval.end
        let descriptor = FetchDescriptor<LocationSample>(predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end })
        let positions = ((try? context.fetch(descriptor)) ?? []).map(\.trackPoint.coordinate)
        let all = loggedStops
        let stops = all.filter { interval.contains($0.time) && ($0.duration ?? 0) >= 20 * 60 }.map(\.coordinate)

        // Routine places: stops on four or more different days of the last three weeks.
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: all.filter { Date.now.timeIntervalSince($0.time) < 21 * 86_400 }) {
            calendar.startOfDay(for: $0.time)
        }.values.map { $0.map(\.coordinate) }

        let roots = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.parent == nil }))) ?? []
        return DayEvidence(
            home: home(in: context),
            positions: positions,
            stops: stops,
            routinePlaces: HomeEstimate.routinePlaces(Array(byDay)),
            workouts: full ? await HealthWorkouts.summaries(in: interval) : [],
            photoLocations: full ? PhotoScanner.locations(in: interval) : [],
            inTrip: roots.contains { $0.covers(interval.start) })
    }

    /// Copies the logged stops of the day onto it as `PlaceVisit`s (skipping ones it has).
    static func attachLoggedStops(to day: JournalDay, in context: ModelContext) {
        let interval = day.interval
        for stop in loggedStops where interval.contains(stop.time) {
            let have = (day.visits ?? []).contains { $0.coordinate.distance(to: stop.coordinate) < 100 && $0.arrival == stop.arrival }
            guard !have else { continue }
            let visit = PlaceVisit(coordinate: stop.coordinate, arrival: stop.arrival, departure: stop.departure)
            context.insert(visit)
            visit.day = day
        }
        if day.coordinate == nil {
            day.coordinate = day.sortedVisits.max { ($0.duration ?? 0) < ($1.duration ?? 0) }?.coordinate
        }
    }
}
