import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// USGS Water Data, the water provider for the USA: api.waterdata.usgs.gov OGC API v1.
/// `monitoring-locations` finds stations by bbox, `continuous` gives the day's series.
public struct USGSProvider: WaterGaugeProvider {
    public let id = "usgs"

    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://api.waterdata.usgs.gov/ogcapi/v1")!) {
        self.http = http
        self.baseURL = baseURL
    }

    public func covers(_ c: Coordinate) -> Bool {
        GeoBox.contiguousUS.contains(c) || GeoBox.alaska.contains(c)
    }

    /// Gauges within `metres`, nearest first.
    public func nearestGauges(to c: Coordinate, within metres: Double) async throws -> [Gauge] {
        let box = c.boundingBox(metres: metres)
        let data = try await http.data(from: itemsURL("monitoring-locations", query: [
            URLQueryItem(name: "bbox", value: "\(box.minLon),\(box.minLat),\(box.maxLon),\(box.maxLat)"),
            URLQueryItem(name: "site_type_code", value: "ST"),
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "limit", value: "100"),
        ]))
        let page = try JSONDecoder().decode(SitePage.self, from: data)

        return page.features.compactMap { feature -> (gauge: Gauge, metres: Double)? in
            guard let stationID = feature.properties?.id,
                  let coordinates = feature.geometry?.coordinates, coordinates.count >= 2 else { return nil }
            let point = Coordinate(latitude: coordinates[1], longitude: coordinates[0])
            let distance = c.distance(to: point)
            guard distance <= metres else { return nil }
            let name = feature.properties?.monitoringLocationName ?? stationID
            return (Gauge(id: stationID, name: name, coordinate: point,
                          waterBody: Self.waterBody(in: name), providerID: id), distance)
        }
        .sorted { $0.metres < $1.metres }
        .map(\.gauge)
    }

    /// Discharge (00060, ft³/s), gauge height (00065, ft) and water temperature (00010, °C).
    public func reading(gauge: Gauge, day: DateInterval) async throws -> WaterReading {
        let data = try await http.data(from: itemsURL("continuous", query: [
            URLQueryItem(name: "monitoring_location_id", value: gauge.id),
            URLQueryItem(name: "parameter_code", value: "00060,00065,00010"),
            URLQueryItem(name: "time", value: "\(Self.stamp(day.start))/\(Self.stamp(day.end))"),
            URLQueryItem(name: "f", value: "json"),
            URLQueryItem(name: "limit", value: "10000"),
        ]))
        let page = try JSONDecoder().decode(ContinuousPage.self, from: data)

        var flow: [Double] = [], stage: [Double] = [], temperature: [Double] = []
        for feature in page.features {
            guard let code = feature.properties?.parameterCode,
                  let text = feature.properties?.value, let value = Double(text) else { continue }
            switch code {
            case "00060": flow.append(Units.cubicMetresPerSecond(fromCubicFeetPerSecond: value))
            case "00065": stage.append(Units.metres(fromFeet: value))
            case "00010": temperature.append(value)
            default: break
            }
        }

        return WaterReading(
            gauge: gauge,
            flow: DailyRange(flow), stage: DailyRange(stage), temperature: DailyRange(temperature),
            source: DataSource(providerID: id, stationID: gauge.id, stationName: gauge.name,
                               attribution: "USGS Water Data")
        )
    }

    private func itemsURL(_ collection: String, query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent("collections/\(collection)/items"),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = query
        return components.url!
    }

    /// "2026-07-10T14:00:00Z", the format the `time` parameter takes.
    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The river or lake: the name up to the first location phrase, nil when there is none.
    private static func waterBody(in name: String) -> String? {
        let separators = [" near ", " at ", " below ", " above ", " nr "]
        let cuts = separators.compactMap { name.range(of: $0, options: .caseInsensitive)?.lowerBound }
        guard let cut = cuts.min() else { return nil }
        let body = name[name.startIndex..<cut].trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }
}

// MARK: - GeoJSON responses

private struct PointGeometry: Decodable {
    let coordinates: [Double]?
}

private struct SitePage: Decodable {
    struct Feature: Decodable {
        struct Properties: Decodable {
            let id: String?
            let monitoringLocationName: String?

            enum CodingKeys: String, CodingKey {
                case id
                case monitoringLocationName = "monitoring_location_name"
            }
        }
        let id: String?
        let properties: Properties?
        let geometry: PointGeometry?
    }
    let features: [Feature]
}

private struct ContinuousPage: Decodable {
    struct Feature: Decodable {
        struct Properties: Decodable {
            let parameterCode: String?
            let value: String?          // a string, and not always a number

            enum CodingKeys: String, CodingKey {
                case parameterCode = "parameter_code"
                case value
            }
        }
        let properties: Properties?
    }
    let features: [Feature]
}
