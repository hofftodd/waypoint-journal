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
public struct AvalancheOrgProvider: AvalancheProvider {
    public let id = "avalanche-org"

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
        ZoneOutline.pick(features.compactMap(Zone.init), outline: \.outline, containing: c)
    }

    /// The zone's forecast in effect at the middle of the day, the latest issued if there
    /// are several (an update replaces the morning's). None when no forecast covers midday:
    /// one issued that evening is the next day's, and its rating isn't this day's.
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
        return inEffect.max { ($0.start ?? .distantPast) < ($1.start ?? .distantPast) }
    }

    static func forecast(from full: Product, listed: Product, zone: Zone, day: DateInterval) -> AvalancheForecast? {
        // "current" is the day the forecast is for; "tomorrow" is its outlook.
        let ratings = full.danger ?? listed.danger ?? []
        let rating = ratings.first { $0.validDay == "current" }
        let danger = rating.flatMap { AvalancheDanger(upper: $0.upper, middle: $0.middle, lower: $0.lower) }

        let problems = (full.forecastAvalancheProblems ?? [])
            .sorted { ($0.rank ?? .max) < ($1.rank ?? .max) }
            .compactMap(AvalancheProblem.init)
        let bottomLine = (full.bottomLine ?? listed.bottomLine).map(HTMLText.plainText).flatMap { $0.isEmpty ? nil : $0 }
        // A bottom line alone is a general statement, not a forecast for the day.
        guard danger != nil || !problems.isEmpty else { return nil }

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
        let geometry: GeoJSONPolygons?

        enum CodingKeys: String, CodingKey { case id, properties, geometry }
        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decodeIfPresent(Int.self, forKey: .id)
            properties = try c.decodeIfPresent(Properties.self, forKey: .properties)
            // An unreadable outline loses that zone, not the whole map.
            geometry = try? c.decodeIfPresent(GeoJSONPolygons.self, forKey: .geometry)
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
    let outline: ZoneOutline

    init?(_ f: MapLayer.Feature) {
        guard let id = f.id, let p = f.properties, let center = p.centerID,
              let outline = ZoneOutline(f.geometry) else { return nil }
        self.id = id
        name = p.name ?? center
        centerID = center
        centerName = p.center ?? center
        link = p.link
        self.outline = outline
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

    private static func date(_ text: String?) -> Date? { ZoneOutline.date(text) }
}
