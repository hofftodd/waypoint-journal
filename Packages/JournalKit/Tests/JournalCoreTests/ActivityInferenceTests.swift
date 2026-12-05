import Foundation
import Testing
@testable import JournalCore

struct ActivityInferenceTests {
    let here = Coordinate(latitude: -45.0, longitude: 168.7)
    let july = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 7, day: 10))!
    let december = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 22))!

    @Test func quietDayIsHome() {
        #expect(ActivityInference.guesses(DaySignals(date: december, coordinate: here)).first?.kind == .home)
    }

    @Test func skiAreaAndLapsAreSkiing() {
        var track = TrackSummary(); track.skiRuns = 8
        let s = DaySignals(date: july, coordinate: here,
                           visits: [VisitSignal(name: "Coronet Peak", poiCategory: "MKPOICategorySkiing", durationSeconds: 5 * 3600, coordinate: here)],
                           track: track, photoLabels: ["snow": 0.9])
        let top = ActivityInference.guesses(s).first!
        #expect(top.kind == .skiing)
        #expect(top.reasons.contains { $0.contains("Coronet Peak") })
    }

    @Test func fishPhotosNearGaugeAreFishing() {
        let s = DaySignals(date: december, coordinate: here, motion: [.walking: 3600], photoLabels: ["fish": 0.8, "river": 0.7],
                           nearestGaugeMetres: 800)
        #expect(ActivityInference.guesses(s).first?.kind == .fishing)
    }

    @Test func cyclingWorkoutOutweighsPhotosAndWalking() {
        let start = december.addingTimeInterval(9 * 3600)
        let ride = WorkoutSignal(kind: .biking, name: "Cycling", start: start, end: start.addingTimeInterval(3 * 3600),
                                 distanceMetres: 62_000)
        let s = DaySignals(date: december, coordinate: here, motion: [.walking: 3 * 3600],
                           photoLabels: ["hiking": 0.9, "mountain": 0.8], workouts: [ride])
        let top = ActivityInference.guesses(s).first!
        #expect(top.kind == .biking)
        #expect(top.reasons.contains("Cycling workout, 3.0 h, 62.0 km"))
    }

    @Test func shortOrUntypedWorkoutsAreIgnored() {
        let start = december.addingTimeInterval(9 * 3600)
        let s = DaySignals(date: december, coordinate: here, workouts: [
            WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(10 * 60)),
            WorkoutSignal(kind: nil, name: "Yoga", start: start, end: start.addingTimeInterval(3600)),
        ])
        #expect(ActivityInference.guesses(s).first?.kind == .home)
    }

    @Test func workoutTotalsAddUpOneActivity() {
        let start = december.addingTimeInterval(9 * 3600)
        let totals = WorkoutTotals([
            WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(3600),
                          distanceMetres: 4000, elevationGainMetres: 300, averageHeartRate: 120, maxHeartRate: 150),
            WorkoutSignal(kind: .hiking, name: "Hiking", start: start.addingTimeInterval(7200), end: start.addingTimeInterval(4 * 3600),
                          distanceMetres: 6000, averageHeartRate: 105, maxHeartRate: 160),
            WorkoutSignal(kind: .biking, name: "Cycling", start: start, end: start.addingTimeInterval(3600), distanceMetres: 20_000),
        ], kind: .hiking)!
        #expect(totals.count == 2)
        #expect(totals.distanceMetres == 10_000)
        #expect(totals.elevationGainMetres == 300)
        #expect(totals.averageHeartRate == 110)      // (120·1 h + 105·2 h) / 3 h
        #expect(totals.maxHeartRate == 160)
        #expect(totals.activeEnergyKcal == nil)
        #expect(WorkoutTotals([], kind: .hiking) == nil)
    }

    @Test func riverSpeedTrackIsRafting() {
        var track = TrackSummary(); track.movingTimeSeconds = 5 * 3600; track.averageMovingSpeedMPS = 2.0
        track.elevationGainMetres = 20; track.distanceMetres = 36_000
        let s = DaySignals(date: december, coordinate: here, track: track, photoLabels: ["raft": 0.7], nearestGaugeMetres: 500)
        #expect(ActivityInference.guesses(s).first?.kind == .rafting)
    }

    @Test func longRideIsBiking() {
        var track = TrackSummary(); track.elevationGainMetres = 900
        let s = DaySignals(date: december, coordinate: here, track: track, motion: [.cycling: 4 * 3600])
        #expect(ActivityInference.guesses(s).first?.kind == .biking)
    }

    @Test func confidencesSumToOne() {
        let g = ActivityInference.guesses(DaySignals(date: december, coordinate: here, motion: [.automotive: 5 * 3600]))
        #expect(abs(g.map(\.confidence).reduce(0, +) - 1) < 1e-9)
        #expect(g.first?.kind == .roadTrip)
    }
}

struct WorkoutTotalsWalkTests {
    @Test func aWalkCountsOnceTheDayIsAHike() {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)      // one clock reading, so the duration is exact
        let walk = WorkoutSignal(kind: nil, name: "Walking", start: start, end: start.addingTimeInterval(6000),
                                 distanceMetres: 8000, elevationGainMetres: 40)
        #expect(WorkoutTotals([walk], kind: .hiking)?.elevationGainMetres == 40)
        #expect(WorkoutTotals([walk], kind: .hiking)?.durationSeconds == 6000)
        #expect(WorkoutTotals([walk], kind: .biking) == nil)
    }
}
