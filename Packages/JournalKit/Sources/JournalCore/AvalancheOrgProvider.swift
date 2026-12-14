import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The day's avalanche forecast from the US avalanche centers, through the National
/// Avalanche Center's public API at api.avalanche.org (no key). Every US center publishes
/// there, the Central Oregon Avalanche Center among them, so the forecast comes from the
/// center whose zone the day is in, wherever that is.
///
/// Three requests:
/// 1. `products/map-layer`: every center's forecast zones as GeoJSON. The day's point picks
///    the zone (and so the center).
/// 2. `products?avalanche_center_id=…&date_start=…&date_end=…`: the center's products
///    published in a date range, past ones included, with each forecast's danger ratings
///    and bottom line. The range is by publish time, in UTC dates, end exclusive.
/// 3. `product/{id}`: the chosen forecast in full, for its avalanche problems.
public struct AvalancheOrgProvider: Sendable {
    public let id = "avalanche-org"

    /// How far outside a zone's outline a day may be and still get that zone's forecast:
    /// a trailhead or a summit just past the line.
    static let edgeToleranceMetres = 3_000.0

    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://api.avalanche.org/v2/public")!) {
        self.http = http
        self.baseURL = baseURL
    }

    /// The API serves US centers only.
    public func covers(_ c: Coordinate) -> Bool {
        GeoBox.contiguousUS.contains(c) || GeoBox.alaska.contains(c)
    }

    /// The forecast that was in effect during `day` for the zone at `c`, nil when no zone
    /// is there or the center issued no rated forecast that day (out of season, a mid-week
    /// day the center doesn't forecast).
    public func forecast(at c: Coordinate, day: DateInterval) async throws -> AvalancheForecast? {
        guard covers(c) else { return nil }
        let zones = try JSONDecoder().decode(MapLayer.self, from: try await http.data(from: apiURL("products/map-layer"))).features ?? []
        guard let zone = Self.zone(containing: c, in: zones) else { return nil }

        // A day's forecast usually goes out the evening before, so look a day back; and a
        // day ahead, because the range is in UTC dates and its end is exclusive.
        let listing = try await http.data(from: apiURL("products", query: [
            URLQueryItem(name: "avalanche_center_id", value: zone.centerID),
            URLQueryItem(name: "date_start", value: Self.stamp(day.start.addingTimeInterval(-86_400))),
            URLQueryItem(name: "date_end", value: Self.stamp(day.end.addingTimeInterval(86_400))),
        ]))
        let products = try Self.decoder.decode([Product].self, from: listing)
        guard let chosen = Self.choose(products, zoneID: zone.id, day: day) else { return nil }

        let full = try Self.decoder.decode(Product.self, from: try await http.data(from: apiURL("product/\(chosen.id)")))
        return Self.forecast(from: full, listed: chosen, zone: zone, day: day)
    }

    // MARK: - Choosing

    /// The zone whose outline holds `c`; failing that, the nearest within the edge tolerance.
    static func zone(containing c: Coordinate, in features: [MapLayer.Feature]) -> Zone? {
        let zones = features.compactMap(Zone.init)
        if let inside = zones.first(where: { $0.contains(c) }) { return inside }
        return zones
            .map { ($0, $0.distance(to: c)) }
            .filter { $0.1 <= edgeToleranceMetres }
            .min { $0.1 < $1.1 }?.0
    }

    /// The zone's forecast in effect at the middle of the day, the latest issued if there
    /// are several (an update replaces the morning's); else one issued during the day.
    static func choose(_ products: [Product], zoneID: Int, day: DateInterval) -> Product? {
        let forecasts = products.filter {
            $0.productType == "forecast" && ($0.status ?? "published") == "published"
                && ($0.forecastZone ?? []).contains { $0.id == zoneID }
        }
        let middle = day.start.addingTimeInterval(day.duration / 2)
        let inEffect = forecasts.filter { p in
            guard let start = p.start else { return false }
            return start <= middle && middle < (p.end ?? start.addingTimeInterval(86_400))
        }
        if let latest = inEffect.max(by: { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }) { return latest }
        return forecasts
            .filter { p in p.start.map { day.start <= $0 && $0 < day.end } ?? false }
            .max { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    static func forecast(from full: Product, listed: Product, zone: Zone, day: DateInterval) -> AvalancheForecast? {
        // "current" is the day the forecast is for; "tomorrow" its outlook, used only when a
        // forecast issued during the day (not the one in effect at midday) is all there is.
        let ratings = full.danger ?? listed.danger ?? []
        let middle = day.start.addingTimeInterval(day.duration / 2)
        let isOutlookDay = (listed.end.map { $0 <= middle } ?? false)
        let rating = ratings.first { $0.validDay == (isOutlookDay ? "tomorrow" : "current") } ?? ratings.first
        let danger = rating.flatMap { AvalancheDanger(upper: $0.upper, middle: $0.middle, lower: $0.lower) }

        let problems = (full.forecastAvalancheProblems ?? [])
            .sorted { ($0.rank ?? .max) < ($1.rank ?? .max) }
            .compactMap(AvalancheProblem.init)
        let bottomLine = (full.bottomLine ?? listed.bottomLine).map(HTMLText.plainText).flatMap { $0.isEmpty ? nil : $0 }
        guard danger != nil || !problems.isEmpty || bottomLine != nil else { return nil }

        let center = full.avalancheCenter?.name ?? zone.centerName
        let zoneURL = (full.forecastZone ?? listed.forecastZone ?? []).first { $0.id == zone.id }?.url ?? zone.link
        return AvalancheForecast(
            centerID: zone.centerID,
            centerName: center,
            zoneName: zone.name,
            danger: danger,
            problems: problems,
            bottomLine: bottomLine,
            publishedAt: full.start ?? listed.start,
            expiresAt: full.end ?? listed.end,
            url: zoneURL.flatMap(URL.init(string:)),
            source: DataSource(providerID: "avalanche-org", stationID: "\(zone.centerID)/\(zone.id)",
                               stationName: zone.name, attribution: center)
        )
    }

    // MARK: - Requests

    private func apiURL(_ path: String, query: [URLQueryItem] = []) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        return components.url!
    }

    /// "2026-01-04" in UTC, the format `date_start` and `date_end` take.
    static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    /// The products' keys are snake case.
    static var decoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return decoder
    }
}

