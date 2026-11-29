import Foundation
import SwiftData
import JournalCore

/// A raw location fix. Device-only store: raw tracks never sync.
@Model
public final class LocationSample {
    public var timestamp: Date = Date.distantPast
    public var latitude: Double = 0
    public var longitude: Double = 0
    public var altitude: Double?
    public var horizontalAccuracy: Double = 0
    public var speed: Double?
    /// True while an activity recording was running (dense GPS), false for background fixes.
    public var isActivityRecording: Bool = false

    public init(timestamp: Date, coordinate: Coordinate, altitude: Double?, horizontalAccuracy: Double,
                speed: Double?, isActivityRecording: Bool) {
        self.timestamp = timestamp; latitude = coordinate.latitude; longitude = coordinate.longitude
        self.altitude = altitude; self.horizontalAccuracy = horizontalAccuracy; self.speed = speed
        self.isActivityRecording = isActivityRecording
    }

    public var trackPoint: TrackPoint {
        TrackPoint(time: timestamp, coordinate: Coordinate(latitude: latitude, longitude: longitude),
                   altitude: altitude, horizontalAccuracy: horizontalAccuracy, speed: speed)
    }
}
