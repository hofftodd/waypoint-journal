import Foundation
import CoreLocation
import SwiftData
import JournalCore
import JournalStore
#if os(iOS)
import UIKit
#endif

/// What the app records (Settings → Location; docs/plan.md, Capture and Battery).
public enum CaptureLevel: String, Codable, Sendable, CaseIterable {
    case off
    /// Visits + significant changes: cell/Wi-Fi based, very low power. The default.
    case placesOnly
    /// Also allows activity recordings (continuous GPS while one runs).
    case placesAndRecording
}

/// Background "places" capture: visit monitoring and significant-change updates, saved as
/// device-only `LocationSample`s and synced `PlaceVisit`s on the right day.
@MainActor
public final class PlaceCapture: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private let container: ModelContainer

    public init(container: ModelContainer) {
        self.container = container
        super.init()
        manager.delegate = self
    }

    public func apply(_ level: CaptureLevel) {
        #if os(iOS)
        switch level {
        case .off:
            manager.stopMonitoringVisits()
            manager.stopMonitoringSignificantLocationChanges()
        case .placesOnly, .placesAndRecording:
            guard manager.authorizationStatus == .authorizedAlways else {
                manager.requestAlwaysAuthorization()
                return
            }
            manager.startMonitoringVisits()
            manager.startMonitoringSignificantLocationChanges()
        }
        #endif
    }

    // Delegate callbacks arrive on the main thread because the manager was made there.
    nonisolated public func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let fixes = locations.map(Fix.init)
        Task { @MainActor in self.save(fixes) }
    }

    #if os(iOS)
    nonisolated public func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        let v = VisitFix(visit)
        Task { @MainActor in self.save(v) }
    }
    #endif

    nonisolated public func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {}

    private func save(_ fixes: [Fix]) {
        let context = container.mainContext
        for f in fixes {
            context.insert(LocationSample(timestamp: f.time, coordinate: f.coordinate, altitude: f.altitude,
                                          horizontalAccuracy: f.accuracy, speed: f.speed, isActivityRecording: false))
        }
        try? context.save()
    }

    #if os(iOS)
    private func save(_ v: VisitFix) {
        // Every stop goes in the device log; it only becomes part of a day that's worth one.
        DayGate.logStop(v.coordinate, arrival: v.arrival, departure: v.departure)
        let context = container.mainContext
        Task { @MainActor in
            guard let day = await DayGate.day(for: v.arrival ?? v.departure ?? .now, full: false, in: context) else { return }
            // A visit is reported on arrival (departure unknown) and again on departure: update in place.
            let existing = day.sortedVisits.first {
                $0.coordinate.distance(to: v.coordinate) < 100 && $0.arrival == v.arrival
            }
            let visit = existing ?? PlaceVisit(coordinate: v.coordinate, arrival: v.arrival, departure: v.departure)
            visit.departure = v.departure
            if existing == nil {
                context.insert(visit)
                visit.day = day
            }
            if day.coordinate == nil { day.coordinate = v.coordinate }
            try? context.save()
        }
    }
    #endif
}

/// An activity recording: continuous GPS while it runs (docs/plan.md, Capture).
/// Single-day stops after 14 h; multi-day runs until stopped at lower power.
@MainActor @Observable
public final class ActivityRecorder {
    public enum Mode: Sendable { case singleDay, multiDay }

    public private(set) var isRecording = false
    public private(set) var mode: Mode = .singleDay
    public private(set) var startedAt: Date?
    public private(set) var pointCount = 0
    public private(set) var lastFix: Coordinate?
    /// Battery used since start, 0...1, when the device reports it.
    public private(set) var batteryUsed: Double?
    public var stopAtBattery: Double = 0.20

    private let container: ModelContainer
    private var task: Task<Void, Never>?
    #if os(iOS)
    private var session: CLBackgroundActivitySession?
    #endif
    private var startBattery: Double?
    private var lastSaved: CLLocation?

    public init(container: ModelContainer) { self.container = container }

