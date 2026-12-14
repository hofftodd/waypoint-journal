import Foundation

/// Where a day's avalanche forecast comes from. Each provider finds the forecast zone that
/// holds the day's point, so the center follows the tour wherever it is.
public protocol AvalancheProvider: Sendable {
    var id: String { get }
    /// Cheap bounding-box test, no network.
    func covers(_ c: Coordinate) -> Bool
    /// The forecast in effect during `day` for the zone at `c`, nil when there's none.
    func forecast(at c: Coordinate, day: DateInterval) async throws -> AvalancheForecast?
}

/// The avalanche providers in order: the first that covers the point and has a forecast wins.
/// The US and Canada meet along the border (Waterton and Glacier), so both can be asked.
public struct AvalancheForecasts: Sendable {
    public var providers: [any AvalancheProvider]
    public init(providers: [any AvalancheProvider]) { self.providers = providers }

    public static func standard(http: any HTTPClient) -> AvalancheForecasts {
        AvalancheForecasts(providers: [AvalancheOrgProvider(http: http), AvalancheCanadaProvider(http: http)])
    }

    public func forecast(at c: Coordinate, day: DateInterval) async throws -> AvalancheForecast? {
        for provider in providers where provider.covers(c) {
            if let forecast = try await provider.forecast(at: c, day: day) { return forecast }
        }
        return nil
    }
}

// MARK: - The forecast, as stored on a day

/// A day's avalanche forecast, as its center issued it. Stored in `ConditionsSnapshot`.
public struct AvalancheForecast: Codable, Hashable, Sendable {
    public var centerID: String            // "COAA" (avalanche.org's id for COAC), "avalanche-canada"
    public var centerName: String          // "Central Oregon Avalanche Center", "Parks Canada"
    public var zoneName: String            // "Central Cascades", "Waterton"
    public var danger: AvalancheDanger?
    public var problems: [AvalancheProblem]
    /// The forecast's summary in plain text.
    public var bottomLine: String?
    public var publishedAt: Date?
    public var expiresAt: Date?
    /// The zone's forecast page.
    public var url: URL?
    public var source: DataSource

    public init(centerID: String, centerName: String, zoneName: String, danger: AvalancheDanger?,
                problems: [AvalancheProblem], bottomLine: String?, publishedAt: Date?, expiresAt: Date?,
                url: URL?, source: DataSource) {
        self.centerID = centerID; self.centerName = centerName; self.zoneName = zoneName
        self.danger = danger; self.problems = problems; self.bottomLine = bottomLine
        self.publishedAt = publishedAt; self.expiresAt = expiresAt; self.url = url; self.source = source
    }

    /// The problems in a line for the journal: "Wind slab (likely, size 1–2) on NW–SE aspects,
    /// above and near treeline". Nil when the forecast lists none.
    public var problemsText: String? {
        problems.isEmpty ? nil : problems.map(\.text).joined(separator: "; ")
    }
}

/// The North American danger scale, by elevation band (above, near and below treeline,
/// which the API calls upper, middle and lower).
public struct AvalancheDanger: Codable, Hashable, Sendable {
    public var upper: Int?
    public var middle: Int?
    public var lower: Int?

    /// Nil when no band has a rating (the API's 0 or -1 for "no rating").
    public init?(upper: Int?, middle: Int?, lower: Int?) {
        func rated(_ level: Int?) -> Int? { level.flatMap { (1...5).contains($0) ? $0 : nil } }
        self.upper = rated(upper); self.middle = rated(middle); self.lower = rated(lower)
        if self.upper == nil && self.middle == nil && self.lower == nil { return nil }
    }

    public var highest: Int { [upper, middle, lower].compactMap { $0 }.max() ?? 1 }

    public static let names = ["Low", "Moderate", "Considerable", "High", "Extreme"]

    /// "Considerable" for 3.
    public static func name(_ level: Int) -> String { names[min(max(level, 1), 5) - 1] }

    /// "Considerable above treeline, considerable near, low below".
    public var byBand: String {
        let bands: [(String, Int?)] = [("above treeline", upper), ("near treeline", middle), ("below treeline", lower)]
        return bands.compactMap { band, level in level.map { "\(Self.name($0).lowercased()) \(band)" } }
            .joined(separator: ", ")
    }
}

public struct AvalancheProblem: Codable, Hashable, Sendable {
    public var name: String                // "Wind Slab"
    public var likelihood: String?         // "likely"
    public var sizes: [String]             // ["1", "2"], the destructive size range
    /// Compass points in clockwise order from north: "N", "NE", …
    public var aspects: [String]
    /// Elevation bands, highest first: "upper", "middle", "lower" (above, near and below treeline).
    public var elevations: [String]

    public init(name: String, likelihood: String? = nil, sizes: [String] = [], aspects: [String] = [], elevations: [String] = []) {
        self.name = name; self.likelihood = likelihood; self.sizes = sizes
        self.aspects = aspects; self.elevations = elevations
    }

    static let compass = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
    static let compassShort = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    static let bands = ["upper", "middle", "lower"]

    /// From avalanche.org's `location` list: "northwest upper", "north middle", …
    init?(_ p: Product.Problem) {
        guard let name = p.name, !name.isEmpty else { return nil }
        var aspects = Set<Int>(), bands = Set<Int>()
        for place in p.location ?? [] {
            let words = place.lowercased().split(separator: " ").map(String.init)
            if let a = words.first.flatMap(Self.compass.firstIndex(of:)) { aspects.insert(a) }
            if let b = words.last.flatMap(Self.bands.firstIndex(of:)) { bands.insert(b) }
        }
        self.init(name: name, likelihood: p.likelihood.flatMap { $0.isEmpty ? nil : $0 },
                  sizes: p.size ?? [],
                  aspects: aspects.sorted().map { Self.compassShort[$0] },
                  elevations: bands.sorted().map { Self.bands[$0] })
    }

