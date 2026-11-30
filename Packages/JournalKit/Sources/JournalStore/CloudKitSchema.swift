#if DEBUG
import Foundation
import CoreData
import SwiftData

extension JournalStore {
    /// Creates the synced models' record types in the CloudKit *Development* environment, so
    /// the schema can be deployed to Production (CloudKit Console → Deploy Schema Changes).
    /// Run once from a debug build: launch with `-initCloudKitSchema`. Debug builds only.
    public static func initializeCloudKitSchema() throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: syncedTypes) else {
            throw CocoaError(.featureUnsupported)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("schema-init-\(UUID().uuidString).store")
        let description = NSPersistentStoreDescription(url: url)
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: cloudKitContainer)
        description.shouldAddStoreAsynchronously = false
        let container = NSPersistentCloudKitContainer(name: "Journal", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var loadError: (any Error)?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }
        try container.initializeCloudKitSchema()
        for store in container.persistentStoreCoordinator.persistentStores {
            try container.persistentStoreCoordinator.remove(store)
        }
    }
}
#endif
