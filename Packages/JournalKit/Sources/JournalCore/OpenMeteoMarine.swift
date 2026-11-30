import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// One day at sea: how warm the water was and how big the waves got. SI, as everywhere.
public struct MarineReading: Codable, Hashable, Sendable {
    public var seaTemperature: DailyRange?     // °C
    public var waveHeightMaxMetres: Double?    // m
    public var swellHeightMaxMetres: Double?   // m
    public var source: DataSource

    public init(seaTemperature: DailyRange? = nil, waveHeightMaxMetres: Double? = nil,
                swellHeightMaxMetres: Double? = nil, source: DataSource) {
        self.seaTemperature = seaTemperature; self.waveHeightMaxMetres = waveHeightMaxMetres
        self.swellHeightMaxMetres = swellHeightMaxMetres; self.source = source
    }

    public var isEmpty: Bool { seaTemperature == nil && waveHeightMaxMetres == nil && swellHeightMaxMetres == nil }
}

/// Open-Meteo Marine: sea surface temperature, wave height and swell, modelled worldwide.
/// Inland points come back with nothing but nulls, which is no reading at all.
public struct OpenMeteoMarine: Sendable {
    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://marine-api.open-meteo.com/v1/marine")!) {
        self.http = http
        self.baseURL = baseURL
    }

    /// The day's sea temperature range and maximum wave and swell height, nil inland.
    public func reading(at c: Coordinate, day: DateInterval) async throws -> MarineReading? {
        // The reply's dates are in the location's own time zone, which we can't know before
        // asking for it, so the request is for the UTC middle of the day.
        let date = Self.stamp(day.start.addingTimeInterval(12 * 3600))

        let data = try await http.data(from: requestURL(c, date: date))
        let reply = try JSONDecoder().decode(MarineReply.self, from: data)

        let temperatures = zip(reply.hourly?.time ?? [], reply.hourly?.seaSurfaceTemperature ?? [])
            .compactMap { $0.0.hasPrefix(date) ? $0.1 : nil }     // hourly times are local "yyyy-MM-ddTHH:mm"

        let reading = MarineReading(
            seaTemperature: DailyRange(temperatures),
            waveHeightMaxMetres: Self.value(reply.daily?.time, reply.daily?.waveHeightMax, date: date),
            swellHeightMaxMetres: Self.value(reply.daily?.time, reply.daily?.swellWaveHeightMax, date: date),
            source: DataSource(providerID: "open-meteo-marine",
                               attribution: "Open-Meteo Marine (modelled)", isModelled: true)
        )
        return reading.isEmpty ? nil : reading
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
            URLQueryItem(name: "daily", value: "wave_height_max,swell_wave_height_max"),
            URLQueryItem(name: "hourly", value: "sea_surface_temperature"),
            URLQueryItem(name: "timezone", value: "auto"),
        ]
        return components.url!
    }

    /// "2026-11-20", in UTC: the day the request asks the model about.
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

private struct MarineReply: Decodable {
    struct Daily: Decodable {
        let time: [String]?
        let waveHeightMax: [Double?]?
        let swellWaveHeightMax: [Double?]?

        enum CodingKeys: String, CodingKey {
            case time
            case waveHeightMax = "wave_height_max"
            case swellWaveHeightMax = "swell_wave_height_max"
        }
    }
    struct Hourly: Decodable {
        let time: [String]?
        let seaSurfaceTemperature: [Double?]?      // °C

        enum CodingKeys: String, CodingKey {
            case time
            case seaSurfaceTemperature = "sea_surface_temperature"
        }
    }
    let daily: Daily?
    let hourly: Hourly?
}
