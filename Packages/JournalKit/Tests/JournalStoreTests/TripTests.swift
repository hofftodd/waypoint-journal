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
        #expect(loose.activity == .home)
        #expect(outside.trip == nil)
    }

    @Test func newDatesPullInDaysAlreadyWritten() {
        let early = JournalDay(date: Self.day(12)), ride = JournalDay(date: Self.day(19)), mine = JournalDay(date: Self.day(13))
        for d in [early, ride, mine] { context.insert(d) }
        let elsewhere = Trip(name: "Elsewhere")
        context.insert(elsewhere)
        mine.trip = elsewhere                       // the user filed this one by hand
        ride.trip = nz                              // filed before the bike trip existed

        nz.startDate = Self.day(10)
        #expect(Trip.fileDays(in: context) == 2)
        #expect(early.trip?.id == nz.id)
        #expect(ride.trip?.id == bike.id)           // moved down into the sub-trip
        #expect(ride.activity == .biking)
        #expect(mine.trip?.id == elsewhere.id)
        #expect(Trip.fileDays(in: context) == 0)
    }

    @Test func addDayPicksTheNextDateWithoutAnEntry() {
        let start = Calendar.current.startOfDay(for: Self.day(18))
        #expect(bike.nextOpenDate == start)
        let first = JournalDay(date: Self.day(18))
        context.insert(first); first.trip = bike
        #expect(bike.nextOpenDate == Calendar.current.startOfDay(for: Self.day(19)))
        for d in [19, 20] { let day = JournalDay(date: Self.day(d)); context.insert(day); day.trip = bike }
        #expect(bike.nextOpenDate == Calendar.current.startOfDay(for: Self.day(21)))   // full: the day after
        #expect(Trip(name: "No dates").nextOpenDate == nil)
    }

    @Test func lengthComesFromTheDatesNotTheEntries() {
        #expect(bike.plannedDayCount == 3)
        #expect(fishing.plannedDayCount == 1)
        #expect(bike.spanDescription.hasSuffix("3 days"))
        let ride = JournalDay(date: Self.day(19))
        context.insert(ride); ride.trip = bike
        #expect(bike.spanDescription.hasSuffix("3 days · 1 written"))
        #expect(Trip(name: "Someday").plannedDayCount == nil)
    }

    @Test func dismissingAFactTakesBackItsFieldValue() {
        let day = JournalDay(date: Self.day(19))
        context.insert(day)
        let zion = DiscoveredFact(label: "Wildlife", value: "289 bird, 79 mammals", scope: .place, fieldID: "hiking.wildlife",
                                  sourceURL: URL(string: "https://en.wikipedia.org/wiki/Zion")!, sourceTitle: "Zion", quote: "289 bird")
        let mine = DiscoveredFact(label: "Trail", value: "River Trail", scope: .place, fieldID: "hiking.trail",
                                  sourceURL: URL(string: "https://en.wikipedia.org/wiki/Benham_Falls")!, sourceTitle: "Benham Falls", quote: "River Trail")
        var values = FieldValues()
        values.setAutomatically("hiking.wildlife", .text("289 bird, 79 mammals"))
        values.setByUser("hiking.trail", .text("River Trail"))
        day.fields = values
        day.discoveredFacts = [zion, mine]

        var facts = day.discoveredFacts
        for i in facts.indices { facts[i].status = .dismissed }
        day.discoveredFacts = facts
        #expect(day.fields["hiking.wildlife"] == nil)
        #expect(day.fields["hiking.trail"] == .text("River Trail"))          // the user's own stays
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
