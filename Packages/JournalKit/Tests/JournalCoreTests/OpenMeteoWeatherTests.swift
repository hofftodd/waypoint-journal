import Foundation
import Testing
@testable import JournalCore

struct OpenMeteoWeatherTests {
    let queenstown = Coordinate(latitude: -45.03, longitude: 168.66)
    let nz = TimeZone(identifier: "Pacific/Auckland")!

    /// 27 November 2026 in New Zealand: local midnight is the previous day in UTC, which is
    /// the date a UTC-based request would have got wrong.
    var nov27: DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = nz
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27))!
        return DateInterval(start: start, duration: 86_400)
    }

    @Test func readsTheDayAndAsksForItsLocalDate() async throws {
        let http = FixtureHTTPClient([("api.open-meteo.com/v1/forecast", "openmeteo-weather.json")])
        let weather = OpenMeteoWeather(http: http)
        let now = nov27.end.addingTimeInterval(2 * 86_400)
        let w = try #require(try await weather.summary(at: queenstown, day: nov27, timeZone: nz, now: now))

        #expect(http.requested.first?.absoluteString.contains("start_date=2026-11-27") == true)
        #expect(w.condition == "Fog")
        #expect(w.symbol == WeatherKind.fog.symbol)
        #expect(w.highC == 20.9)
        #expect(w.lowC == 9.1)
        #expect(w.windKph == 11.8)
        #expect(w.windDirection == "SSW")
        #expect(w.source.isModelled)
        #expect(w.source.providerID == "open-meteo")
        // Sunrise 05:56 NZDT is 16:56 UTC the day before.
        let sunrise = try #require(w.sunrise)
        #expect(Calendar(identifier: .gregorian).dateComponents(in: TimeZone(identifier: "UTC")!, from: sunrise).hour == 16)
    }

    @Test func olderDaysUseTheArchive() async throws {
        let http = FixtureHTTPClient([("archive-api.open-meteo.com", "openmeteo-weather.json")])
        let now = nov27.end.addingTimeInterval(90 * 86_400)
        _ = try await OpenMeteoWeather(http: http).summary(at: queenstown, day: nov27, timeZone: nz, now: now)
        #expect(http.requested.first?.host == "archive-api.open-meteo.com")
    }

    @Test func everyCodeReadsAsAWeatherKind() {
        for code in [0, 1, 2, 3, 45, 51, 56, 61, 65, 66, 71, 80, 82, 85, 95, 99] {
            #expect(!WeatherKind.kinds(in: OpenMeteoWeather.condition(code)).isEmpty, "code \(code)")
        }
    }
}
