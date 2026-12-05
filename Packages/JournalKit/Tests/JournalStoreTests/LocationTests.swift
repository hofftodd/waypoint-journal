import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

@MainActor
struct LocationTests {
    @Test func settingTheLocationAgainReplacesOnlyTheUsersStop() throws {
        let context = ModelContext(try JournalStore.makeContainer(inMemory: true))
        let day = JournalDay(date: .now)
        context.insert(day)
        let recorded = PlaceVisit(coordinate: Coordinate(latitude: 43.9, longitude: -121.4), arrival: .now, departure: .now)
        day.visits = [recorded]

        day.setLocationByUser(Coordinate(latitude: 43.88, longitude: -121.37), name: "Benham Falls")
        let first = try #require(day.userLocation)
        day.setLocationByUser(Coordinate(latitude: 43.93, longitude: -121.40), name: "Aspen Camp")
        try context.save()

        #expect(day.coordinate == Coordinate(latitude: 43.93, longitude: -121.40))
        #expect(day.userLocation?.name == "Aspen Camp")
        #expect(day.visits?.count == 2)
        #expect(day.visits?.contains { $0 === recorded } == true)
        // The same stop, moved: nothing deleted for the day's screen to trip over.
        #expect(day.userLocation === first)
        #expect(first.coordinate == Coordinate(latitude: 43.93, longitude: -121.40))
        #expect(!first.isDeleted)
    }
}
