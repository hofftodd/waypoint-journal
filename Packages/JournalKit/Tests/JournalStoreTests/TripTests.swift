import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

@MainActor
struct TripTests {
    let context: ModelContext
    let nz: Trip, bike: Trip, routeburn: Trip, fishing: Trip

    init() throws {
        let container = try JournalStore.makeContainer(inMemory: true)
        context = ModelContext(container)
        nz = Trip(name: "New Zealand", startDate: Self.day(15), endDate: Self.day(31))
        bike = Trip(name: "Otago bike trip", startDate: Self.day(18), endDate: Self.day(20), activity: .biking, parent: nz)
        routeburn = Trip(name: "Routeburn", startDate: Self.day(23), endDate: Self.day(25), activity: .hiking, parent: nz)
        fishing = Trip(name: "Mataura", startDate: Self.day(27), endDate: Self.day(27), activity: .fishing, parent: nz)
        for trip in [nz, bike, routeburn, fishing] { context.insert(trip) }
    }

    static func day(_ d: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: d, hour: 10))!
    }

    @Test func filesDaysIntoInnermostTripWithItsActivity() {
        let ride = JournalDay(date: Self.day(19))
        let loose = JournalDay(date: Self.day(16))
        let outside = JournalDay(date: Self.day(2))
        for d in [ride, loose, outside] { context.insert(d); d.fileIntoTrip(from: [nz]) }

        #expect(ride.trip?.id == bike.id)
        #expect(ride.activity == .biking)
        #expect(ride.activitySource == .rules)
        #expect(loose.trip?.id == nz.id)
        #expect(loose.activity == .travel)
        #expect(outside.trip == nil)
    }

    @Test func allDaysGathersTheTreeInOrder() {
        let days = [27, 16, 19, 24].map { JournalDay(date: Self.day($0)) }
        for d in days { context.insert(d); d.fileIntoTrip(from: [nz]) }
        #expect(nz.allDays.map(\.date) == [16, 19, 24, 27].map { Calendar.current.startOfDay(for: Self.day($0)) })
        #expect(nz.ownDays.count == 1)
        #expect(fishing.path.map(\.name) == ["New Zealand", "Mataura"])
        #expect(fishing.isDescendant(of: nz))
        #expect(!nz.isDescendant(of: fishing))
    }

    @Test func userChoiceIsNeverReplaced() {
        let day = JournalDay(date: Self.day(19))
        context.insert(day)
        day.chooseActivity(.fishing)
        day.fileIntoTrip(from: [nz])
        day.suggestActivity(.skiing, source: .ai, reason: "snow in photos")
        #expect(day.activity == .fishing)
        #expect(day.trip?.id == bike.id)
    }
}
