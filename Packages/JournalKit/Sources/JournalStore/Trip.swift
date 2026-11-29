import Foundation
import SwiftData

/// A named group of days, e.g. "New Zealand 2026". Days can also have no trip.
@Model
public final class Trip {
    public var id: UUID = UUID()
    public var name: String = ""
    public var startDate: Date?
    public var endDate: Date?
    public var createdAt: Date = Date.now
    @Relationship(deleteRule: .nullify, inverse: \JournalDay.trip) public var days: [JournalDay]? = []

    public init(name: String, startDate: Date? = nil, endDate: Date? = nil) {
        self.name = name; self.startDate = startDate; self.endDate = endDate
    }

    public var sortedDays: [JournalDay] { (days ?? []).sorted { $0.date > $1.date } }
}
