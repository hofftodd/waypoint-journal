import Foundation
import SwiftData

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
