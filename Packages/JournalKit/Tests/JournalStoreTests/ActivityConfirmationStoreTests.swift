import Foundation
import SwiftData
import Testing
import JournalCore
@testable import JournalStore

/// A doubtful activity is asked about, the summary and research wait for the answer, and
/// answering "yes" doesn't make the AI run again (docs/plan.md, Confirming the activity).
@MainActor
struct ActivityConfirmationStoreTests {
    let context: ModelContext
    let day: JournalDay
    let nextMorning: Date

    let doubtful = [ActivityGuess(kind: .hiking, confidence: 0.6, reasons: ["2.5 h on foot"]),
                    ActivityGuess(kind: .travel, confidence: 0.4, reasons: ["45 km from home"])]
    let plain = [ActivityGuess(kind: .hiking, confidence: 0.88, reasons: ["Hiking workout, 3.0 h"]),
                 ActivityGuess(kind: .travel, confidence: 0.12, reasons: ["45 km from home"])]

    init() throws {
        context = ModelContext(try JournalStore.makeContainer(inMemory: true))
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 9))!
        day = JournalDay(date: date)
        context.insert(day)
        day.coordinate = Coordinate(latitude: 43.98, longitude: -121.39)
        nextMorning = day.interval.end.addingTimeInterval(8 * 3600)
    }

    @Test func aDoubtfulChoiceIsAskedAboutAndHoldsTheWriting() {
        day.activityGuesses = doubtful
        day.suggestActivity(.hiking, source: .ai, reason: "2.5 h on foot")
        #expect(day.needsActivityConfirmation)
        #expect(day.awaitsActivityAnswer(now: nextMorning))
        // Nobody answered: after a few days the summary and research go ahead with the guess.
        #expect(!day.awaitsActivityAnswer(now: nextMorning.addingTimeInterval(4 * 86_400)))
    }

    @Test func aPlainChoiceIsNotAskedAbout() {
        day.activityGuesses = plain
        day.suggestActivity(.hiking, source: .ai, reason: "Hiking workout")
        #expect(!day.needsActivityConfirmation)
        #expect(!day.awaitsActivityAnswer(now: nextMorning))
    }

    @Test func anOrdinaryHomeDayIsNotAskedAbout() {
        day.activityGuesses = [ActivityGuess(kind: .home, confidence: 1, reasons: ["stayed home"])]
        day.suggestActivity(.home, source: .rules, reason: "stayed home")
        #expect(!day.needsActivityConfirmation)
    }

    @Test func yesReleasesTheWritingWithoutRunningAnythingAgain() {
        day.activityGuesses = doubtful
        day.suggestActivity(.hiking, source: .ai, reason: "2.5 h on foot")
        day.recordRun("activity", now: nextMorning)
        day.recordRun("weather", now: nextMorning)
        day.confirmActivity()
        #expect(day.activitySource == .user)
        #expect(!day.awaitsActivityAnswer(now: nextMorning))
        // Same activity, same day: what already ran stays done.
        #expect(day.ranOnCurrentBasis("activity", now: nextMorning))
        #expect(day.ranOnCurrentBasis("weather", now: nextMorning))
    }

    @Test func aDifferentAnswerIsAppliedBeforeResearch() {
        day.activityGuesses = doubtful
        day.suggestActivity(.hiking, source: .ai, reason: "2.5 h on foot")
        day.chooseActivity(.fishing)
        #expect(day.activity == .fishing)
        #expect(!day.awaitsActivityAnswer(now: nextMorning))
        #expect(!day.ranOnCurrentBasis("discovery", now: nextMorning))
    }

    @Test func aTripsOwnActivityIsNotAskedAbout() {
        let trip = Trip(name: "Deschutes", startDate: day.date, endDate: day.date, activity: .rafting)
        context.insert(trip)
        day.trip = trip
        day.activityGuesses = [ActivityGuess(kind: .rafting, confidence: 0.3, reasons: [])]
        day.suggestActivity(.rafting, source: .rules, reason: "Part of Deschutes")
        #expect(!day.needsActivityConfirmation)
    }
}
