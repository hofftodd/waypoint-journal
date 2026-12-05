import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

@MainActor
struct DayDuplicatesTests {
    let context: ModelContext
    let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 4, hour: 9))!

    init() throws {
        context = ModelContext(try JournalStore.makeContainer(inMemory: true))
    }

    func day(written: String = "", createdAt: Date = .now) -> JournalDay {
        let day = JournalDay(date: date)
        context.insert(day)
        day.createdAt = createdAt
        if !written.isEmpty { day.entryPlainText = written }
        return day
    }

    func visit(_ north: Double, on day: JournalDay) {
        let v = PlaceVisit(coordinate: Coordinate(latitude: 44 + north, longitude: -121), arrival: date, departure: date.addingTimeInterval(3600))
        context.insert(v); v.day = day
    }

    @Test func anUntouchedDuplicateFoldsIntoTheWrittenOne() throws {
        let mine = day(written: "Fished the Crooked.")
        let automatic = day()
        visit(0, on: mine); visit(0, on: automatic); visit(0.2, on: automatic)
        automatic.coordinate = Coordinate(latitude: 44, longitude: -121)
        try context.save()

        #expect(DayDuplicates.merge(in: context) == 1)
        let left = try context.fetch(FetchDescriptor<JournalDay>())
        #expect(left.count == 1)
        #expect(left.first?.entryPlainText == "Fished the Crooked.")
        #expect(left.first?.sortedVisits.count == 2)          // the stop it lacked came over
        #expect(left.first?.coordinate != nil)
    }

    @Test func twoWrittenEntriesBothStay() throws {
        _ = day(written: "Morning.")
        _ = day(written: "Evening.")
        try context.save()
        #expect(DayDuplicates.merge(in: context) == 0)
        #expect(try context.fetch(FetchDescriptor<JournalDay>()).count == 2)
    }

    @Test func ofTwoUntouchedEntriesTheOlderIsKept() throws {
        let older = day(createdAt: date)
        _ = day(createdAt: date.addingTimeInterval(600))
        try context.save()
        #expect(DayDuplicates.merge(in: context) == 1)
        #expect(try context.fetch(FetchDescriptor<JournalDay>()).first?.id == older.id)
    }

    @Test func theAppsChoiceIsAskedAboutUnlessItsTheTrips() {
        let trip = Trip(name: "Deschutes", startDate: date, endDate: date, activity: .fishing)
        context.insert(trip)
        let d = day()
        #expect(!d.needsActivityConfirmation)                  // nothing chosen yet
        d.suggestActivity(.hiking, source: .ai, reason: "2 h walking")
        #expect(d.needsActivityConfirmation)
        d.confirmActivity()
        #expect(!d.needsActivityConfirmation)
        #expect(d.activity == .hiking && d.activitySource == .user)

        let inTrip = JournalDay(date: date.addingTimeInterval(86_400))
        context.insert(inTrip)
        inTrip.trip = trip
        inTrip.suggestActivity(.fishing, source: .rules, reason: "Part of Deschutes")
        #expect(!inTrip.needsActivityConfirmation)
    }
}
