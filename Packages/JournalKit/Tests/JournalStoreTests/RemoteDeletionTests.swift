import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

/// Something deleted on another device arrives through iCloud as a delete made in another
/// context. A relationship array already in memory can still list the deleted model, and
/// reading its fields stops the app (build 70's crash on the day screen). These reproduce
/// that with a second context and check the app's readers skip what's gone.
@MainActor
struct RemoteDeletionTests {
    let container: ModelContainer

    init() throws {
        // A store on disk: the in-memory one doesn't lose rows the same way.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("remote-deletion-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let journal = ModelConfiguration("J", schema: Schema(JournalStore.syncedTypes), url: dir.appendingPathComponent("J.store"), cloudKitDatabase: .none)
        let device = ModelConfiguration("D", schema: Schema(JournalStore.deviceTypes), url: dir.appendingPathComponent("D.store"), cloudKitDatabase: .none)
        container = try ModelContainer(for: Schema(JournalStore.syncedTypes + JournalStore.deviceTypes), configurations: journal, device)

        // Made elsewhere, so this device hasn't read the stops' and photos' fields yet.
        let other = ModelContext(container)
        let trip = Trip(name: "Deschutes", startDate: .now, endDate: .now)
        other.insert(trip)
        for offset in 0..<2 {
            let day = JournalDay(date: Date.now.addingTimeInterval(Double(offset) * 86_400))
            other.insert(day)
            day.trip = trip
            for i in 0..<2 {
                let visit = PlaceVisit(coordinate: Coordinate(latitude: 44 + Double(i), longitude: -121), arrival: .now, departure: .now)
                other.insert(visit); visit.day = day
                let photo = JournalPhoto(localIdentifier: nil, cloudIdentifier: nil, takenAt: nil)
                photo.order = i
                other.insert(photo); photo.day = day
            }
        }
        try other.save()
    }

    /// Deletes in another context, then gives the main context time to hear of it.
    func deleteElsewhere<T: PersistentModel>(_ type: T.Type, keeping: Int) async throws {
        let other = ModelContext(container)
        for model in try other.fetch(FetchDescriptor<T>()).dropFirst(keeping) { other.delete(model) }
        try other.save()
        try await Task.sleep(for: .milliseconds(500))
    }

    @Test func stopsDeletedElsewhereAreSkipped() async throws {
        let day = try #require(try container.mainContext.fetch(FetchDescriptor<JournalDay>(sortBy: [SortDescriptor(\.date)])).first)
        #expect((day.visits ?? []).count == 2)          // listed, fields not read yet
        try await deleteElsewhere(PlaceVisit.self, keeping: 0)
        #expect(day.sortedVisits.map(\.isEnteredByUser).isEmpty)
        #expect(day.userLocation == nil)
    }

    @Test func photosDeletedElsewhereAreSkipped() async throws {
        let day = try #require(try container.mainContext.fetch(FetchDescriptor<JournalDay>(sortBy: [SortDescriptor(\.date)])).first)
        #expect((day.photos ?? []).count == 2)
        try await deleteElsewhere(JournalPhoto.self, keeping: 0)
        #expect(day.sortedPhotos.map(\.order).isEmpty)
    }

    @Test func daysDeletedElsewhereAreSkipped() async throws {
        let trip = try #require(try container.mainContext.fetch(FetchDescriptor<Trip>()).first)
        #expect((trip.days ?? []).count == 2)
        try await deleteElsewhere(JournalDay.self, keeping: 1)
        #expect(trip.allDays.map(\.title).count == 1)
    }

    @Test func newUnsavedStopsStillShow() throws {
        let context = container.mainContext
        let day = JournalDay(date: Date.now.addingTimeInterval(10 * 86_400))
        context.insert(day)
        day.setLocationByUser(Coordinate(latitude: 43.9, longitude: -121.4), name: "Benham Falls")
        #expect(day.sortedVisits.count == 1)
        try context.save()
        #expect(day.userLocation?.name == "Benham Falls")
    }
}