// MARK: - The forecast, as stored on a day

/// A day's avalanche forecast, as its center issued it. Stored in `ConditionsSnapshot`.
public struct AvalancheForecast: Codable, Hashable, Sendable {
    public var centerID: String            // "COAA", the API's id for the Central Oregon Avalanche Center
    public var centerName: String          // "Central Oregon Avalanche Center"
    public var zoneName: String            // "Central Cascades"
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
    /// upper and middle elevations". Nil when the forecast lists none.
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
    /// Elevation bands, highest first: "upper", "middle", "lower".
    public var elevations: [String]

    public init(name: String, likelihood: String? = nil, sizes: [String] = [], aspects: [String] = [], elevations: [String] = []) {
        self.name = name; self.likelihood = likelihood; self.sizes = sizes
        self.aspects = aspects; self.elevations = elevations
    }

    static let compass = ["north", "northeast", "east", "southeast", "south", "southwest", "west", "northwest"]
    static let compassShort = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
    static let bands = ["upper", "middle", "lower"]

    /// From the API's `location` list: "northwest upper", "north middle", …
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

    /// "Wind slab (likely, size 1–2) on NW–SE aspects, upper and middle elevations".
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

    /// "all elevations", "upper and middle elevations".
    var elevationText: String? {
        switch elevations.count {
        case 0: nil
        case 3: "all elevations"
        default: elevations.joined(separator: " and ") + " elevations"
        }
    }
}

// MARK: - API responses

struct MapLayer: Decodable {
    struct Feature: Decodable {
        struct Properties: Decodable {
            let name: String?
            let center: String?
            let centerID: String?
            let link: String?
            enum CodingKeys: String, CodingKey { case name, center, centerID = "center_id", link }
        }
        let id: Int?
        let properties: Properties?
        let geometry: Geometry?

        enum CodingKeys: String, CodingKey { case id, properties, geometry }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(Int.self, forKey: .id)
            properties = try c.decodeIfPresent(Properties.self, forKey: .properties)
            // An unreadable outline loses that zone, not the whole map.
            geometry = try? c.decodeIfPresent(Geometry.self, forKey: .geometry)
        }
    }
    /// Polygon or MultiPolygon, as lists of rings of [longitude, latitude].
    struct Geometry: Decodable {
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
    let features: [Feature]?
}

/// A forecast zone: its outline, and the center that forecasts it.
struct Zone {
    let id: Int
    let name: String
    let centerID: String
    let centerName: String
    let link: String?
    /// Each polygon's rings as (longitude, latitude); the first ring is the outline, the rest holes.
    let polygons: [[[(x: Double, y: Double)]]]

    init?(_ f: MapLayer.Feature) {
        guard let id = f.id, let p = f.properties, let center = p.centerID, let geometry = f.geometry else { return nil }
        self.id = id
        name = p.name ?? center
        centerID = center
        centerName = p.center ?? center
        link = p.link
        polygons = geometry.polygons.map { rings in
            rings.map { ring in ring.compactMap { $0.count >= 2 ? (x: $0[0], y: $0[1]) : nil } }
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
    private static func ring(_ ring: [(x: Double, y: Double)], contains c: Coordinate) -> Bool {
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
}

struct Product: Decodable {
    struct Center: Decodable { let id: String?; let name: String? }
    struct ZoneRef: Decodable { let id: Int?; let name: String?; let url: String? }
    struct Rating: Decodable { let lower: Int?; let middle: Int?; let upper: Int?; let validDay: String? }
    struct Problem: Decodable {
        let name: String?
        let rank: Int?
        let likelihood: String?
        let location: [String]?
        let size: [String]?
    }

    let id: Int
    let productType: String?
    let status: String?
    let startDate: String?
    let endDate: String?
    let publishedTime: String?
    let expiresTime: String?
    let bottomLine: String?
    let avalancheCenter: Center?
    let forecastZone: [ZoneRef]?
    let danger: [Rating]?
    let forecastAvalancheProblems: [Problem]?

    /// When it took effect: its start, or when it went out.
    var start: Date? { Self.date(startDate) ?? Self.date(publishedTime) }
    var end: Date? { Self.date(endDate) ?? Self.date(expiresTime) }

    /// "2026-01-04T03:30:00+00:00".
    private static func date(_ text: String?) -> Date? {
        guard let text else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)
    }
}
