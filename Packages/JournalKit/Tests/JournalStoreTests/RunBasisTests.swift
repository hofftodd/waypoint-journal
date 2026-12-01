import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

/// Automatic AI and lookups run once per set of inputs (docs/plan.md, When AI runs again).
@MainActor
struct RunBasisTests {
    let context: ModelContext
    let day: JournalDay
    let later: Date

    init() throws {
        context = ModelContext(try JournalStore.makeContainer(inMemory: true))
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 9))!
        day = JournalDay(date: date)
        context.insert(day)
        day.coordinate = Coordinate(latitude: 39.75, longitude: -105.22)
        later = date.addingTimeInterval(3 * 86_400)
    }

    @Test func aFinishedRunIsNotRepeated() {
        for name in ["discovery", "summary", "weather", "activity"] {
            #expect(!day.ranOnCurrentBasis(name, now: later))
            day.recordRun(name, now: later)
            #expect(day.ranOnCurrentBasis(name, now: later))
        }
    }

    @Test func aWatchTrackBringsResearchAndTheSummaryBack() {
        day.recordRun("discovery", now: later)
        day.recordRun("summary", now: later)
        day.recordRun("weather", now: later)
        var track = TrackSummary()
        track.distanceMetres = 8_100
        day.trackSummary = track
        #expect(!day.ranOnCurrentBasis("discovery", now: later))
        #expect(!day.ranOnCurrentBasis("summary", now: later))
        #expect(day.ranOnCurrentBasis("weather", now: later))
    }

    @Test func anActivityChangeBringsResearchBack() {
        day.recordRun("discovery", now: later)
        day.suggestActivity(.hiking, source: .user, reason: nil)
        #expect(!day.ranOnCurrentBasis("discovery", now: later))
    }

    @Test func movingTheDayBringsEverythingBack() {
        day.recordRun("weather", now: later)
        day.coordinate = Coordinate(latitude: 37.3, longitude: -113.0)
        #expect(!day.ranOnCurrentBasis("weather", now: later))
    }

    @Test func todaysWeatherIsFetchedAgainOnceTheDayIsOver() {
        let during = day.date.addingTimeInterval(4 * 3600)
        day.recordRun("weather", now: during)
        #expect(day.ranOnCurrentBasis("weather", now: during))
        #expect(!day.ranOnCurrentBasis("weather", now: later))
    }

    @Test func aGrowingTrackDoesNotRepeatResearch() {
        var track = TrackSummary()
        track.distanceMetres = 2_000
        day.trackSummary = track
        day.recordRun("discovery", now: later)
        track.distanceMetres = 9_000
        day.trackSummary = track
        #expect(day.ranOnCurrentBasis("discovery", now: later))
    }
}
