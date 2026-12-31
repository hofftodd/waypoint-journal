import Foundation

/// A day's calendar date, "2026-11-29", read in the time zone the day happened in. Two
/// entries are the same day when their keys match, wherever the device is now: an Oregon
/// day starts at 08:00 UTC and an Auckland one at 11:00 the day before, so comparing their
/// midnights in the device's current time zone made a second entry for every Oregon day
/// once the phone reached New Zealand.
public enum DayKey {
    public static func of(_ date: Date, in timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Converts a date remembered the old way (its midnight's timestamp, read in the device's
    /// time zone of the time) to a key. Best read in the time zone of now; west to east, an
    /// older midnight still lands on its own date.
    public static func fromStoredMidnight(_ seconds: Double, in timeZone: TimeZone = .current) -> String {
        of(Date(timeIntervalSinceReferenceDate: seconds), in: timeZone)
    }
}

/// A device-only set of dates in `UserDefaults`, by `DayKey`, pruned to the last `keepDays`.
/// Reads a set stored the old way (midnight timestamps) under `legacyKey` once and converts it.
public struct DayKeySet: Sendable {
    public let key: String
    public let legacyKey: String?
    public let keepDays: Int

    public init(key: String, legacyKey: String? = nil, keepDays: Int) {
        self.key = key; self.legacyKey = legacyKey; self.keepDays = keepDays
    }

    /// Nil when nothing was ever stored, under either key.
    public func load(_ defaults: UserDefaults = .standard) -> Set<String>? {
        if let keys = defaults.array(forKey: key) as? [String] { return Set(keys) }
        if let legacyKey, let old = defaults.array(forKey: legacyKey) as? [Double] {
            return Set(old.map { DayKey.fromStoredMidnight($0) })
        }
        return nil
    }

    public func save(_ keys: Set<String>, _ defaults: UserDefaults = .standard, now: Date = .now) {
        let cutoff = DayKey.of(now.addingTimeInterval(-Double(keepDays) * 86_400))
        defaults.set(keys.filter { $0 >= cutoff }.sorted(), forKey: key)
        if let legacyKey { defaults.removeObject(forKey: legacyKey) }
    }

    public func contains(_ date: Date, _ defaults: UserDefaults = .standard) -> Bool {
        load(defaults)?.contains(DayKey.of(date)) ?? false
    }

    public func insert(_ date: Date, _ defaults: UserDefaults = .standard) {
        var keys = load(defaults) ?? []
        keys.insert(DayKey.of(date))
        save(keys, defaults)
    }

    public func remove(_ date: Date, _ defaults: UserDefaults = .standard) {
        var keys = load(defaults) ?? []
        keys.remove(DayKey.of(date))
        save(keys, defaults)
    }
}
