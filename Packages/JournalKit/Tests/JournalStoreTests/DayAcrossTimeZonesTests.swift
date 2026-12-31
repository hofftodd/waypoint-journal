import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

/// Nov 29 in Oregon, and the same date made again once the phone was in Auckland (build 118
/// did this for every recent Oregon day on reaching New Zealand).
@MainActor
struct DayAcrossTimeZonesTests {
    let context: ModelContext
    let oregon = TimeZone(identifier: "America/Los_Angeles")!
    let auckland = TimeZone(identifier: "Pacific/Auckland")!

    init() throws {
        context = ModelContext(try JournalStore.makeContainer(inMemory: true))
    }

    func noon(_ day: Int, in timeZone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: 12))!
    }

    @Test func theSameDateInTwoTimeZonesHasOneKey() {
        let inOregon = JournalDay(date: noon(29, in: oregon), timeZone: oregon)
        let inAuckland = JournalDay(date: noon(29, in: auckland), timeZone: auckland)
        // Their midnights are 21 hours apart, but it's the same date where each happened.
        #expect(inOregon.date.timeIntervalSince(inAuckland.date) == 21 * 3600)
        #expect(inOregon.dayKey == "2026-11-29")
        #expect(inAuckland.dayKey == "2026-11-29")
        #expect(JournalDay(date: noon(30, in: auckland), timeZone: auckland).dayKey == "2026-11-30")
    }

    @Test func theAucklandCopyFoldsIntoTheOregonEntry() throws {
        let original = JournalDay(date: noon(29, in: oregon), timeZone: oregon)
        context.insert(original)
        original.entryPlainText = "Training hike."
        let copy = JournalDay(date: noon(29, in: auckland), timeZone: auckland)
        context.insert(copy)
        let nextDay = JournalDay(date: noon(30, in: auckland), timeZone: auckland)
        context.insert(nextDay)
        try context.save()

        #expect(DayDuplicates.merge(in: context) == 1)
        let left = try context.fetch(FetchDescriptor<JournalDay>(sortBy: [SortDescriptor(\.date)]))
        #expect(left.map(\.dayKey) == ["2026-11-29", "2026-11-30"])
        #expect(left.first?.entryPlainText == "Training hike.")
    }

    @Test func storedMidnightsConvertToTheirDates() {
        // An Oregon midnight read in Auckland, where the phone is when the new build runs:
        // 21:00 the same date, so it keeps its date.
        let oregonMidnight = JournalDay(date: noon(29, in: oregon), timeZone: oregon).date
        #expect(DayKey.fromStoredMidnight(oregonMidnight.timeIntervalSinceReferenceDate, in: auckland) == "2026-11-29")
        let aucklandMidnight = JournalDay(date: noon(29, in: auckland), timeZone: auckland).date
        #expect(DayKey.fromStoredMidnight(aucklandMidnight.timeIntervalSinceReferenceDate, in: auckland) == "2026-11-29")
    }

    @Test func aDayKeySetReadsTheOldFormatOnce() throws {
        let defaults = try #require(UserDefaults(suiteName: "DayKeySetTests-\(UUID())"))
        let set = DayKeySet(key: "new", legacyKey: "old", keepDays: 100000)
        #expect(set.load(defaults) == nil)
        let midnight = JournalDay(date: noon(29, in: .current)).date
        defaults.set([midnight.timeIntervalSinceReferenceDate], forKey: "old")
        #expect(set.load(defaults) == ["2026-11-29"])
        set.insert(noon(30, in: .current), defaults)
        #expect(defaults.array(forKey: "old") == nil)
        #expect(set.load(defaults) == ["2026-11-29", "2026-11-30"])
        #expect(set.contains(noon(30, in: .current), defaults))
    }
}
