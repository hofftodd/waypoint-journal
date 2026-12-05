import Foundation
import SwiftData
import JournalCore

/// Deleting days and trips. Synced records go through SwiftData (and so to the other
/// devices); the day's queued lookups live in the device store and are removed with it.
@MainActor
public enum JournalDeletion {
    public static func delete(_ day: JournalDay, in context: ModelContext) {
        DismissedDays.add(day.date)
        let id = day.id
        try? context.delete(model: EnrichmentTask.self, where: #Predicate { $0.dayID == id })
        context.delete(day)            // visits and photos cascade
        try? context.save()
    }

    /// Deletes `trip` and its sub-trips. With `keepingDays` the days (its own and its
    /// sub-trips') move up to the trip's parent, or stand alone; otherwise they go too.
    public static func delete(_ trip: Trip, keepingDays: Bool, in context: ModelContext) {
        let days = trip.allDays
        if keepingDays {
            for day in days { day.trip = trip.parent }
        } else {
            for day in days { delete(day, in: context) }
        }
        for tripID in [trip.id] + descendants(of: trip).map(\.id) {
            try? context.delete(model: TripCampList.self, where: #Predicate { $0.tripID == tripID })
        }
        context.delete(trip)           // sub-trips cascade
        try? context.save()
    }

    private static func descendants(of trip: Trip) -> [Trip] {
        trip.sortedChildren.flatMap { [$0] + descendants(of: $0) }
    }
}

/// Dates whose day the user deleted, so capture and the daily drafts don't bring it back
/// on this device. Adding a day by hand clears the date again. Kept for 30 days, which is
/// longer than anything creates days for automatically.
public enum DismissedDays {
    private static let key = "dismissedDays"

    public static func contains(_ date: Date) -> Bool {
        stored().contains(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate)
    }

    public static func add(_ date: Date) {
        var set = stored()
        set.insert(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate)
        save(set)
    }

    public static func remove(_ date: Date) {
        var set = stored()
        set.remove(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate)
        save(set)
    }

    private static func stored() -> Set<Double> {
        Set(UserDefaults.standard.array(forKey: key) as? [Double] ?? [])
    }

    private static func save(_ set: Set<Double>) {
        let cutoff = Date.now.addingTimeInterval(-30 * 86_400).timeIntervalSinceReferenceDate
        UserDefaults.standard.set(set.filter { $0 >= cutoff }.sorted(), forKey: key)
    }
}

/// Dates this device made an entry for. If the entry is gone and this device didn't delete
/// it, another device did: the phone must not make it again (docs/plan.md, Which days get an
/// entry). Device-only, 90 days.
public enum MadeDays {
    private static let key = "madeDays"

    public static func contains(_ date: Date) -> Bool {
        stored().contains(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate)
    }

    public static func add(_ date: Date) {
        var set = stored()
        set.insert(Calendar.current.startOfDay(for: date).timeIntervalSinceReferenceDate)
        let cutoff = Date.now.addingTimeInterval(-90 * 86_400).timeIntervalSinceReferenceDate
        UserDefaults.standard.set(set.filter { $0 >= cutoff }.sorted(), forKey: key)
    }

    private static func stored() -> Set<Double> {
        Set(UserDefaults.standard.array(forKey: key) as? [Double] ?? [])
    }
}

/// Housekeeping on what only this device keeps (docs/plan.md, Capture → What's kept).
@MainActor
public enum DeviceData {
    /// Background fixes are only needed to decide and draft recent days; recorded tracks
    /// (the app's and the watch's) are kept a year for re-drafting. Each day's own track
    /// summary and path live on the day and are never pruned.
    public static func pruneLocationSamples(in context: ModelContext, now: Date = .now) {
        let background = now.addingTimeInterval(-60 * 86_400), recorded = now.addingTimeInterval(-365 * 86_400)
        try? context.delete(model: LocationSample.self, where: #Predicate { !$0.isActivityRecording && $0.timestamp < background })
        try? context.delete(model: LocationSample.self, where: #Predicate { $0.isActivityRecording && $0.timestamp < recorded })
    }
}

/// Two entries for one date: the phone made one on its own and the Mac's New Day made
/// another before they synced (docs/plan.md, Sync → Two entries for a date).
@MainActor
public enum DayDuplicates {
    /// Folds entries the user hasn't touched into the one to keep, moving their stops over.
    /// Entries with the user's own work are never removed, so two written entries both stay.
    /// The choice of which to keep depends only on synced data, so every device agrees.
    @discardableResult
    public static func merge(in context: ModelContext) -> Int {
        let calendar = Calendar.current
        let days = (try? context.fetch(FetchDescriptor<JournalDay>())) ?? []
        var removed = 0
        for (_, group) in Dictionary(grouping: days, by: { calendar.startOfDay(for: $0.date) }) where group.count > 1 {
            let ordered = group.sorted {
                ($0.hasUserWork ? 0 : 1, $0.createdAt, $0.id.uuidString) < ($1.hasUserWork ? 0 : 1, $1.createdAt, $1.id.uuidString)
            }
            let keeper = ordered[0]
            for extra in ordered.dropFirst() where !extra.hasUserWork {
                for visit in extra.sortedVisits {
                    let have = keeper.sortedVisits.contains { $0.coordinate.distance(to: visit.coordinate) < 100 && $0.arrival == visit.arrival }
                    if have { continue }
                    visit.day = keeper
                }
                if keeper.coordinate == nil { keeper.coordinate = extra.coordinate }
                if keeper.trackSummary == nil { keeper.trackSummary = extra.trackSummary }
                if keeper.trip == nil { keeper.trip = extra.trip }
                context.delete(extra)
                removed += 1
            }
        }
        if removed > 0 { try? context.save() }
        return removed
    }
}

public extension JournalDay {
    /// Anything the user wrote, picked, typed or added: an entry with any of it is never
    /// removed as a duplicate.
    var hasUserWork: Bool {
        !entryPlainText.isEmpty || titleIsUserEdited || activitySource == .user || !fields.userEdited.isEmpty
            || sortedPhotos.contains(where: \.accepted) || overnight?.confidence == .confirmed || userLocation != nil
    }
}
