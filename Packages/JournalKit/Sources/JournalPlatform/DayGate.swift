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

    // MARK: Places the user said aren't trips

    private static let notTripsKey = "notTripPlaces"

    /// Where the user answered "not a trip": nothing there is asked about again.
    static var notTripPlaces: [Coordinate] {
        get { (UserDefaults.standard.array(forKey: notTripsKey) as? [[Double]] ?? []).compactMap { $0.count == 2 ? Coordinate(latitude: $0[0], longitude: $0[1]) : nil } }
        set { UserDefaults.standard.set(newValue.suffix(200).map { [$0.latitude, $0.longitude] }, forKey: notTripsKey) }
    }

    // MARK: The decision

    /// The day for `date`: the one there is, or a new one when the day is clearly a day out.
    /// A doubtful day is put to the user (`DayQuestions`) and gets nothing until they answer.
    /// `full` also asks Apple Health and Photos (not from a background location callback).
    public static func day(for date: Date, full: Bool, in context: ModelContext) async -> JournalDay? {
        if DismissedDays.contains(date) { return nil }
        if let existing = DayStore.existingDay(for: date, in: context) {
            DayQuestions.shared.remove(date)
            return existing
        }
        if MadeDays.contains(date) {
            // This device made the entry and didn't delete it, so another device did.
            log.info("Entry for \(date.formatted(date: .abbreviated, time: .omitted)) was deleted on another device; not making it again")
            DismissedDays.add(date)
            return nil
        }
        #if os(iOS)
        // The day as it was where the user was: a date before a long flight is a day in the
        // time zone left behind, not this one (build 118 made Oregon's days on Auckland time).
        let timeZone = timeZone(for: date, in: context)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let interval = calendar.dateInterval(of: .day, for: TimeZoneGuess.noon(of: DayKey.of(date), in: timeZone) ?? date)!
        let evidence = await evidence(for: interval, full: full, in: context)
        // An entry may have arrived while Health and Photos were asked.
        if let existing = DayStore.existingDay(for: date, in: context) { return existing }
        switch DayWorthiness.verdict(evidence) {
        case .entry(let reason):
            log.info("New day for \(interval.start.formatted(date: .abbreviated, time: .omitted)): \(reason)")
            return make(date, in: context)
        case .ask(let seen, let place):
            log.info("Asking about \(interval.start.formatted(date: .abbreviated, time: .omitted)): \(seen)")
            // By the date as read here, which is how questions are matched and answered.
            DayQuestions.shared.ask(DayCandidate(date: Calendar.current.startOfDay(for: date), seen: seen,
                                                 latitude: place?.latitude, longitude: place?.longitude))
            return nil
        case .none:
            return nil
        }
        #else
        // The Mac records no places; the iPhone makes the days and they arrive through iCloud.
        return nil
        #endif
    }

    /// Makes the entry for `date` with the stops logged for it, as a day where the user was.
    static func make(_ date: Date, in context: ModelContext) -> JournalDay {
        DismissedDays.remove(date)
        let day = DayStore.day(for: date, in: timeZone(for: date, in: context), context: context)
        attachLoggedStops(to: day, in: context)
        DayQuestions.shared.remove(date)
        return day
    }

    // MARK: Time zones

    private static let seenTimeZonesKey = "seenTimeZones"

    /// Notes the time zone the device is in now, so a later guess can choose it again after
    /// a flight even before any entry was made there.
    public static func noteTimeZone() {
        var seen = UserDefaults.standard.stringArray(forKey: seenTimeZonesKey) ?? []
        let now = TimeZone.current.identifier
        guard !seen.contains(now) else { return }
        seen = (seen + [now]).suffix(20).map { $0 }
        UserDefaults.standard.set(seen, forKey: seenTimeZonesKey)
    }

    /// The time zone the user was in on `date` (a date here and now), from where the phone
    /// was during it (`TimeZoneGuess`); this one when nothing says otherwise or the best fit
    /// is only a few hours off.
    static func timeZone(for date: Date, in context: ModelContext) -> TimeZone {
        let here = TimeZone.current
        guard let around = Calendar.current.dateInterval(of: .day, for: date) else { return here }
        let (start, end) = (around.start, around.end)
        var fetch = FetchDescriptor<LocationSample>(predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end },
                                                    sortBy: [SortDescriptor(\.timestamp)])
        fetch.fetchLimit = 500
        let longitudes = ((try? context.fetch(fetch)) ?? []).map(\.trackPoint.coordinate.longitude)
            + loggedStops.filter { around.contains($0.time) }.map(\.longitude)
        guard !longitudes.isEmpty else { return here }
        let longitude = longitudes.sorted()[longitudes.count / 2]
        let known = ((try? context.fetch(FetchDescriptor<JournalDay>())) ?? []).map(\.timeZoneID)
            + (UserDefaults.standard.stringArray(forKey: seenTimeZonesKey) ?? [])
        let candidates = [here] + Set(known).compactMap(TimeZone.init(identifier:)).sorted { $0.identifier < $1.identifier }
        let middle = around.start.addingTimeInterval(around.duration / 2)
        guard let best = TimeZoneGuess.choose(longitude: longitude, at: middle, candidates: candidates),
              TimeZoneGuess.differ(best, here, at: middle) else { return here }
        log.info("\(date.formatted(date: .abbreviated, time: .omitted)) was spent in \(best.identifier, privacy: .public), not here")
        return best
    }

    // MARK: Days missed while the app was closed

    /// Dates already decided, by `DayKey`, so a change of time zone doesn't decide them again.
    private static let evaluatedDays = DayKeySet(key: "evaluatedDayKeys", legacyKey: "evaluatedDays", keepDays: 100)

    /// Looks at every date that hasn't been decided yet: the last 30 days (a week offline
    /// on a river still gets its days), and every past date inside a trip, so a trip the
    /// user tells the app about afterwards gets its days. Returns the entries it made, for
    /// drafting. Today and yesterday are `AppModel`'s to draft each time.
    public static func backfill(in context: ModelContext) async -> [JournalDay] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: .now)
        let stored = evaluatedDays.load()
        var evaluated = stored ?? []
        var dates = Set<Date>()
        // The first time, only the last week: a month of old days and questions at once
        // would be a lot to be handed.
        for back in 2...(stored == nil ? 7 : 30) {
            if let date = calendar.date(byAdding: .day, value: -back, to: today),
               !evaluated.contains(DayKey.of(date)) { dates.insert(date) }
        }
        let earliest = calendar.date(byAdding: .day, value: -90, to: today)!
        for trip in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] {
            guard let start = trip.startDate, let end = trip.endDate else { continue }
            var date = max(calendar.startOfDay(for: start), earliest)
            let last = min(calendar.startOfDay(for: end), today)
            while date <= last {
                dates.insert(date)
                date = calendar.date(byAdding: .day, value: 1, to: date) ?? last.addingTimeInterval(86_400)
            }
        }
        var made: [JournalDay] = []
        let settledBefore = calendar.date(byAdding: .day, value: -1, to: today)!
        for date in dates.sorted() {
            if DayStore.existingDay(for: date, in: context) == nil,
               let day = await day(for: date, full: true, in: context) { made.append(day) }
            // Yesterday's night isn't known until morning; older dates are settled.
            if date < settledBefore { evaluated.insert(DayKey.of(date)) }
        }
        if stored == nil {
            for back in 8...30 {
                if let date = calendar.date(byAdding: .day, value: -back, to: today) { evaluated.insert(DayKey.of(date)) }
            }
        }
        evaluatedDays.save(evaluated)
        if !made.isEmpty { try? context.save() }
        return made
    }

    /// How far the day went from home, for the activity choice.
    public static func furthestFromHome(_ day: JournalDay, points: [TrackPoint], in context: ModelContext) -> Double? {
        DayEvidence(home: home(in: context), positions: points.map(\.coordinate),
                    stops: day.sortedVisits.map(\.coordinate)).furthestFromHome
    }

    /// Fixes less accurate than this don't count towards a day's verdict.
    static let maxFixAccuracyMetres: Double = 200

    static func evidence(for interval: DateInterval, full: Bool, in context: ModelContext) async -> DayEvidence {
        let start = interval.start, end = interval.end
        let descriptor = FetchDescriptor<LocationSample>(predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end })
        // A fix that could be kilometres out (a cell-tower guess) could make a trip of a day
        // at home; leave those out.
        let positions = ((try? context.fetch(descriptor)) ?? [])
            .filter { $0.horizontalAccuracy >= 0 && $0.horizontalAccuracy <= maxFixAccuracyMetres }
            .map(\.trackPoint.coordinate)
        let all = loggedStops
        let today = all.filter { interval.contains($0.time) }
        let home = home(in: context)

        // Routine places: stops on four or more different days of the last three weeks.
        let calendar = Calendar.current
        let byDay = Dictionary(grouping: all.filter { Date.now.timeIntervalSince($0.time) < 21 * 86_400 }) {
            calendar.startOfDay(for: $0.time)
        }.values.map { $0.map(\.coordinate) }

        let roots = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.parent == nil }))) ?? []
        return DayEvidence(
            home: home,
            positions: positions,
            stops: today.filter { ($0.duration ?? 0) >= 20 * 60 }.map(\.coordinate),
            longStops: today.filter { ($0.duration ?? 0) >= 60 * 60 }.map(\.coordinate),
            routinePlaces: HomeEstimate.routinePlaces(Array(byDay)) + notTripPlaces,
            usualReachMetres: home.flatMap { HomeEstimate.usualReach(Array(byDay), home: $0) },
            night: night(after: interval, stops: all, in: context),
            workouts: full ? await HealthWorkouts.summaries(in: interval) : [],
            photoLocations: full ? PhotoScanner.locations(in: interval) : [],
            inTrip: roots.contains { $0.covers(interval.start) })
    }

    /// Where the night after the day was spent: the stop that spans 3 am, or else a fix
    /// between 1 and 5 am. Nil until that night is over.
    static func night(after interval: DateInterval, stops: [LoggedStop], in context: ModelContext) -> Coordinate? {
        let from = interval.end.addingTimeInterval(3600), threeAM = interval.end.addingTimeInterval(3 * 3600)
        let to = interval.end.addingTimeInterval(5 * 3600)
        guard Date.now >= to else { return nil }
        if let stop = stops.first(where: { ($0.arrival ?? .distantFuture) < threeAM && ($0.departure ?? .distantFuture) > threeAM }) {
            return stop.coordinate
        }
        let descriptor = FetchDescriptor<LocationSample>(predicate: #Predicate { $0.timestamp >= from && $0.timestamp < to },
                                                         sortBy: [SortDescriptor(\.timestamp)])
        return (try? context.fetch(descriptor))?.first?.trackPoint.coordinate
    }

    /// Copies the logged stops of the day onto it as `PlaceVisit`s (skipping ones it has).
    static func attachLoggedStops(to day: JournalDay, in context: ModelContext) {
        let interval = day.interval
        for stop in loggedStops where interval.contains(stop.time) {
            let have = day.sortedVisits.contains { $0.coordinate.distance(to: stop.coordinate) < 100 && $0.arrival == stop.arrival }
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
