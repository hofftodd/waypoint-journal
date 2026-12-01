import Foundation
import SwiftData

/// Builds the two stores from docs/plan.md: synced journal data and device-only capture data.
public enum JournalStore {
    public static let cloudKitContainer = "iCloud.com.hoffmannet.WaypointJournal"

    public static let syncedTypes: [any PersistentModel.Type] = [Trip.self, JournalDay.self, PlaceVisit.self, JournalPhoto.self]
    public static let deviceTypes: [any PersistentModel.Type] = [LocationSample.self, EnrichmentTask.self, TripCampList.self]

    /// `inMemory` for tests and previews; `cloudSync` false runs without iCloud (simulator without an account).
    /// `suffix` names separate store files ("Journal-Debug"): development builds use their own
    /// data, so they never touch the journal that TestFlight builds sync.
    public static func makeContainer(inMemory: Bool = false, cloudSync: Bool = true, suffix: String = "") throws -> ModelContainer {
        let synced = ModelConfiguration(
            "Journal" + suffix,
            schema: Schema(syncedTypes),
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: (cloudSync && !inMemory) ? .private(cloudKitContainer) : .none
        )
        let device = ModelConfiguration(
            "Device" + suffix,
            schema: Schema(deviceTypes),
            isStoredInMemoryOnly: inMemory,
            cloudKitDatabase: .none
        )
        return try ModelContainer(for: Schema(syncedTypes + deviceTypes), configurations: synced, device)
    }
}
