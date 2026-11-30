import Foundation
import SwiftData
import JournalCore

/// A stop during the day (from CLVisit or a cluster of track points).
@Model
public final class PlaceVisit {
    public var id: UUID = UUID()
    public var name: String?
    /// MapKit `MKPointOfInterestCategory` raw value, e.g. "MKPOICategorySkiing".
    public var poiCategory: String?
    public var locality: String?
    public var latitude: Double = 0
    public var longitude: Double = 0
    public var arrival: Date?
    public var departure: Date?
    public var day: JournalDay?

    public init(coordinate: Coordinate, arrival: Date?, departure: Date?) {
        latitude = coordinate.latitude; longitude = coordinate.longitude
        self.arrival = arrival; self.departure = departure
    }

    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    /// The name once looked up, coordinates until then (offline).
    public var displayName: String { name ?? coordinate.formatted }
    /// Entered by the user (JournalDay.setLocationByUser) rather than recorded: no times.
    public var isEnteredByUser: Bool { arrival == nil && departure == nil }
    public var duration: TimeInterval? {
        guard let arrival, let departure else { return nil }
        return departure.timeIntervalSince(arrival)
    }
}
