import CoreData
import CloudKit
import os

/// What iCloud sync last did on this device, from Core Data's CloudKit events (SwiftData syncs
/// through them). A failed send otherwise shows nowhere: the other device just looks behind.
@MainActor @Observable
final class SyncMonitor {
    nonisolated static let log = Logger(subsystem: "com.hoffmannet.WaypointJournal", category: "sync")
    private(set) var lastSent: Date?
    private(set) var lastReceived: Date?
    /// The last send or receive that failed, until one of that kind succeeds.
    private(set) var problem: String?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init() {
        observer = NotificationCenter.default.addObserver(
            forName: NSPersistentCloudKitContainer.eventChangedNotification, object: nil, queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event, let end = event.endDate else { return }
            let kind = event.type
            let failure = event.succeeded ? nil : Self.describe(event.error)
            MainActor.assumeIsolated { self?.record(kind, at: end, failure: failure) }
        }
    }

    private func record(_ kind: NSPersistentCloudKitContainer.EventType, at end: Date, failure: String?) {
        let name = switch kind {
        case .export: "send"
        case .import: "receive"
        default: "setup"
        }
        if let failure {
            Self.log.error("iCloud \(name, privacy: .public) failed: \(failure, privacy: .public)")
            problem = "iCloud \(name) failed: \(failure)"
            return
        }
        Self.log.info("iCloud \(name, privacy: .public) done")
        switch kind {
        case .export: lastSent = end
        case .import: lastReceived = end
        default: break
        }
        if problem?.hasPrefix("iCloud \(name)") == true { problem = nil }
    }

    /// CloudKit wraps per-record failures in a partial failure; the first one says what went wrong.
    nonisolated static func describe(_ error: (any Error)?) -> String {
        guard let error else { return "unknown error" }
        if let ck = error as? CKError, ck.code == .partialFailure,
           let first = ck.partialErrorsByItemID?.values.first {
            return first.localizedDescription
        }
        return error.localizedDescription
    }
}
