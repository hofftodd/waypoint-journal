import Foundation
import Testing
@testable import JournalCore

/// Telling skin climbs from ski descents (`TrackAnalysis.tourLegs`). The tour below is shaped
/// like a real one from Apple Watch (Dec 2026, logged as Hiking): two laps of about 225 m,
/// skinning at 400–550 m/h, transitions of 3–8 minutes, descents with stops and bursts near 40 km/h.
struct TourAnalysisTests {
    /// A stretch of the day: `metres` of altitude change over `seconds` at `speed` m/s
    /// horizontally; `burst` makes its middle `burstSeconds` that fast instead.
    struct Stretch {
        var metres: Double, seconds: Double, speed: Double, burst: Double? = nil, burstSeconds: Double = 30
    }

    /// One fix every 2 s heading north, with ±1.5 m of altitude noise and ±1 m of position jitter.
    private func track(_ stretches: [Stretch], altitude start: Double = 1935) -> [TrackPoint] {
        let t0 = Date(timeIntervalSinceReferenceDate: 819_000_000)
        var points: [TrackPoint] = []
        var north = 0.0, altitude = start, t = 0.0, i = 0
        for s in stretches {
            let steps = Int(s.seconds / 2)
            for k in 0..<steps {
                let middle = abs(Double(k) - Double(steps) / 2) * 4 < s.burstSeconds
                north += 2 * ((s.burst != nil && middle) ? s.burst! : s.speed)
                altitude += s.metres / Double(steps)
                t += 2; i += 1
                let jitter = sin(Double(i) * 2.3)
                points.append(TrackPoint(
                    time: t0.addingTimeInterval(t),
                    coordinate: Coordinate(latitude: 44 + (north + jitter) / 111_195, longitude: -121.7),
                    altitude: altitude + 1.5 * sin(Double(i) * 1.7), horizontalAccuracy: 5))
            }
        }
        return points
    }

    private var tour: [Stretch] {
        [Stretch(metres: 222, seconds: 24 * 60, speed: 0.6),           // skin
         Stretch(metres: 0, seconds: 3 * 60, speed: 0),                // transition
         Stretch(metres: -150, seconds: 4 * 60, speed: 1.8, burst: 11),
         Stretch(metres: 0, seconds: 60, speed: 0),                    // regroup
         Stretch(metres: -72, seconds: 3 * 60, speed: 1.5),
         Stretch(metres: 0, seconds: 3 * 60, speed: 0),                // transition
         Stretch(metres: 225, seconds: 31 * 60, speed: 0.5),           // skin
         Stretch(metres: 0, seconds: 8 * 60, speed: 0),                // transition
         Stretch(metres: -228, seconds: 10 * 60, speed: 1.8, burst: 10),
         Stretch(metres: 0, seconds: 5 * 60, speed: 0)]
    }

