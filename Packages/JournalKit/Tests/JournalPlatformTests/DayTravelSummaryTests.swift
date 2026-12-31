import Foundation
import SwiftData
import Testing
import JournalCore
import JournalStore

/// The Hump Ridge's last day as the store has it: a hike, so no saved spans, whose track ends
/// at the car park; then a drive to the night at Jed's House. The writer is told about the drive.
@MainActor
struct DayTravelSummaryTests {
    let container: ModelContainer
    let day: JournalDay
    let auckland = TimeZone(identifier: "Pacific/Auckland")!

    func t(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = auckland
        return calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: hour, minute: minute))!
    }

    init() throws {
        container = try JournalStore.makeContainer(inMemory: true)
        day = JournalDay(date: Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 12))!)
        container.mainContext.insert(day)
        day.chooseActivity(.hiking)
        var track = TrackSummary()
        track.start = t(8, 32); track.end = t(14, 13); track.distanceMetres = 20_000
        day.trackSummary = track
        let stops: [(Double, Double, Date, Date?, String)] = [
            (-46.1902, 167.3505, t(9, 57), t(10, 14), "Fiordland National Park"),
            (-46.1469, 167.4724, t(13, 54), t(14, 56), "Tuatapere"),
            (-46.1377, 167.6895, t(15, 28), t(15, 48), "Tuatapere"),
            (-45.0602, 168.5490, t(18, 46), nil, "Queenstown"),
        ]
        for (lat, lon, arrival, departure, city) in stops {
            let visit = PlaceVisit(coordinate: Coordinate(latitude: lat, longitude: lon), arrival: arrival, departure: departure)
            visit.locality = city
            container.mainContext.insert(visit)
            visit.day = day
        }
    }

    @Test func theDriveReachesTheWriter() {
        #expect(day.travelAfter() == "Drove about 3.5 h to Queenstown, 147 km away")
        day.setOvernightByUser(Waypoint(kind: .lodging, name: "Jed's House",
                                        coordinate: Coordinate(latitude: -45.0603, longitude: 168.5493)))
        let travel = day.travelAfter()
        #expect(travel == "Drove about 3.5 h to Jed's House, 147 km away")
        let facts = DayFacts(date: day.date, activity: .hiking, night: "Stayed at Jed's House", travel: travel)
        #expect(facts.promptText.contains("After the activity: Drove about 3.5 h to Jed's House"))
        // The summary runs again once for the drive: it's part of what the summary is based on.
        #expect(day.runBasis("summary").contains("Drove about"))
        // And the writer's version, so a new writer rewrites summaries once.
        #expect(day.runBasis("summary").contains(" · w\(DayWriter.basisVersion)"))
    }
}
