import Foundation
import SwiftData
import JournalCore

/// A trip: a named span that holds days and, optionally, sub-trips (docs/plan.md,
/// Organisation). "New Zealand 2026" holds a 3-day bike trip, a 3-day backpacking trip and
/// a 1-day fishing trip, plus loose days. Nesting has no fixed depth.
@Model
public final class Trip {
    public var id: UUID = UUID()
    public var name: String = ""
    public var startDate: Date?
    public var endDate: Date?
    /// What the trip mostly is (a bike trip, a backpacking trip); nil for a general trip.
    /// New days inside it start with this activity instead of `.home`.
    public var activityRaw: String?
    /// Old rich text and the Markdown entry, as in `JournalDay` (`entryMarkdown`).
    public var entryData: Data?
    public var entryPlainText: String = ""
    /// Model-written overview of the trip.
    public var summary: String = ""
    public var order: Int = 0
    public var createdAt: Date = Date.now
    public var updatedAt: Date = Date.now

    public var parent: Trip?
    /// Optional hero image for the trip; any photo, from its days or the library.
    public var featuredPhoto: JournalPhoto?
    @Relationship(deleteRule: .cascade, inverse: \Trip.parent) public var children: [Trip]? = []
    @Relationship(deleteRule: .nullify, inverse: \JournalDay.trip) public var days: [JournalDay]? = []

    public init(name: String, startDate: Date? = nil, endDate: Date? = nil, activity: ActivityKind? = nil, parent: Trip? = nil) {
        self.name = name; self.startDate = startDate; self.endDate = endDate
        self.activityRaw = activity?.rawValue; self.parent = parent
    }

    public var activity: ActivityKind? {
        get { activityRaw.flatMap(ActivityKind.init(rawValue:)) }
        set { activityRaw = newValue?.rawValue; updatedAt = .now }
    }

    /// The user's writing about the whole trip, Markdown.
    public var entryMarkdown: String {
        get { entryPlainText }
        set {
            entryPlainText = newValue
            entryData = nil
            updatedAt = .now
        }
    }

    /// Sub-trips in date order (then manual order).
    public var sortedChildren: [Trip] {
        (children ?? []).sorted { ($0.startDate ?? .distantFuture, $0.order) < ($1.startDate ?? .distantFuture, $1.order) }
    }

    /// This trip's own days, oldest first (not including sub-trips').
    public var ownDays: [JournalDay] { (days ?? []).sorted { $0.date < $1.date } }

    /// Every day in this trip and all its sub-trips, oldest first.
    public var allDays: [JournalDay] {
        (ownDays + (children ?? []).flatMap(\.allDays)).sorted { $0.date < $1.date }
    }

    /// Newest first, for lists.
    public var sortedDays: [JournalDay] { allDays.reversed() }

    /// Dates as set, or else the span of its days.
    public var span: DateInterval? {
        let dates = allDays.map(\.date)
        guard let start = startDate ?? dates.min(), let end = endDate ?? dates.max() else { return nil }
        return DateInterval(start: start, end: max(start, end))
    }

    /// Outermost trip first: ["New Zealand 2026", "Heaphy Track"].
    public var path: [Trip] { (parent?.path ?? []) + [self] }

    /// True if this trip or any ancestor is `other` (used to forbid moving a trip into itself).
    public func isDescendant(of other: Trip) -> Bool {
        var current = parent
        while let trip = current {
            if trip.id == other.id { return true }
            current = trip.parent
        }
        return false
    }

    /// The deepest trip in this tree whose dates cover `date`, for filing a new day.
    public func innermost(containing date: Date) -> Trip? {
        guard covers(date) else { return nil }
        for child in sortedChildren {
            if let inner = child.innermost(containing: date) { return inner }
        }
        return self
    }

    /// Dates are inclusive whole days; a trip with no dates covers nothing.
    public func covers(_ date: Date) -> Bool {
        guard let startDate, let endDate else { return false }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        return day >= calendar.startOfDay(for: startDate) && day <= calendar.startOfDay(for: endDate)
    }
}

public extension JournalDay {
    /// Files the day into the deepest dated trip covering it, among `roots` (top-level trips),
    /// and starts it with that trip's activity if the activity hasn't been chosen yet.
    func fileIntoTrip(from roots: [Trip]) {
        guard trip == nil else { return }
        for root in roots {
            if let target = root.innermost(containing: date) {
                trip = target
                if activitySource == nil, let kind = target.path.reversed().compactMap(\.activity).first {
                    suggestActivity(kind, source: .rules, reason: "Part of \(target.name)")
                }
                return
            }
        }
    }
}

public extension Trip {
    /// Files days into the trips whose dates cover them, after a trip is made or its dates
    /// change. A loose day goes into the innermost covering trip; a day already in a trip
    /// moves down into a covering sub-trip of it. Days are never taken out of a trip, so a
    /// day the user moved by hand stays put. Returns how many days moved.
    @discardableResult
    static func fileDays(in context: ModelContext) -> Int {
        let roots = (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.parent == nil }))) ?? []
        let days = (try? context.fetch(FetchDescriptor<JournalDay>())) ?? []
        var moved = 0
        for day in days {
            guard let target = roots.lazy.compactMap({ $0.innermost(containing: day.date) }).first,
                  target.id != day.trip?.id else { continue }
            if let current = day.trip, !target.isDescendant(of: current) { continue }
            day.trip = target
            if let kind = target.path.reversed().compactMap(\.activity).first {
                day.suggestActivity(kind, source: .rules, reason: "Part of \(target.name)")
            }
            moved += 1
        }
        return moved
    }

    /// The first date in the trip with no entry yet, for "Add day"; the day after the last
    /// entry once every date has one. Nil for a trip with no dates.
    var nextOpenDate: Date? {
        guard let startDate else { return nil }
        let calendar = Calendar.current
        let taken = Set(allDays.map { calendar.startOfDay(for: $0.date) })
        var date = calendar.startOfDay(for: startDate)
        let last = calendar.startOfDay(for: max(endDate ?? startDate, startDate))
        while date <= last {
            if !taken.contains(date) { return date }
            date = calendar.date(byAdding: .day, value: 1, to: date)!
        }
        return date
    }
}

public extension Trip {
    /// Days the trip spans by its dates, both ends included (3–8 Dec is 6); nil without dates.
    var plannedDayCount: Int? {
        guard let startDate, let endDate else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: startDate),
                                           to: calendar.startOfDay(for: endDate)).day ?? 0
        return max(days, 0) + 1
    }

    /// "3–8 Dec · 6 days · 2 written": dates and length from the plan, then the entries so far.
    var spanDescription: String {
        var parts: [String] = []
        if let startDate, let endDate {
            parts.append((startDate..<max(endDate, startDate.addingTimeInterval(1)))
                .formatted(.interval.day().month(.abbreviated)))
        }
        let planned = plannedDayCount ?? allDays.count
        parts.append(planned == 1 ? "1 day" : "\(planned) days")
        let written = allDays.count
        if written > 0, written != planned { parts.append("\(written) written") }
        return parts.joined(separator: " · ")
    }
}
