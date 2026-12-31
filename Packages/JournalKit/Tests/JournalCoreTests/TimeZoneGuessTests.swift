import Foundation
import Testing
@testable import JournalCore

struct TimeZoneGuessTests {
    let oregon = TimeZone(identifier: "America/Los_Angeles")!
    let auckland = TimeZone(identifier: "Pacific/Auckland")!
    let denver = TimeZone(identifier: "America/Denver")!
    let december = Date(timeIntervalSinceReferenceDate: 818_000_000)   // early Dec 2026

    @Test func longitudeChoosesBetweenOregonAndNewZealand() {
        #expect(TimeZoneGuess.choose(longitude: -121.4, at: december, candidates: [auckland, oregon]) == oregon)
        #expect(TimeZoneGuess.choose(longitude: 167.5, at: december, candidates: [oregon, auckland]) == auckland)
        // Across the date line: 179° E is closer to UTC+13 than to UTC-8 either way round.
        #expect(TimeZoneGuess.choose(longitude: 179, at: december, candidates: [oregon, auckland]) == auckland)
        #expect(TimeZoneGuess.choose(longitude: 0, at: december, candidates: []) == nil)
    }

    @Test func onlyABigDifferenceCounts() {
        #expect(TimeZoneGuess.differ(oregon, auckland, at: december))
        #expect(!TimeZoneGuess.differ(oregon, denver, at: december))   // an hour apart
    }

    @Test func noonOfADateInAZone() throws {
        let noon = try #require(TimeZoneGuess.noon(of: "2026-11-30", in: oregon))
        #expect(DayKey.of(noon, in: oregon) == "2026-11-30")
        #expect(noon.timeIntervalSinceReferenceDate == 817_761_600)    // 20:00 UTC
        #expect(TimeZoneGuess.noon(of: "garbage", in: oregon) == nil)
    }
}