    @Test func tourSplitsIntoSkinsAndRuns() throws {
        let s = TrackAnalysis.summarize(track(tour))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski, .skin, .ski])
        #expect(s.tourLaps == 2)
        #expect(abs(s.skinVerticalMetres - 447) < 25)
        #expect(abs(s.tourDescentMetres - 450) < 25)
        // 55 min of climbing; the transitions belong to neither climb nor descent.
        #expect(abs(s.skinSeconds - 55 * 60) < 3 * 60)
        #expect(legs[1].maxSpeedMPS > 9)
        #expect(legs[0].verticalRatePerHour > 450 && legs[0].verticalRatePerHour < 650)
        #expect(s.skiRuns == 0)                     // skinning is far too slow to be a lift
    }

    @Test func theDriveHomeAndTheShopsAreNotPartOfTheTour() throws {
        // Dec 13 2026: two laps, back at the car, a drive down to town (fast, with slow
        // bends), three hours at home, then errands driving around town, uphill at road speed.
        let s = TrackAnalysis.summarize(track(tour + [
            Stretch(metres: -120, seconds: 240, speed: 9),             // car park to the highway, slow
            Stretch(metres: -700, seconds: 1500, speed: 16),           // down the highway
            Stretch(metres: -60, seconds: 240, speed: 8),              // into town
            Stretch(metres: 0, seconds: 3 * 3600, speed: 0),           // home
            Stretch(metres: 124, seconds: 26 * 60, speed: 7.9),        // driving around town
            Stretch(metres: 0, seconds: 17 * 60, speed: 0),            // the shops
        ]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski, .skin, .ski])
        #expect(s.tourLaps == 2)
        #expect(abs(s.tourDescentMetres - 450) < 25)
        let end = try #require(legs.last?.end)
        let start = try #require(legs.first?.start)
        #expect(end.timeIntervalSince(start) < 100 * 60)       // the tour, not the afternoon
    }

    @Test func lunchHalfwayUpIsStillOneClimb() throws {
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 150, seconds: 18 * 60, speed: 0.6), Stretch(metres: 0, seconds: 40 * 60, speed: 0),
            Stretch(metres: 150, seconds: 18 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -300, seconds: 8 * 60, speed: 2.5, burst: 10)]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .skin, .ski])
        #expect(s.tourLaps == 1)
        #expect(abs(s.skinVerticalMetres - 300) < 25)
    }

    @Test func coffeeAtTheSummitLodgeIsStillOneLap() throws {
        // Hike up 400 m, 50 minutes in the summit lodge, then ski down from the top.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 400, seconds: 50 * 60, speed: 0.5), Stretch(metres: 0, seconds: 50 * 60, speed: 0),
            Stretch(metres: -400, seconds: 8 * 60, speed: 3, burst: 12)]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski])
        #expect(s.tourLaps == 1)
        // One span from the bottom to the bottom, lodge included.
        let spans = try #require(ActivitySpan.intervals(kind: .backcountrySkiing, workouts: [], track: s))
        #expect(spans.count == 1)
    }

    @Test func aRunFromSomewhereElseAfterALongBreakIsNotALap() {
        // Climb 300 m, two hours later ski a run that starts 150 m lower.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 300, seconds: 40 * 60, speed: 0.5), Stretch(metres: -150, seconds: 90 * 60, speed: 0.2),
            Stretch(metres: 0, seconds: 10 * 60, speed: 0), Stretch(metres: -150, seconds: 4 * 60, speed: 3, burst: 12)]))
        #expect(s.tourLaps == 0)
    }

    @Test func aSlowSwitchbackRoadAfterTheTourIsNotARun() throws {
        // One lap, skis off at the car, then down a steep access road at 11 m/s (about 8%
        // grade), under the 12 m/s highway cut.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 220, seconds: 25 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -220, seconds: 5 * 60, speed: 3, burst: 11), Stretch(metres: 0, seconds: 6 * 60, speed: 0),
            Stretch(metres: -300, seconds: 360, speed: 11)]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski])
        #expect(abs(s.tourDescentMetres - 220) < 25)
    }

    @Test func aFastSkierOnASteepRunIsStillSkiing() throws {
        // 12 m/s for 90 s down a steep bowl: 450 m down over about 1.1 km.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 450, seconds: 55 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -450, seconds: 90, speed: 12)]))
        #expect(s.tourLaps == 1)
    }

    @Test func walkingDownToTheCouloirKeepsTheLap() throws {
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 300, seconds: 35 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -80, seconds: 15 * 60, speed: 0.5), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -220, seconds: 4 * 60, speed: 3, burst: 11)]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski])
        #expect(s.tourLaps == 1)
    }

    @Test func aLongRunoutIsStillARun() throws {
        // 200 m down over about 2 km.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 220, seconds: 25 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -200, seconds: 500, speed: 4)]))
        #expect(s.tourLaps == 1)
    }

    @Test func hikeUpAndWalkDownIsNotATour() {
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 300, seconds: 3000, speed: 1), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -300, seconds: 2400, speed: 1.2)]))
        #expect(s.tourLegs == nil)
        #expect(s.tourLaps == 0)
    }

    @Test func liftLapsAreNotATour() {
        let lap = [Stretch(metres: 400, seconds: 160, speed: 2), Stretch(metres: 0, seconds: 40, speed: 0),
                   Stretch(metres: -400, seconds: 160, speed: 6), Stretch(metres: 0, seconds: 40, speed: 0)]
        let s = TrackAnalysis.summarize(track(lap + lap))
        #expect(s.tourLegs == nil)
        #expect(s.skiRuns == 2)
    }

    @Test func slowChairliftIsNotSkinning() {
        // An old fixed-grip chair: 300 m in 18 min (1,000 m/h), then a run.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 300, seconds: 1100, speed: 1.5), Stretch(metres: 0, seconds: 60, speed: 0),
            Stretch(metres: -300, seconds: 180, speed: 6), Stretch(metres: 0, seconds: 60, speed: 0)]))
        #expect(s.tourLegs == nil)
    }

    @Test func aShortBurstDownTheTrailIsNotSkiing() {
        // A hike down with a 10 s dash at 8 m/s.
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 300, seconds: 3000, speed: 1), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -300, seconds: 2400, speed: 1.3, burst: 8, burstSeconds: 10)]))
        #expect(s.tourLegs == nil)
    }

    @Test func dipsOnTheSkinTrackStayPartOfTheClimb() throws {
        let s = TrackAnalysis.summarize(track([
            Stretch(metres: 150, seconds: 18 * 60, speed: 0.6), Stretch(metres: -25, seconds: 60, speed: 1.5),
            Stretch(metres: 150, seconds: 18 * 60, speed: 0.6), Stretch(metres: 0, seconds: 300, speed: 0),
            Stretch(metres: -275, seconds: 8 * 60, speed: 2, burst: 10)]))
        let legs = try #require(s.tourLegs)
        #expect(legs.map(\.kind) == [.skin, .ski])
        #expect(abs(s.skinVerticalMetres - 275) < 20)   // 150 up, 25 down, 150 up
    }

    @Test func toursSavedBeforeStillDecode() throws {
        let old = #"{"distanceMetres":10,"elevationGainMetres":0,"elevationLossMetres":0,"movingTimeSeconds":0,"maxSpeedMPS":0,"averageMovingSpeedMPS":0,"skiRuns":0,"skiVerticalMetres":0,"simplifiedPath":[]}"#
        let s = try JSONDecoder().decode(TrackSummary.self, from: Data(old.utf8))
        #expect(s.tourLegs == nil && s.tourLaps == 0 && s.skinVerticalMetres == 0)
    }
}

