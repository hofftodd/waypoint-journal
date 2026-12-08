import Foundation
import Testing
@testable import JournalCore

/// Only a doubtful activity is asked about, and the question names the day and the place
/// (docs/plan.md, Confirming the activity).
struct ActivityConfirmationTests {
    let bend = Coordinate(latitude: 43.98, longitude: -121.39)
    let december = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 6))!
    var away: Double { DayWorthiness.awayMetres + 30_000 }

    func guesses(_ s: DaySignals) -> [ActivityGuess] { ActivityInference.guesses(s) }

    // MARK: When to ask

    @Test func aLongWalkAloneIsAskedAbout() {
        let s = DaySignals(date: december, coordinate: bend, motion: [.walking: 2.5 * 3600], furthestFromHomeMetres: away)
        let g = guesses(s)
        #expect(g.first?.kind == .hiking)
        #expect(!ActivityConfirmation.isSure(of: .hiking, guesses: g))
    }

    @Test func aTrailheadAndALongWalkAreTakenAsHiking() {
        let s = DaySignals(date: december, coordinate: bend,
                           visits: [VisitSignal(name: "Benham Falls Trailhead", poiCategory: nil, durationSeconds: 3 * 3600, coordinate: bend)],
                           motion: [.walking: 2.5 * 3600], furthestFromHomeMetres: away)
        #expect(ActivityConfirmation.isSure(of: .hiking, guesses: guesses(s)))
    }

    @Test func aWatchWorkoutIsTakenAsItIs() {
        let start = december.addingTimeInterval(9 * 3600)
        let hike = WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(3 * 3600), distanceMetres: 8100)
        let s = DaySignals(date: december, coordinate: bend, motion: [.walking: 3 * 3600], workouts: [hike], furthestFromHomeMetres: away)
        #expect(ActivityConfirmation.isSure(of: .hiking, guesses: guesses(s)))
    }

    @Test func aModelChoiceTheRulesDidNotFavourIsAskedAbout() {
        let s = DaySignals(date: december, coordinate: bend,
                           visits: [VisitSignal(name: "Benham Falls Trailhead", poiCategory: nil, durationSeconds: 3 * 3600, coordinate: bend)],
                           motion: [.walking: 2.5 * 3600], furthestFromHomeMetres: away)
        #expect(!ActivityConfirmation.isSure(of: .fishing, guesses: guesses(s)))
    }

    @Test func aPlainDayAwayIsNotAskedAbout() {
        let s = DaySignals(date: december, coordinate: bend,
                           visits: [VisitSignal(name: "High Desert Museum", poiCategory: "MKPOICategoryMuseum", durationSeconds: 2 * 3600, coordinate: bend)],
                           furthestFromHomeMetres: away)
        #expect(ActivityConfirmation.isSure(of: .travel, guesses: guesses(s)))
    }

    @Test func anOrdinaryHomeDayIsNeverAskedAbout() {
        let s = DaySignals(date: december, coordinate: bend, motion: [.walking: 1800], furthestFromHomeMetres: 2000)
        #expect(ActivityConfirmation.isSure(of: .home, guesses: guesses(s)))
        #expect(ActivityConfirmation.isSure(of: .home, guesses: []))
    }

    @Test func homeIsAskedAboutWhenTheRulesClearlySaySomethingElse() {
        let g = [ActivityGuess(kind: .skiing, confidence: 0.85, reasons: []), ActivityGuess(kind: .home, confidence: 0.15, reasons: [])]
        #expect(!ActivityConfirmation.isSure(of: .home, guesses: g))
    }

    @Test func noRuleScoresMeansAsking() {
        #expect(!ActivityConfirmation.isSure(of: .hiking, guesses: []))
    }

    @Test func theWaitForAnAnswerEnds() {
        let end = december.addingTimeInterval(86_400)
        #expect(ActivityConfirmation.holdsWriting(dayEnd: end, now: end.addingTimeInterval(3600)))
        #expect(ActivityConfirmation.holdsWriting(dayEnd: end, now: end.addingTimeInterval(2 * 86_400)))
        #expect(!ActivityConfirmation.holdsWriting(dayEnd: end, now: end.addingTimeInterval(3 * 86_400)))
    }

    // MARK: How it reads

    var pacific: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }

    func local(_ day: Int, hour: Int = 0) -> Date {
        pacific.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func theQuestionSaysWhichDay() {
        let now = local(7, hour: 8)
        #expect(ActivityPrompt.question(.hiking, on: local(7), now: now, calendar: pacific) == "Did you go hiking today?")
        #expect(ActivityPrompt.question(.hiking, on: local(6), now: now, calendar: pacific) == "Did you go hiking yesterday?")
        #expect(ActivityPrompt.question(.fishing, on: local(4), now: now, calendar: pacific).hasPrefix("Did you go fishing on "))
        #expect(ActivityPrompt.question(.rafting, on: local(4), now: now, calendar: pacific).hasPrefix("Were you on the river on "))
        #expect(ActivityPrompt.when(local(4), now: now, calendar: pacific).contains("Friday"))
        #expect(ActivityPrompt.when(local(4), now: now, calendar: pacific) != ActivityPrompt.when(local(4), now: local(20), calendar: pacific))
    }

    @Test func theQuestionNamesTheTrailOrThePlace() {
        #expect(ActivityPrompt.placeQuestion(trail: "Deschutes River Trail", place: "Benham Falls") == "Was it on Deschutes River Trail?")
        // The trail field holding the main stop until a mapped trail matches: ask about the place.
        #expect(ActivityPrompt.placeQuestion(trail: "Smith Rock", place: "Smith Rock") == "Was it at Smith Rock?")
        #expect(ActivityPrompt.placeQuestion(trail: nil, place: "Maupin") == "Was it at Maupin?")
        #expect(ActivityPrompt.placeQuestion(trail: " ", place: nil) == nil)
    }
}
