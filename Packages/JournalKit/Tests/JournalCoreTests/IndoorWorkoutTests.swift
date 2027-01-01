import Foundation
import Testing
@testable import JournalCore

/// The trainer rides of Nov 19, Nov 30 and Dec 1: build 118, with no home yet in New
/// Zealand, made each an entry, and Dec 1's summary had them riding through flurries.
struct IndoorWorkoutTests {
    let start = Date(timeIntervalSinceReferenceDate: 817_800_000)

    func ride(route: Bool, indoor: Bool? = nil, distance: Double? = nil) -> WorkoutSignal {
        WorkoutSignal(kind: .biking, name: "Cycling", start: start, end: start.addingTimeInterval(48 * 60),
                      distanceMetres: distance, activeEnergyKcal: 513, averageHeartRate: 164,
                      hasRoute: route, isIndoor: indoor)
    }

    @Test func indoorsIsHealthsFlagElseNoRouteAndNoDistance() {
        #expect(ride(route: false).wasIndoors)
        #expect(ride(route: false, indoor: true, distance: 20_000).wasIndoors)       // Zwift keeps a distance
        #expect(!ride(route: false, distance: 20_000).wasIndoors)                    // an app that keeps no route
        #expect(!ride(route: true).wasIndoors)
        #expect(!ride(route: true, indoor: false).wasIndoors)
    }

    @Test func totalsAreIndoorsOnlyWhenEveryWorkoutWas() throws {
        #expect(try #require(WorkoutTotals([ride(route: false)], kind: .biking)).indoors)
        #expect(try #require(WorkoutTotals([ride(route: false), ride(route: true)], kind: .biking)).indoors == false)
    }

    @Test func anIndoorRideNeverMakesADayEvenWithoutAHome() {
        let evidence = DayEvidence(home: nil, workouts: [ride(route: false)])
        #expect(DayWorthiness.verdict(evidence) == .none)
        let outdoor = DayEvidence(home: nil, workouts: [ride(route: true, distance: 20_000)])
        #expect(DayWorthiness.verdict(outdoor) == .entry("Cycling workout"))
    }

    @Test func theWriterIsToldAndGetsNoWeather() {
        let facts = DayFacts(date: start, activity: .biking, weather: nil, fieldLines: ["Indoor: yes", "Moving time: 0.8 h"])
        #expect(facts.promptText.contains("Indoor: yes"))
        #expect(!facts.promptText.contains("Weather"))
        #expect(DayWriter.instructions.contains("\"Indoor: yes\""))
    }
}
