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
    /// Indexes into `simplifiedPath` where a new piece starts (a gap in the recording: two
    /// workouts, or the phone off). The map doesn't draw a line across them. Optional so
    /// summaries saved before it still decode.
    public var pathBreaks: [Int]?
    /// A ski tour's climbs and descents in order, when the track has at least one
    /// skin-then-ski lap (`TrackAnalysis.tourLegs`); nil otherwise, and on summaries saved
    /// before it.
    public var tourLegs: [TourLeg]?
    /// For an activity that keeps to its span (`ActivityKind.keepsToItsSpan`): the stretches
    /// of the day this summary covers (`ActivitySpan`), so every device can leave out stops
    /// and photos from the rest of the day. Nil for a whole day.
    public var activitySpans: [DateInterval]?

    /// Skin climbs each followed by a descent on skis.
    public var tourLaps: Int {
        guard let legs = tourLegs else { return 0 }
        return zip(legs, legs.dropFirst()).filter { $0.kind == .skin && $1.kind == .ski }.count
    }
    /// Vertical climbed on skins.
    public var skinVerticalMetres: Double { tourLegs?.filter { $0.kind == .skin }.map(\.verticalMetres).reduce(0, +) ?? 0 }
    /// Time spent climbing on skins, transitions left out.
    public var skinSeconds: Double { tourLegs?.filter { $0.kind == .skin }.map(\.durationSeconds).reduce(0, +) ?? 0 }
    /// Vertical skied down.
    public var tourDescentMetres: Double { tourLegs?.filter { $0.kind == .ski }.map(\.verticalMetres).reduce(0, +) ?? 0 }

    /// The path in drawable pieces.
    public var pathPieces: [[Coordinate]] {
        let starts = [0] + (pathBreaks ?? []).filter { $0 > 0 && $0 < simplifiedPath.count } + [simplifiedPath.count]
        return zip(starts, starts.dropFirst()).map { Array(simplifiedPath[$0..<$1]) }.filter { !$0.isEmpty }
    }

    public init() {}
}

/// One climb or descent of a ski tour, from where moving starts to where it stops, so the
/// transitions at the top and bottom belong to neither.
public struct TourLeg: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// Climbing slower than a lift: skinning or bootpacking.
        case skin
        /// Climbing at lift speed.
        case lift
        /// Descending at ski speed.
        case ski
        /// Descending at walking pace.
        case onFoot
    }

    public var kind: Kind
    public var start: Date
    public var end: Date
    public var startAltitude: Double
    public var endAltitude: Double
    public var distanceMetres: Double
    /// Fastest 10 s of the leg.
    public var maxSpeedMPS: Double

    public init(kind: Kind, start: Date, end: Date, startAltitude: Double, endAltitude: Double,
                distanceMetres: Double, maxSpeedMPS: Double) {
        self.kind = kind; self.start = start; self.end = end
        self.startAltitude = startAltitude; self.endAltitude = endAltitude
        self.distanceMetres = distanceMetres; self.maxSpeedMPS = maxSpeedMPS
    }

    public var verticalMetres: Double { abs(endAltitude - startAltitude) }
    public var durationSeconds: Double { end.timeIntervalSince(start) }
    /// Vertical metres an hour.
    public var verticalRatePerHour: Double { durationSeconds > 0 ? verticalMetres / durationSeconds * 3600 : 0 }
}
