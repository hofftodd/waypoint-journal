import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// USDA NRCS SNOTEL, the snow provider for the USA: wcc.sc.egov.usda.gov AWDB REST API v1.
/// `stations` lists the SNTL network, `data` gives one station's daily snow depth (SNWD)
/// and water equivalent (WTEQ), both stored in inches.
public struct SnotelProvider: SnowProvider {
    public let id = "snotel"

    /// How far from the day's point a station may be and still be worth showing.
    private static let maxStationMetres = 30_000.0

    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://wcc.sc.egov.usda.gov/awdbRestApi/services/v1")!) {
        self.http = http
        self.baseURL = baseURL
    }

    public func covers(_ c: Coordinate) -> Bool {
        GeoBox.contiguousUS.contains(c) || GeoBox.alaska.contains(c)
    }

    /// The day's depth, water equivalent and new snow, nil when no station is close by
    /// (the network is mountainous; the plains and most of Alaska have no SNTL station).
    public func report(near c: Coordinate, day: DateInterval) async throws -> SnowReport? {
        guard let station = try await nearestStation(to: c) else { return nil }

        // The API takes plain dates; the day's start in the UTC calendar keeps the request
        // the same wherever the app runs. One extra day back for the new-snow difference.
        let end = Self.stamp(day.start)
        let begin = Self.stamp(day.start.addingTimeInterval(-86_400))

        let data = try await http.data(from: apiURL("data", query: [
            URLQueryItem(name: "stationTriplets", value: station.triplet),
            URLQueryItem(name: "elements", value: "SNWD,WTEQ"),
            URLQueryItem(name: "duration", value: "DAILY"),
            URLQueryItem(name: "beginDate", value: begin),
            URLQueryItem(name: "endDate", value: end),
        ]))
        let series = Self.series(try JSONDecoder().decode([StationData].self, from: data), triplet: station.triplet)

        let depth = series["SNWD"]?[end].map(Units.centimetres(fromInches:))
        let water = series["WTEQ"]?[end].map(Units.centimetres(fromInches:))
        var newSnow: Double?
        if let today = series["SNWD"]?[end], let yesterday = series["SNWD"]?[begin] {
            newSnow = max(0, Units.centimetres(fromInches: today - yesterday))   // the rise, floored at 0
        }
        guard depth != nil || water != nil || newSnow != nil else { return nil }  // nothing for this day

        return SnowReport(
            newSnow24hCm: newSnow,
            depthCm: depth,
            snowWaterEquivalentCm: water,
            source: DataSource(providerID: id, stationID: station.triplet,
                               stationName: station.name ?? station.triplet,
                               distanceMetres: station.metres,
                               attribution: "USDA NRCS SNOTEL")
        )
    }

    /// The nearest SNTL station and its distance. The server sometimes answers with other
    /// networks as well, so the reply is filtered again here.
    private func nearestStation(to c: Coordinate) async throws -> NearbyStation? {
        let data = try await http.data(from: apiURL("stations", query: [
            URLQueryItem(name: "networkCodes", value: "SNTL"),
            URLQueryItem(name: "activeOnly", value: "true"),
        ]))
        let stations = try JSONDecoder().decode([Station].self, from: data)

        return stations.compactMap { station -> NearbyStation? in
            guard station.networkCode == "SNTL", let triplet = station.stationTriplet,
                  let latitude = station.latitude, let longitude = station.longitude else { return nil }
            let metres = c.distance(to: Coordinate(latitude: latitude, longitude: longitude))
            return metres <= Self.maxStationMetres
                ? NearbyStation(triplet: triplet, name: station.name, metres: metres)
                : nil
        }
        .min { $0.metres < $1.metres }
    }

    /// Element code → "yyyy-MM-dd" → value, still in the inches the API stored.
    private static func series(_ replies: [StationData], triplet: String) -> [String: [String: Double]] {
        var series: [String: [String: Double]] = [:]
        for reply in replies where reply.stationTriplet == triplet {
            for block in reply.data ?? [] {
                guard let code = block.stationElement?.elementCode else { continue }
                for value in block.values ?? [] {
                    guard let date = value.date, let number = value.value else { continue }
                    series[code, default: [:]][date] = number
                }
            }
        }
        return series
    }

    private func apiURL(_ path: String, query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: baseURL.appendingPathComponent(path),
                                       resolvingAgainstBaseURL: false)!
        components.queryItems = query
        return components.url!
    }

    /// "2026-02-03", the format `beginDate` and `endDate` take.
    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - API responses

private struct Station: Decodable {
    let stationTriplet: String?
    let networkCode: String?      // "SNTL", but other networks come back too
    let name: String?
    let latitude: Double?
    let longitude: Double?
    let elevation: Double?        // feet; the report is about snow, so unused
}

/// The station a report comes from, and how far it is.
private struct NearbyStation {
    let triplet: String           // "1008:MT:SNTL"
    let name: String?
    let metres: Double
}

private struct StationData: Decodable {
    struct Block: Decodable {
        struct Element: Decodable {
            let elementCode: String?
            let storedUnitCode: String?     // "in" for SNWD and WTEQ
        }
        struct Value: Decodable {
            let date: String?
            let value: Double?              // null for a missing reading
        }
        let stationElement: Element?
        let values: [Value]?
    }
    let stationTriplet: String?
    let data: [Block]?
}
