import Foundation

/// Which time zone the user was in at some moment, from where they were (docs/plan.md,
/// Which days get an entry → Time zones). Offline: of the time zones the journal already
/// knows, the one whose clock best fits the longitude, as the sun moves 15° an hour. Oregon
/// (-121°) fits UTC-8 and Fiordland (168°) UTC+13, half a day apart; neighbouring zones a
/// few hours apart are told apart less surely, which is why only a big miss is acted on.
public enum TimeZoneGuess {
    /// A difference smaller than this between two zones is never worth changing a day for.
    public static let minimumShiftHours = 3.0

    /// Of `candidates`, the one whose UTC offset at `time` best fits `longitude`; the first
    /// on a tie. Nil with no candidates.
    public static func choose(longitude: Double, at time: Date, candidates: [TimeZone]) -> TimeZone? {
        let solar = longitude / 15
        func miss(_ zone: TimeZone) -> Double {
            let d = abs(offsetHours(zone, at: time) - solar).truncatingRemainder(dividingBy: 24)
            return min(d, 24 - d)
        }
        return candidates.min { miss($0) < miss($1) }
    }

    /// Whether two zones are far enough apart at `time` that a day in the wrong one is a day
    /// with the wrong date or hours.
    public static func differ(_ a: TimeZone, _ b: TimeZone, at time: Date) -> Bool {
        abs(offsetHours(a, at: time) - offsetHours(b, at: time)) >= minimumShiftHours
    }

    /// Noon on `key`'s date ("2026-11-30") in `timeZone`.
    public static func noon(of key: String, in timeZone: TimeZone) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    private static func offsetHours(_ zone: TimeZone, at time: Date) -> Double {
        Double(zone.secondsFromGMT(for: time)) / 3600
    }
}
