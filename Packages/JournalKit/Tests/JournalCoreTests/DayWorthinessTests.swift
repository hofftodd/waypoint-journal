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

    @Test func aDayAtHomeGetsNothing() {
        let e = DayEvidence(home: home, positions: [home, offset(150)], stops: [offset(50)])
        #expect(DayWorthiness.verdict(e) == .none)
    }

    @Test func workAndErrandsGetNothing() {
        let work = offset(22_000)
        // The commute's fixes, the office, lunch near it, and a shop across town.
        let e = DayEvidence(home: home, positions: [home, offset(9_000), offset(18_000), work],
                            stops: [work, offset(21_000), offset(-6_000)], longStops: [work, offset(21_000)],
                            routinePlaces: [work], usualReachMetres: 22_000)
        #expect(DayWorthiness.verdict(e) == .none)
    }

    @Test func beforeWorkIsLearnedItAsksRatherThanAssumes() {
        let work = offset(22_000)
        let e = DayEvidence(home: home, stops: [work], longStops: [work])
        #expect(DayWorthiness.verdict(e) == .ask("spent a while 22 km from home", at: work))
    }

    @Test func anAfternoonSomewhereNewIsAskedAbout() {
        let work = offset(22_000), river = offset(-45_000)
        let e = DayEvidence(home: home, stops: [river], longStops: [river], routinePlaces: [work], usualReachMetres: 22_000)
        #expect(DayWorthiness.verdict(e) == .ask("spent a while 45 km from home", at: river))
        // Nearer than a usual day goes: an errand.
        var near = e
        near.stops = [offset(-25_000)]; near.longStops = near.stops
        #expect(DayWorthiness.verdict(near) == .none)
    }

    @Test func aPlaceTheUserSaidIsntATripStopsAsking() {
        let cabin = offset(-45_000)
        let e = DayEvidence(home: home, stops: [cabin], longStops: [cabin], routinePlaces: [cabin])
        #expect(DayWorthiness.verdict(e) == .none)
    }

    @Test func farAwayOrANightAwayIsATrip() {
        #expect(DayWorthiness.verdict(DayEvidence(home: home, positions: [home, offset(120_000)])) == .entry("120 km from home"))
        #expect(DayWorthiness.verdict(DayEvidence(home: home, night: offset(30_000))) == .entry("a night away from home"))
        #expect(DayWorthiness.verdict(DayEvidence(home: home, night: offset(100))) == .none)
    }

    @Test func workoutsTripsAndPhotosCount() {
        #expect(DayWorthiness.verdict(DayEvidence(home: home, workouts: [workout(.hiking, minutes: 90)])) == .entry("Hiking workout"))
        #expect(DayWorthiness.verdict(DayEvidence(home: home, workouts: [workout(.hiking, minutes: 10)])) == .none)
        #expect(DayWorthiness.verdict(DayEvidence(inTrip: true)) == .entry("part of a trip"))
        let photos = (0..<5).map { offset(30_000 + Double($0) * 100) as Coordinate? }
        #expect(DayWorthiness.verdict(DayEvidence(home: home, photoLocations: photos)) == .ask("took 5 photos 30 km from home", at: photos[0]))
        #expect(DayWorthiness.verdict(DayEvidence(home: home, photoLocations: [home, home, home, home, home, nil])) == .none)
    }

    @Test func withoutAHomeOnlyTripsAndWorkoutsCount() {
        #expect(DayWorthiness.verdict(DayEvidence(positions: [offset(90_000)])) == .none)
    }

    @Test func usualReachIsTheMedianDay() {
        let work = offset(22_000)
        let days = [[work], [work], [work, offset(3_000)], [offset(1_000)], [work], [offset(60_000)]]
        #expect(abs((HomeEstimate.usualReach(days, home: home) ?? 0) - 22_000) < 100)
        #expect(HomeEstimate.usualReach([[work], [work]], home: home) == nil)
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
