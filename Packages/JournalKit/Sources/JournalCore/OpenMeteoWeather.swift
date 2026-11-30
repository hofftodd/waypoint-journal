import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Keyless daily weather from Open-Meteo, for anywhere and any date (docs/plan.md,
/// Providers → anywhere): the fallback when WeatherKit is unavailable or refuses. Modelled
/// from weather models and reanalysis, not a station, so it says so.
public struct OpenMeteoWeather: Sendable {
    public var http: any HTTPClient
    public var forecastURL = URL(string: "https://api.open-meteo.com/v1/forecast")!
    public var archiveURL = URL(string: "https://archive-api.open-meteo.com/v1/archive")!

    public init(http: any HTTPClient) { self.http = http }

    /// The day's weather at `c`. `timeZone` is the day's own, which says which calendar date
    /// to ask for. Recent days come from the forecast API (it keeps about three months); older
    /// ones from the archive, which lags by a few days.
    public func summary(at c: Coordinate, day: DateInterval, timeZone: TimeZone, now: Date = .now) async throws -> WeatherSummary? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.year, .month, .day], from: day.start.addingTimeInterval(12 * 3600))
        let date = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        let recent = now.timeIntervalSince(day.start) < 60 * 86_400

        var url = URLComponents(url: recent ? forecastURL : archiveURL, resolvingAgainstBaseURL: false)!
        url.queryItems = [
            URLQueryItem(name: "latitude", value: String(format: "%.4f", c.latitude)),
            URLQueryItem(name: "longitude", value: String(format: "%.4f", c.longitude)),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_sum,snowfall_sum,wind_speed_10m_max,wind_direction_10m_dominant,sunrise,sunset"),
            URLQueryItem(name: "timezone", value: "auto"),
            URLQueryItem(name: "start_date", value: date),
            URLQueryItem(name: "end_date", value: date),
        ]
        let reply = try JSONDecoder().decode(Reply.self, from: try await http.data(from: url.url!))
        guard let d = reply.daily, let i = d.time.firstIndex(of: date), let code = d.weatherCode[safe: i] ?? nil else { return nil }

        let condition = Self.condition(code)
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd'T'HH:mm"
        local.timeZone = TimeZone(secondsFromGMT: reply.utcOffsetSeconds ?? 0)
        return WeatherSummary(
            condition: condition,
            symbol: WeatherKind.kinds(in: condition).first?.symbol ?? "cloud.fill",
            highC: d.temperatureMax[safe: i] ?? nil,
            lowC: d.temperatureMin[safe: i] ?? nil,
            precipitationMM: d.precipitationSum[safe: i] ?? nil,
            snowfallCm: d.snowfallSum[safe: i] ?? nil,
            windKph: d.windSpeedMax[safe: i] ?? nil,
            windDirection: (d.windDirection[safe: i] ?? nil).map(Self.compass),
            sunrise: (d.sunrise[safe: i] ?? nil).flatMap(local.date(from:)),
            sunset: (d.sunset[safe: i] ?? nil).flatMap(local.date(from:)),
            source: DataSource(providerID: "open-meteo", fetchedAt: .now, attribution: "Open-Meteo.com", isModelled: true))
    }

    /// WMO weather interpretation code → words `WeatherKind` reads back.
    public static func condition(_ code: Int) -> String {
        switch code {
        case 0: "Clear"
        case 1: "Mostly clear"
        case 2: "Partly cloudy"
        case 3: "Overcast"
        case 45, 48: "Fog"
        case 51, 53, 55: "Drizzle"
        case 56, 57: "Freezing drizzle"
        case 61, 63, 80, 81: "Rain"
        case 65, 82: "Heavy rain"
        case 66, 67: "Freezing rain"
        case 71, 73, 75, 77, 85, 86: "Snow"
        case 95: "Thunderstorms"
        case 96, 99: "Thunderstorms with hail"
        default: "Cloudy"
        }
    }

    /// Degrees → 16-point compass, "SSW".
    static func compass(_ degrees: Double) -> String {
        let points = ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"]
        let index = Int(((degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 22.5).rounded()) % 16
        return points[index]
    }

    private struct Reply: Decodable {
        var utcOffsetSeconds: Int?
        var daily: Daily?
        enum CodingKeys: String, CodingKey { case utcOffsetSeconds = "utc_offset_seconds", daily }
    }

    private struct Daily: Decodable {
        var time: [String]
        var weatherCode: [Int?]
        var temperatureMax: [Double?]
        var temperatureMin: [Double?]
        var precipitationSum: [Double?]
        var snowfallSum: [Double?]
        var windSpeedMax: [Double?]
        var windDirection: [Double?]
        var sunrise: [String?]
        var sunset: [String?]
        enum CodingKeys: String, CodingKey {
            case time, sunrise, sunset
            case weatherCode = "weather_code", temperatureMax = "temperature_2m_max", temperatureMin = "temperature_2m_min"
            case precipitationSum = "precipitation_sum", snowfallSum = "snowfall_sum"
            case windSpeedMax = "wind_speed_10m_max", windDirection = "wind_direction_10m_dominant"
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