    /// "Wind slab (likely, size 1–2) on NW–SE aspects, above and near treeline".
    public var text: String {
        var detail: [String] = []
        if let likelihood { detail.append(likelihood) }
        if let low = sizes.first, let high = sizes.last {
            detail.append(low == high ? "size \(low)" : "size \(low)–\(high)")
        }
        var line = name.prefix(1).uppercased() + name.dropFirst().lowercased()
        if !detail.isEmpty { line += " (\(detail.joined(separator: ", ")))" }
        let whereText = [aspectText, elevationText].compactMap { $0 }
        if !whereText.isEmpty { line += " on " + whereText.joined(separator: ", ") }
        return line
    }

    /// "all aspects", "NW–SE aspects" for a run going clockwise, else "N, E, W aspects".
    var aspectText: String? {
        let indexes = aspects.compactMap(Self.compassShort.firstIndex(of:)).sorted()
        guard !indexes.isEmpty else { return nil }
        if indexes.count == 8 { return "all aspects" }
        if indexes.count == 1 { return "\(Self.compassShort[indexes[0]]) aspects" }
        // A single clockwise run, possibly through north: it starts after the one gap.
        let present = Set(indexes)
        let starts = indexes.filter { !present.contains(($0 + 7) % 8) }
        if starts.count == 1, let start = starts.first {
            let end = (start + indexes.count - 1) % 8
            return "\(Self.compassShort[start])–\(Self.compassShort[end]) aspects"
        }
        return indexes.map { Self.compassShort[$0] }.joined(separator: ", ") + " aspects"
    }

    /// "all elevations", "above and near treeline", "below treeline".
    var elevationText: String? {
        let words = ["upper": "above", "middle": "near", "lower": "below"]
        let bands = elevations.compactMap { words[$0] }
        switch bands.count {
        case 0: return nil
        case 3: return "all elevations"
        default: return bands.joined(separator: " and ") + " treeline"
        }
    }
}


// MARK: - Zone outlines

/// A GeoJSON Polygon or MultiPolygon, as a list of polygons, each a list of rings of
/// [longitude, latitude]. Anything else decodes as no polygons.
struct GeoJSONPolygons: Decodable {
    let polygons: [[[[Double]]]]

    enum CodingKeys: String, CodingKey { case type, coordinates }
    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decodeIfPresent(String.self, forKey: .type) {
        case "Polygon": polygons = [try c.decode([[[Double]]].self, forKey: .coordinates)]
        case "MultiPolygon": polygons = try c.decode([[[[Double]]]].self, forKey: .coordinates)
        default: polygons = []
        }
    }
}

/// A forecast zone's outline: whether a point is inside, and how far outside it is.
struct ZoneOutline: Sendable {
    /// Each polygon's rings as (longitude, latitude); the first ring is the outline, the rest holes.
    let polygons: [[[Point]]]
    struct Point: Sendable { let x: Double; let y: Double }

    /// Nil for a geometry with no polygons.
    init?(_ geometry: GeoJSONPolygons?) {
        guard let geometry else { return nil }
        polygons = geometry.polygons.map { rings in
            rings.map { ring in ring.compactMap { $0.count >= 2 ? Point(x: $0[0], y: $0[1]) : nil } }
        }
        if polygons.isEmpty { return nil }
    }

    func contains(_ c: Coordinate) -> Bool {
        polygons.contains { rings in
            guard let outline = rings.first, Self.ring(outline, contains: c) else { return false }
            return !rings.dropFirst().contains { Self.ring($0, contains: c) }
        }
    }

    /// Even-odd ray casting.
    private static func ring(_ ring: [Point], contains c: Coordinate) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in ring.indices {
            let a = ring[i], b = ring[j]
            if (a.y > c.latitude) != (b.y > c.latitude),
               c.longitude < (b.x - a.x) * (c.latitude - a.y) / (b.y - a.y) + a.x {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    /// Metres to the nearest edge of the outlines, on a local flat projection (fine at a
    /// few kilometres).
    func distance(to c: Coordinate) -> Double {
        let metresPerDegree = 111_320.0
        let kx = cos(c.latitude * .pi / 180) * metresPerDegree
        var best = Double.infinity
        for rings in polygons {
            guard let outline = rings.first, outline.count >= 2 else { continue }
            for i in 1..<outline.count {
                let ax = (outline[i - 1].x - c.longitude) * kx, ay = (outline[i - 1].y - c.latitude) * metresPerDegree
                let bx = (outline[i].x - c.longitude) * kx, by = (outline[i].y - c.latitude) * metresPerDegree
                let dx = bx - ax, dy = by - ay
                let length = dx * dx + dy * dy
                let t = length == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / length))
                best = min(best, hypot(ax + t * dx, ay + t * dy))
            }
        }
        return best
    }

    /// How far outside an outline a day may be and still get that zone's forecast: a
    /// trailhead or a summit just past the line.
    static let edgeToleranceMetres = 3_000.0

    /// The item whose outline holds `c`; failing that, the nearest within the edge tolerance.
    static func pick<T>(_ items: [T], outline: (T) -> ZoneOutline, containing c: Coordinate) -> T? {
        if let inside = items.first(where: { outline($0).contains(c) }) { return inside }
        return items
            .map { ($0, outline($0).distance(to: c)) }
            .filter { $0.1 <= edgeToleranceMetres }
            .min { $0.1 < $1.1 }?.0
    }

    /// "2026-01-04T03:30:00+00:00", with or without fractional seconds.
    static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) { return date }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }
}
