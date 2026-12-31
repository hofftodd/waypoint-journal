import Foundation
import Testing
@testable import JournalCore

struct DayTravelTests {
    private let carPark = Coordinate(latitude: -46.1469, longitude: 167.4724)
    private let tuatapere = Coordinate(latitude: -46.1377, longitude: 167.6895)
    private let house = Coordinate(latitude: -45.0602, longitude: 168.5490)

    /// A time on 2026-12-31, in UTC for simplicity.
    private func t(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: hour, minute: minute))!
    }

    private func stop(_ c: Coordinate, _ from: Date, _ to: Date?, _ place: String?) -> DayTravel.Stop {
        DayTravel.Stop(coordinate: c, arrival: from, departure: to, place: place)
    }

    /// The Hump Ridge's last day: walk out to the car park, a stop in Tuatapere (recorded twice,
    /// once still open), then the drive to a house near Queenstown.
    private var humpRidgeLastDay: [DayTravel.Stop] {
        [stop(Coordinate(latitude: -46.1902, longitude: 167.3505), t(9, 57), t(10, 14), "Fiordland National Park"),
         stop(carPark, t(13, 54), t(14, 56), "Tuatapere"),
         stop(tuatapere, t(15, 28), t(15, 48), "Tuatapere"),
         stop(tuatapere, t(15, 49), t(15, 56), "Tuatapere"),
         stop(tuatapere, t(15, 49), nil, "Tuatapere"),
         stop(house, t(18, 46), nil, "Queenstown")]
    }
    private var walk: [DateInterval] { [DateInterval(start: t(9, 30), end: t(14, 40))] }

    @Test func theDriveAfterTheWalkIsNamed() {
        // 14:56 to 18:46 less 27 min in Tuatapere: 3 h 23 min, about 3.5 h; 147 km in a line.
        #expect(DayTravel.after(spans: walk, stops: humpRidgeLastDay) == "Drove about 3.5 h to Queenstown, 147 km away")
        #expect(DayTravel.after(spans: walk, stops: humpRidgeLastDay, system: .us) == "Drove about 3.5 h to Queenstown, 91 mi away")
    }

    @Test func theNightNamesWhereTheDriveEnded() {
        let night = (name: "Jed's House", coordinate: Coordinate(latitude: -45.0603, longitude: 168.5493))
        #expect(DayTravel.after(spans: walk, stops: humpRidgeLastDay, night: night) == "Drove about 3.5 h to Jed's House, 147 km away")
        // A night somewhere else doesn't name this stop.
        let elsewhere = (name: "Okaka Lodge", coordinate: Coordinate(latitude: -46.159, longitude: 167.310))
        #expect(DayTravel.after(spans: walk, stops: humpRidgeLastDay, night: elsewhere)?.contains("Queenstown") == true)
    }

    @Test func nothingWhenTheDayEndsNearTheActivity() {
        // Back to Tuatapere, 17 km: the drive from the trailhead's town isn't worth a line.
        let short = Array(humpRidgeLastDay.dropLast())
        #expect(DayTravel.after(spans: walk, stops: short) == nil)
        // No spans: the whole day was the activity.
        #expect(DayTravel.after(spans: nil, stops: humpRidgeLastDay) == nil)
        // Nothing after the walk.
        #expect(DayTravel.after(spans: walk, stops: Array(humpRidgeLastDay.prefix(2))) == nil)
    }

    @Test func tooFastForARoadIsTravel() {
        // 1,000 km in two hours: a flight, not a drive.
        let far = Coordinate(latitude: -36.85, longitude: 174.76)
        let stops = [stop(carPark, t(13, 54), t(14, 56), nil), stop(far, t(17), nil, "Auckland")]
        #expect(DayTravel.after(spans: walk, stops: stops)?.hasPrefix("Travelled about 2 h to Auckland") == true)
    }
}
