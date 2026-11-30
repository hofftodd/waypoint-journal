import Foundation
import Testing
@testable import JournalCore

struct ActivityInferenceTests {
    let here = Coordinate(latitude: -45.0, longitude: 168.7)
    let july = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 7, day: 10))!
    let december = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 22))!

    @Test func quietDayIsTravel() {
        #expect(ActivityInference.guesses(DaySignals(date: december, coordinate: here)).first?.kind == .travel)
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