struct BackcountryInferenceTests {
    let here = Coordinate(latitude: 44.0, longitude: -121.7)
    let december = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 13))!

    private func touringTrack() -> TrackSummary {
        var t = TrackSummary()
        let start = december.addingTimeInterval(8.7 * 3600)
        t.tourLegs = [
            TourLeg(kind: .skin, start: start, end: start + 1400, startAltitude: 1939, endAltitude: 2161, distanceMetres: 860, maxSpeedMPS: 1),
            TourLeg(kind: .ski, start: start + 1600, end: start + 2000, startAltitude: 2161, endAltitude: 1936, distanceMetres: 850, maxSpeedMPS: 11),
        ]
        return t
    }

    @Test func hikingWorkoutWithSkiLapsIsBackcountry() {
        let start = december.addingTimeInterval(8.7 * 3600)
        let hike = WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(92 * 60),
                                 distanceMetres: 4800, elevationGainMetres: 473)
        let s = DaySignals(date: december, coordinate: here, track: touringTrack(), photoLabels: ["snow": 0.9], workouts: [hike])
        let top = ActivityInference.guesses(s).first!
        #expect(top.kind == .backcountrySkiing)
        #expect(top.reasons.contains { $0.contains("1 skin-and-ski lap") })
    }

    @Test func hikingWorkoutWithoutSkiLapsStaysAHike() {
        let start = december.addingTimeInterval(8.7 * 3600)
        let hike = WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(3 * 3600))
        var track = TrackSummary(); track.elevationGainMetres = 600
        let s = DaySignals(date: december, coordinate: here, track: track, workouts: [hike])
        #expect(ActivityInference.guesses(s).first?.kind == .hiking)
    }

    @Test func crossCountryWorkoutIsBackcountryWithoutATrack() {
        let start = december.addingTimeInterval(8.7 * 3600)
        let ski = WorkoutSignal(kind: .backcountrySkiing, name: "Cross-country skiing", start: start, end: start.addingTimeInterval(2 * 3600))
        #expect(ActivityInference.guesses(DaySignals(date: december, coordinate: here, workouts: [ski])).first?.kind == .backcountrySkiing)
    }

    @Test func hikingWorkoutCountsOnABackcountryDay() {
        let start = december.addingTimeInterval(8.7 * 3600)
        let hike = WorkoutSignal(kind: .hiking, name: "Hiking", start: start, end: start.addingTimeInterval(92 * 60),
                                 elevationGainMetres: 473, averageHeartRate: 165)
        let totals = WorkoutTotals([hike], kind: .backcountrySkiing)
        #expect(totals?.elevationGainMetres == 473)
        #expect(totals?.averageHeartRate == 165)
    }
}
