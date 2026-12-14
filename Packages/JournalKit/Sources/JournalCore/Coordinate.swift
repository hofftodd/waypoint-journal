import Foundation

/// A WGS84 position. JournalCore stays free of CoreLocation so it can be tested anywhere.
public struct Coordinate: Codable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in metres (haversine).
    public func distance(to other: Coordinate) -> Double {
        let r = 6_371_000.0
        let φ1 = latitude * .pi / 180, φ2 = other.latitude * .pi / 180
        let dφ = (other.latitude - latitude) * .pi / 180
        let dλ = (other.longitude - longitude) * .pi / 180
        let a = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    /// A box roughly `metres` from this point in each direction:
    /// (minLon, minLat, maxLon, maxLat), the order OGC `bbox` parameters use.
    public func boundingBox(metres: Double) -> (minLon: Double, minLat: Double, maxLon: Double, maxLat: Double) {
        let dLat = metres / 111_320.0
        let dLon = metres / (111_320.0 * max(cos(latitude * .pi / 180), 0.01))
        return (longitude - dLon, latitude - dLat, longitude + dLon, latitude + dLat)
    }

    public var isSouthernHemisphere: Bool { latitude < 0 }

    /// "45.5972° N, 110.5665° W": shown until a place name can be looked up.
    public var formatted: String {
        let lat = String(format: "%.4f° %@", abs(latitude), latitude >= 0 ? "N" : "S")
        let lon = String(format: "%.4f° %@", abs(longitude), longitude >= 0 ? "E" : "W")
        return "\(lat), \(lon)"
    }
}

/// A simple latitude/longitude rectangle for `covers` tests.
public struct GeoBox: Sendable, Hashable {
    public var minLat, maxLat, minLon, maxLon: Double
    public init(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double) {
        self.minLat = minLat; self.maxLat = maxLat; self.minLon = minLon; self.maxLon = maxLon
    }
    public func contains(_ c: Coordinate) -> Bool {
        c.latitude >= minLat && c.latitude <= maxLat && c.longitude >= minLon && c.longitude <= maxLon
    }

    public static let contiguousUS = GeoBox(minLat: 24.4, maxLat: 49.5, minLon: -125.0, maxLon: -66.9)
    public static let alaska = GeoBox(minLat: 51.0, maxLat: 71.5, minLon: -180.0, maxLon: -129.0)
    /// Canada's mainland and islands, loosely: it overlaps the US boxes along the border.
    public static let canada = GeoBox(minLat: 41.6, maxLat: 83.2, minLon: -141.1, maxLon: -52.5)
    public static let newZealand = GeoBox(minLat: -47.5, maxLat: -34.0, minLon: 166.0, maxLon: 178.9)
}
