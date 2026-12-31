import Foundation
import SwiftData
import JournalCore

/// Puts entries made in the wrong time zone back where they happened (docs/plan.md, Which
/// days get an entry → Time zones). Build 118 made a month of Oregon days on Auckland time
/// once the phone reached New Zealand: each labelled a day late, three of them second copies
/// of entries already there. Each entry is re-dated into the zone that fits where it was
/// (its own place, or the nearest entry in time that has one); copies then share a date and
/// `DayDuplicates.merge` folds them in. The choice depends only on synced data, so every
/// device makes the same one.
@MainActor
public enum TimeZoneRepair {
    /// Re-dates entries that are in the wrong zone and returns them. The caller merges
    /// duplicates and redoes their drafts and lookups, which were for the wrong hours.
    @discardableResult
    public static func run(in context: ModelContext) -> [JournalDay] {
        let days = (try? context.fetch(FetchDescriptor<JournalDay>())) ?? []
        let candidates = Set(days.map(\.timeZoneID)).sorted().compactMap(TimeZone.init(identifier:))
        guard candidates.count > 1 else { return [] }
        let placed = days.compactMap { day in day.coordinate.map { (time: moment(of: day), coordinate: $0) } }
        var moved: [JournalDay] = []
        for day in days {
            let time = moment(of: day)
            let place = day.coordinate
                ?? placed.min { abs($0.time.timeIntervalSince(time)) < abs($1.time.timeIntervalSince(time)) }?.coordinate
            guard let place,
                  let zone = TimeZoneGuess.choose(longitude: place.longitude, at: time, candidates: candidates),
                  TimeZoneGuess.differ(zone, day.timeZone, at: time) else { continue }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = zone
            day.timeZoneID = zone.identifier
            day.date = calendar.startOfDay(for: time)
            moved.append(day)
        }
        if !moved.isEmpty { try? context.save() }
        return moved
    }

    /// When the day's activity happened: its track's start, else its middle stop (the first
    /// can be last night's, begun the evening before), else noon in the zone it has. Its own
    /// date in the zone it belongs to follows from this.
    static func moment(of day: JournalDay) -> Date {
        if let start = day.trackSummary?.start { return start }
        let arrivals = day.sortedVisits.compactMap(\.arrival).sorted()
        if !arrivals.isEmpty { return arrivals[arrivals.count / 2] }
        return day.interval.start.addingTimeInterval(day.interval.duration / 2)
    }
}