    public func start(_ mode: Mode) {
        guard !isRecording else { return }
        self.mode = mode
        isRecording = true
        startedAt = .now
        pointCount = 0
        startBattery = Self.batteryLevel()
        #if os(iOS)
        session = CLBackgroundActivitySession()
        #endif
        let configuration: CLLocationUpdate.LiveConfiguration = mode == .multiDay || Self.lowPowerMode ? .otherNavigation : .fitness
        task = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates(configuration) {
                    guard let self, !Task.isCancelled else { break }
                    if let location = update.location { self.handle(location) }
                    if self.shouldStop() { break }
                }
            } catch {}
            self?.finish()
        }
    }

    public func stop() {
        task?.cancel()
        finish()
    }

    /// A one-tap pin at the latest fix (works offline). Saved into the day's matching field.
    public func dropPin(_ kind: WaypointKind) -> Waypoint {
        Waypoint(kind: kind, coordinate: lastFix, time: .now)
    }

    private func handle(_ location: CLLocation) {
        guard location.horizontalAccuracy >= 0, location.horizontalAccuracy <= 100 else { return }
        // Multi-day: thin to one point per 25 m or 60 s.
        if mode == .multiDay, let last = lastSaved,
           location.distance(from: last) < 25, location.timestamp.timeIntervalSince(last.timestamp) < 60 { return }
        let f = Fix(location)
        container.mainContext.insert(LocationSample(timestamp: f.time, coordinate: f.coordinate, altitude: f.altitude,
                                                    horizontalAccuracy: f.accuracy, speed: f.speed, isActivityRecording: true))
        lastSaved = location
        lastFix = f.coordinate
        pointCount += 1
        if pointCount % 20 == 0 { try? container.mainContext.save() }
        if let start = startBattery, let now = Self.batteryLevel() { batteryUsed = max(0, start - now) }
    }

    private func shouldStop() -> Bool {
        if let level = Self.batteryLevel(), level <= stopAtBattery { return true }
        if mode == .singleDay, let startedAt, Date.now.timeIntervalSince(startedAt) > 14 * 3600 { return true }
        return false
    }

    private func finish() {
        guard isRecording else { return }
        isRecording = false
        #if os(iOS)
        session?.invalidate()
        session = nil
        #endif
        task = nil
        try? container.mainContext.save()
    }

    private static var lowPowerMode: Bool { ProcessInfo.processInfo.isLowPowerModeEnabled }

    private static func batteryLevel() -> Double? {
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        let level = UIDevice.current.batteryLevel
        return level < 0 ? nil : Double(level)
        #else
        return nil
        #endif
    }
}

/// Finds or creates the `JournalDay` for a date (the local day), filing it into a trip.
@MainActor
public enum DayStore {
    /// For something the user did (adding the day, dropping a pin): creates the day even
    /// if they deleted it before, and stops skipping that date.
    public static func day(for date: Date, in context: ModelContext) -> JournalDay {
        DismissedDays.remove(date)
        return findOrCreate(date, in: context)
    }

    /// The new entry for `date` (a date here and now) as a day in `timeZone`, where the user
    /// was that day, or the one there is. For `DayGate`, which decided it gets one.
    static func day(for date: Date, in timeZone: TimeZone, context: ModelContext) -> JournalDay {
        findOrCreate(date, timeZone: timeZone, in: context)
    }

    /// The entry for `date` (a date here and now) if there is one; never creates it (`DayGate`
    /// decides that). Matched by its date where it happened (`DayKey`): after a flight across
    /// the date line an entry's midnight can be a day off from this device's.
    public static func existingDay(for date: Date, in context: ModelContext) -> JournalDay? {
        let key = DayKey.of(date)
        // Every time zone's midnight for this date lies within a day and a half of ours.
        let from = date.addingTimeInterval(-36 * 3600), to = date.addingTimeInterval(36 * 3600)
        let near = (try? context.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.date > from && $0.date < to },
                                                                   sortBy: [SortDescriptor(\.createdAt)]))) ?? []
        return near.first { $0.dayKey == key }
    }

    private static func findOrCreate(_ date: Date, timeZone: TimeZone = .current, in context: ModelContext) -> JournalDay {
        if let existing = existingDay(for: date, in: context) { return existing }
        // The same calendar date, as a day where the user was.
        let at = TimeZoneGuess.noon(of: DayKey.of(date), in: timeZone) ?? date
        let day = JournalDay(date: at, timeZone: timeZone)
        context.insert(day)
        MadeDays.add(date)
        let roots = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.parent == nil }))) ?? []
        day.fileIntoTrip(from: roots)
        return day
    }
}

private struct Fix: Sendable {
    let time: Date, coordinate: Coordinate, altitude: Double?, accuracy: Double, speed: Double?
    init(_ l: CLLocation) {
        time = l.timestamp
        coordinate = Coordinate(latitude: l.coordinate.latitude, longitude: l.coordinate.longitude)
        altitude = l.verticalAccuracy >= 0 ? l.altitude : nil
        accuracy = l.horizontalAccuracy
        speed = l.speed >= 0 ? l.speed : nil
    }
}

#if os(iOS)
private struct VisitFix: Sendable {
    let coordinate: Coordinate, arrival: Date?, departure: Date?
    init(_ v: CLVisit) {
        coordinate = Coordinate(latitude: v.coordinate.latitude, longitude: v.coordinate.longitude)
        arrival = v.arrivalDate == .distantPast ? nil : v.arrivalDate
        departure = v.departureDate == .distantFuture ? nil : v.departureDate
    }
}
#endif
