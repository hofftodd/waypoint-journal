import Foundation
import SwiftData

/// Reading a relationship safely (docs/plan.md, Sync → Deletions from another device).
///
/// When another device deletes a stop, photo, day or sub-trip, iCloud removes its row here,
/// but a relationship array already in memory can still list it. Reading any field of such
/// a model stops the app ("This model instance was invalidated because its backing data
/// could no longer be found"), and neither `isDeleted` nor `modelContext` shows it. Only
/// the store knows, so these ask the store which of the listed models still exist.
extension PersistentModel {
    /// `models` without the ones no longer in the store. `stored` fetches the ones that are.
    func live<T: PersistentModel>(_ models: [T]?, stored: FetchDescriptor<T>) -> [T] {
        guard let models, !models.isEmpty else { return [] }
        // Not in a store yet (a day being made): everything listed is new and safe.
        guard let context = modelContext, let ids = try? context.fetchIdentifiers(stored) else { return models }
        let existing = Set(ids)
        return models.filter { model in
            guard model.modelContext != nil, !model.isDeleted else { return false }
            // Not saved yet: it has no row to lose.
            return existing.contains(model.persistentModelID) || model.persistentModelID.storeIdentifier == nil
        }
    }
}

public extension JournalDay {
    /// The day's stops that still exist.
    var liveVisits: [PlaceVisit] {
        let id = self.id
        return live(visits, stored: FetchDescriptor<PlaceVisit>(predicate: #Predicate { $0.day?.id == id }))
    }

    /// The day's photos that still exist.
    var livePhotos: [JournalPhoto] {
        let id = self.id
        return live(photos, stored: FetchDescriptor<JournalPhoto>(predicate: #Predicate { $0.day?.id == id }))
    }
}

public extension Trip {
    /// The trip's own days that still exist.
    var liveDays: [JournalDay] {
        let id = self.id
        return live(days, stored: FetchDescriptor<JournalDay>(predicate: #Predicate { $0.trip?.id == id }))
    }

    /// The trip's sub-trips that still exist.
    var liveChildren: [Trip] {
        let id = self.id
        return live(children, stored: FetchDescriptor<Trip>(predicate: #Predicate { $0.parent?.id == id }))
    }
}
