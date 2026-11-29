import Foundation

/// One location fix, as JournalCore sees it.
public struct TrackPoint: Codable, Hashable, Sendable {
    public var time: Date
    public var coordinate: Coordinate
    /// Metres above sea level, nil when unknown.
    public var altitude: Double?
    public var horizontalAccuracy: Double
    /// m/s from the device, nil or negative when unknown.
    public var speed: Double?

    public init(time: Date, coordinate: Coordinate, altitude: Double? = nil, horizontalAccuracy: Double = 10, speed: Double? = nil) {
        self.time = time; self.coordinate = coordinate; self.altitude = altitude
        self.horizontalAccuracy = horizontalAccuracy; self.speed = speed
    }
}

/// A day's track reduced to the numbers fields need. Stored on the day; the raw track isn't synced.
public struct TrackSummary: Codable, Hashable, Sendable {
    public var distanceMetres: Double = 0
    public var elevationGainMetres: Double = 0
    public var elevationLossMetres: Double = 0
    public var highPointMetres: Double?
    public var lowPointMetres: Double?
    public var movingTimeSeconds: Double = 0
    public var maxSpeedMPS: Double = 0
    /// distance / moving time; 0 when there was no movement.
    public var averageMovingSpeedMPS: Double = 0
    /// Ski runs: descents of at least 50 m vertical that follow a lift-speed ascent.
    public var skiRuns: Int = 0
    /// Sum of the vertical of those runs.
    public var skiVerticalMetres: Double = 0
    public var start: Date?
    public var end: Date?
    /// Up to 200 points along the track, for the map.
    public var simplifiedPath: [Coordinate] = []

    public init() {}
}
