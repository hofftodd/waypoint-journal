import Foundation
import Testing
@testable import JournalCore

/// A ski tour in the morning, then the shops in the afternoon: the activity is the tour only.
struct ActivitySpanTests {
    let morning = Date(timeIntervalSinceReferenceDate: 819_017_000)   // the tour starts
    func at(_ minutes: Double) -> Date { morning.addingTimeInterval(minutes * 60) }

    @Test func aWorkoutMarksTheSpan() throws {
        let hike = WorkoutSignal(kind: .hiking, name: "Hiking", start: at(0), end: at(92))
        let yoga = WorkoutSignal(kind: nil, name: "Yoga", start: at(300), end: at(360))
        let spans = try #require(ActivitySpan.intervals(kind: .backcountrySkiing, workouts: [hike, yoga], track: nil))
        #expect(spans == [DateInterval(start: at(0), end: at(92))])
    }

    @Test func aTourMarksTheSpanWithoutAWorkout() throws {
        var track = TrackSummary()
        track.tourLegs = [
            TourLeg(kind: .skin, start: at(5), end: at(30), startAltitude: 1939, endAltitude: 2161, distanceMetres: 850, maxSpeedMPS: 1),
            TourLeg(kind: .ski, start: at(33), end: at(40), startAltitude: 2161, endAltitude: 1937, distanceMetres: 820, maxSpeedMPS: 11),
        ]
        #expect(ActivitySpan.intervals(kind: .backcountrySkiing, workouts: [], track: track) == [DateInterval(start: at(5), end: at(40))])
        #expect(ActivitySpan.intervals(kind: .hiking, workouts: [], track: track) == nil)
    }

    @Test func nothingMarksTheSpanOfAPlainDay() {
        #expect(ActivitySpan.intervals(kind: .fishing, workouts: [], track: TrackSummary()) == nil)
    }

    @Test func pointsOutsideTheSpanAreLeftOut() {
        let points = [0.0, 50, 90, 200, 260].map {
            TrackPoint(time: at($0), coordinate: Coordinate(latitude: 44, longitude: -121.7))
        }
        let inside = ActivitySpan.points(points, in: [DateInterval(start: at(0), end: at(92))])
        #expect(inside.map(\.time) == [at(0), at(50), at(90)])
    }

    @Test func theTrailheadNamesTheActivityNotTheShops() {
        let spans = [DateInterval(start: at(0), end: at(92))]
        let stops: [(arrival: Date?, departure: Date?)] = [
            (at(-20), at(-2)),      // trailhead car park, before the tour
            (at(200), at(330)),     // shopping center, longest stop of the day
            (nil, nil),             // no times
        ]
        #expect(ActivitySpan.placeIndex(stops: stops, spans: spans) == 0)
    }

    @Test func aStopDuringTheActivityWins() {
        let spans = [DateInterval(start: at(0), end: at(180))]
        let stops: [(arrival: Date?, departure: Date?)] = [(at(-10), at(-1)), (at(60), at(90))]
        #expect(ActivitySpan.placeIndex(stops: stops, spans: spans) == 1)
    }

    @Test func onlyFarStopsNameNothing() {
        let spans = [DateInterval(start: at(0), end: at(92))]
        #expect(ActivitySpan.placeIndex(stops: [(at(200), at(330))], spans: spans) == nil)
    }
}
