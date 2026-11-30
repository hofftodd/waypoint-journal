import Foundation
import Testing
@testable import JournalCore

struct DayWorthinessTests {
    let home = Coordinate(latitude: 44.0582, longitude: -121.3153)            // Bend
    func offset(_ metresNorth: Double) -> Coordinate {
        Coordinate(latitude: home.latitude + metresNorth / 111_000, longitude: home.longitude)
    }
    func workout(_ kind: ActivityKind?, minutes: Double) -> WorkoutSignal {
        WorkoutSignal(kind: kind, name: "Hiking", start: .now, end: .now.addingTimeInterval(minutes * 60))
    }

    @Test func aDayAtHomeGetsNoEntry() {
        let e = DayEvidence(home: home, positions: [home, offset(150)], stops: [offset(50)])
        #expect(DayWorthiness.reason(e) == nil)
    }

    @Test func goingOutOfTownDoes() {
        let e = DayEvidence(home: home, positions: [home, offset(40_000)])
        #expect(DayWorthiness.reason(e) == "40 km from home")
    }

    @Test func workAndTheGymDontButSomewhereNewDoes() {
        let work = offset(2_500)
        let routine = DayEvidence(home: home, stops: [work], routinePlaces: [work])
        #expect(DayWorthiness.reason(routine) == nil)
        var new = routine
        new.stops.append(offset(-3_000))
        #expect(DayWorthiness.reason(new) == "a stop somewhere new")
    }

    @Test func workoutsTripsAndPhotosCount() {
        #expect(DayWorthiness.reason(DayEvidence(home: home, workouts: [workout(.hiking, minutes: 90)])) == "Hiking workout")
        #expect(DayWorthiness.reason(DayEvidence(home: home, workouts: [workout(.hiking, minutes: 10)])) == nil)
        #expect(DayWorthiness.reason(DayEvidence(inTrip: true)) == "part of a trip")
        #expect(DayWorthiness.reason(DayEvidence(home: home, photoLocations: [offset(2_000), offset(2_100), offset(2_200)])) != nil)
        #expect(DayWorthiness.reason(DayEvidence(home: home, photoLocations: [home, home, home, nil])) == nil)
    }

    @Test func withoutAHomeOnlyTripsAndWorkoutsCount() {
        #expect(DayWorthiness.reason(DayEvidence(positions: [offset(90_000)])) == nil)
    }

    @Test func homeIsWhereMostNightsAre() {
        let nights = Array(repeating: offset(20), count: 8) + [offset(60_000), offset(60_050), offset(-80_000)]
        let found = try! #require(HomeEstimate.home(from: nights))
        #expect(found.distance(to: home) < 50)
        // A week camping doesn't move home.
        #expect(HomeEstimate.home(from: [home, home, offset(30_000), offset(30_000), offset(30_000), offset(30_000), offset(30_000)])?.distance(to: offset(30_000)) ?? 0 < 50)
        #expect(HomeEstimate.home(from: [home, home]) == nil)
    }

    @Test func routinePlacesAreRegularStops() {
        let gym = offset(1_200), cafe = offset(-4_000)
        let days = [[gym], [gym, cafe], [gym], [gym], []]
        #expect(HomeEstimate.routinePlaces(days).count == 1)
    }

    @Test func activityDefaultsToHome() {
        #expect(ActivityKind.defaultKind == .home)
        #expect(ActivityInference.guesses(DaySignals(date: .now)).first?.kind == .home)
        #expect(ActivityInference.guesses(DaySignals(date: .now, furthestFromHomeMetres: 300)).first?.kind == .home)
        #expect(ActivityInference.guesses(DaySignals(date: .now, furthestFromHomeMetres: 80_000)).first?.kind == .travel)
    }
}
