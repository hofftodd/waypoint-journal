import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Open-Meteo, the snow fallback for anywhere in the world: the historical archive API
/// modelled `snowfall_sum` (cm) and `snow_depth` (m). Not a measurement, so every report
/// says it is modelled.
public struct OpenMeteoSnowProvider: SnowProvider {
    public let id = "open-meteo"

    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://archive-api.open-meteo.com/v1/archive")!) {
        self.http = http
        self.baseURL = baseURL
    }

    /// The model runs for the whole planet, so this provider is the global fallback.
    public func covers(_ c: Coordinate) -> Bool { true }

    /// The day's new snow and maximum depth, nil for a day the model says was snow-free.
    public func report(near c: Coordinate, day: DateInterval) async throws -> SnowReport? {
        // The reply's dates are in the location's own time zone, which we can't know before
        // asking for it, so the request is for the UTC middle of the day.
        let date = Self.stamp(day.start.addingTimeInterval(12 * 3600))

        let data = try await http.data(from: requestURL(c, date: date))
        let reply = try JSONDecoder().decode(SnowReply.self, from: data)

        let newSnow = Self.value(reply.daily?.time, reply.daily?.snowfallSum, date: date)
        let depths = zip(reply.hourly?.time ?? [], reply.hourly?.snowDepth ?? [])
            .compactMap { $0.0.hasPrefix(date) ? $0.1 : nil }     // hourly times are local "yyyy-MM-ddTHH:mm"
        let depth = depths.max().map { $0 * 100 }                  // metres → cm

        guard newSnow != nil || depth != nil else { return nil }
        guard (newSnow ?? 0) > 0 || (depth ?? 0) > 0 else { return nil }   // 0 cm on 0 cm is no snow

        return SnowReport(
            newSnow24hCm: newSnow,
            depthCm: depth,
            source: DataSource(providerID: id, attribution: "Open-Meteo (modelled)", isModelled: true)
        )
    }

    /// The day's entry in one of Open-Meteo's parallel arrays: nil when the date is missing
    /// from the reply or the model had nothing for it.
    private static func value(_ times: [String]?, _ values: [Double?]?, date: String) -> Double? {
        zip(times ?? [], values ?? []).first { $0.0 == date }?.1
    }

    private func requestURL(_ c: Coordinate, date: String) -> URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "latitude", value: "\(c.latitude)"),
            URLQueryItem(name: "longitude", value: "\(c.longitude)"),
            URLQueryItem(name: "start_date", value: date),
            URLQueryItem(name: "end_date", value: date),
            URLQueryItem(name: "daily", value: "snowfall_sum"),
            URLQueryItem(name: "hourly", value: "snow_depth"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        return components.url!
    }

    /// "2026-08-10", in UTC: the day the request asks the model about.
    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - API response

private struct SnowReply: Decodable {
    struct Daily: Decodable {
        let time: [String]?
        let snowfallSum: [Double?]?      // cm, null where the model has no cell

        enum CodingKeys: String, CodingKey {
            case time
            case snowfallSum = "snowfall_sum"
        }
    }
    struct Hourly: Decodable {
        let time: [String]?
        let snowDepth: [Double?]?        // metres

        enum CodingKeys: String, CodingKey {
            case time
            case snowDepth = "snow_depth"
        }
    }
    let daily: Daily?
    let hourly: Hourly?
}
