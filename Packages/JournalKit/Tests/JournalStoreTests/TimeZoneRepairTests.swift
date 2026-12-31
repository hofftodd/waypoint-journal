import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

/// The month build 118 made on Auckland time, as it was in the journal on 1 Jan 2027.
@MainActor
struct TimeZoneRepairTests {
    let context: ModelContext
    let oregon = TimeZone(identifier: "America/Los_Angeles")!
    let auckland = TimeZone(identifier: "Pacific/Auckland")!
    let bend = Coordinate(latitude: 43.97, longitude: -121.416)
    let fiordland = Coordinate(latitude: -46.15, longitude: 167.47)

    init() throws {
        context = ModelContext(try JournalStore.makeContainer(inMemory: true))
    }

    func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

    @discardableResult
    func day(_ local: String, in zone: TimeZone, at place: Coordinate?, track: (String, String)? = nil,
             written: String = "", created: String) -> JournalDay {
        let day = JournalDay(date: TimeZoneGuess.noon(of: local, in: zone)!, timeZone: zone)
        context.insert(day)
        day.coordinate = place
        day.createdAt = at(created)
        if let track {
            var t = TrackSummary(); t.start = at(track.0); t.end = at(track.1); t.distanceMetres = 7_500
            day.trackSummary = t
        }
        if !written.isEmpty { day.entryPlainText = written }
        return day
    }

    @Test func theAucklandCopiesGoBackToOregonAndFoldIn() throws {
        let hike = ("2026-11-29T18:14:58Z", "2026-11-29T19:51:16Z")
        day("2026-11-29", in: oregon, at: bend, track: hike, written: "Training hike.", created: "2026-11-30T00:57:00Z")
        let copy = day("2026-11-30", in: auckland, at: bend, track: hike, created: "2026-12-18T06:42:52Z")
        // A ride with nothing but its date: placed by the entries nearest in time.
        let ride = day("2026-12-01", in: auckland, at: nil, created: "2026-12-18T06:42:52Z")
        // The trip itself stays on Auckland time.
        let tramp = day("2026-12-29", in: auckland, at: fiordland,
                        track: ("2026-12-28T20:36:00Z", "2026-12-29T03:30:00Z"), created: "2026-12-29T19:00:00Z")
        try context.save()

        let moved = TimeZoneRepair.run(in: context)
        #expect(Set(moved.map(\.id)) == [copy.id, ride.id])
        #expect(copy.timeZoneID == "America/Los_Angeles" && copy.dayKey == "2026-11-29")
        #expect(ride.timeZoneID == "America/Los_Angeles" && ride.dayKey == "2026-11-30")
        #expect(tramp.timeZoneID == "Pacific/Auckland" && tramp.dayKey == "2026-12-29")

        // Now they share a date, the copy folds into the written entry.
        #expect(DayDuplicates.merge(in: context) == 1)
        let left = try context.fetch(FetchDescriptor<JournalDay>(sortBy: [SortDescriptor(\.date)]))
        #expect(left.map(\.dayKey) == ["2026-11-29", "2026-11-30", "2026-12-29"])
        #expect(left.first?.entryPlainText == "Training hike.")
        // Run again: nothing left to move.
        #expect(TimeZoneRepair.run(in: context).isEmpty)
    }

    @Test func aJournalInOneTimeZoneIsLeftAlone() throws {
        day("2026-11-29", in: oregon, at: bend, created: "2026-11-30T00:57:00Z")
        day("2026-11-30", in: oregon, at: nil, created: "2026-12-01T00:57:00Z")
        try context.save()
        #expect(TimeZoneRepair.run(in: context).isEmpty)
    }
}
