import Foundation
import Testing
@testable import JournalCore

struct SnowProvidersTests {
    // MARK: - SNOTEL

    private let onionPark = Coordinate(latitude: 46.91348, longitude: -110.8536)      // 1008:MT:SNTL
    private let snotelPoint = Coordinate(latitude: 46.93148, longitude: -110.8536)    // 2 km north of it
    private let snotelDay = DateInterval(start: snowDate("2026-02-03T00:00:00Z"),
                                         end: snowDate("2026-02-04T00:00:00Z"))

    private func makeSnotel() -> (SnotelProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([
            ("stations", "snotel-stations.json"),
            ("/data", "snotel-data.json"),
        ])
        return (SnotelProvider(http: http), http)
    }

    // MARK: - Open-Meteo snow

    private let queenstown = Coordinate(latitude: -44.95, longitude: 168.7)
    private let snowDay = DateInterval(start: snowDate("2026-08-10T00:00:00Z"),
                                       end: snowDate("2026-08-11T00:00:00Z"))

    private func makeOpenMeteoSnow() -> (OpenMeteoSnowProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([("archive", "openmeteo-snow.json")])
        return (OpenMeteoSnowProvider(http: http), http)
    }

    // MARK: - Open-Meteo marine

    private let kiritimati = Coordinate(latitude: 1.87, longitude: -157.4)
    private let marineDay = DateInterval(start: snowDate("2026-11-20T00:00:00Z"),
                                         end: snowDate("2026-11-21T00:00:00Z"))

    private func makeMarine() -> (OpenMeteoMarine, FixtureHTTPClient) {
        let http = FixtureHTTPClient([("marine", "openmeteo-marine.json")])
        return (OpenMeteoMarine(http: http), http)
    }

    // MARK: - Tests

    @Test func snotelUsesTheNearestStationAndConvertsInches() async throws {
        let (provider, _) = makeSnotel()
        let found = try await provider.report(near: snotelPoint, day: snotelDay)
        let report = try #require(found)

        // Fixture SNWD 28, 28, 27 in and WTEQ 6.8, 6.9, 6.9 in for 2026-02-01…03.
        #expect(abs(try #require(report.depthCm) - 68.58) < 0.001)                  // 27 in on the 3rd
        #expect(abs(try #require(report.snowWaterEquivalentCm) - 17.526) < 0.001)   // 6.9 in
        // 27 − 28 inches of fall, floored at 0.
        #expect(try #require(report.newSnow24hCm) == 0)

        #expect(report.source.providerID == "snotel")
        #expect(report.source.stationID == "1008:MT:SNTL")
        #expect(report.source.stationName == "Onion Park")
        #expect(report.source.attribution == "USDA NRCS SNOTEL")
        #expect(!report.source.isModelled)
        let distance = try #require(report.source.distanceMetres)
        #expect(abs(distance - snotelPoint.distance(to: onionPark)) < 1)
        #expect(distance < 2_500)
    }

    @Test func snotelDataRequestCarriesTripletAndDates() async throws {
        let (provider, http) = makeSnotel()
        _ = try await provider.report(near: snotelPoint, day: snotelDay)

        let requested = http.requested.map { $0.absoluteString.removingPercentEncoding ?? $0.absoluteString }
        #expect(requested.contains { $0.contains("/stations")
            && $0.contains("networkCodes=SNTL") && $0.contains("activeOnly=true") })
        #expect(requested.contains { $0.contains("/data")
            && $0.contains("stationTriplets=1008:MT:SNTL")
            && $0.contains("elements=SNWD,WTEQ") && $0.contains("duration=DAILY")
            && $0.contains("beginDate=2026-02-02") && $0.contains("endDate=2026-02-03") })
    }

    @Test func snotelGivesUpWhenNoStationIsClose() async throws {
        let (provider, _) = makeSnotel()
        let newJersey = Coordinate(latitude: 40.0, longitude: -74.5)   // hundreds of km from any SNTL station
        #expect(try await provider.report(near: newJersey, day: snotelDay) == nil)
    }

    @Test func snotelIgnoresStationsOnOtherNetworks() async throws {
        let (provider, http) = makeSnotel()
        // Abrams, Kansas: a SCAN station, and the point is exactly on top of it.
        let abrams = Coordinate(latitude: 37.1313, longitude: -97.0859)
        #expect(try await provider.report(near: abrams, day: snotelDay) == nil)
        #expect(http.requested.allSatisfy { $0.path.hasSuffix("/stations") })   // no data request at all
    }

    @Test func snotelCoversTheUSAOnly() {
        let (provider, _) = makeSnotel()
        #expect(provider.covers(snotelPoint))                                     // Onion Park, MT
        #expect(provider.covers(Coordinate(latitude: 61.22, longitude: -149.9)))  // Anchorage, AK
        #expect(!provider.covers(queenstown))                                     // Queenstown, NZ
    }

    @Test func openMeteoSnowAsksForTheDayAndSkipsSnowFreeDays() async throws {
        let (provider, http) = makeOpenMeteoSnow()
        #expect(provider.covers(queenstown))      // the global fallback covers everything

        // openmeteo-snow.json is Queenstown in August at 416 m: 0 cm of fall and 0 m of
        // depth on all three days, which is no report rather than a report of nothing.
        #expect(try await provider.report(near: queenstown, day: snowDay) == nil)

        let url = try #require(http.requested.first).absoluteString
        #expect(url.contains("latitude=-44.95") && url.contains("longitude=168.7"))
        #expect(url.contains("start_date=2026-08-10") && url.contains("end_date=2026-08-10"))
        #expect(url.contains("daily=snowfall_sum") && url.contains("hourly=snow_depth"))
        #expect(url.contains("timezone=auto"))
    }

    @Test func openMeteoSnowConvertsTheModelOutputAndSaysItIsModelled() async throws {
        // No fixture has snow in it, so the conversion path gets a small inline model run:
        // 12.5 cm of new snow, and a depth peaking at 0.42 m on the day (not the 0.99 m of
        // the next one, which the hourly prefix must leave out).
        let provider = OpenMeteoSnowProvider(http: InlineHTTPClient(body: """
        {"daily":{"time":["2026-01-05","2026-01-06"],"snowfall_sum":[12.5,null]},
         "hourly":{"time":["2026-01-05T00:00","2026-01-05T01:00","2026-01-05T02:00","2026-01-06T00:00"],
                   "snow_depth":[0.30,null,0.42,0.99]}}
        """))
        let day = DateInterval(start: snowDate("2026-01-05T00:00:00Z"), end: snowDate("2026-01-06T00:00:00Z"))
        let found = try await provider.report(near: Coordinate(latitude: 46.5, longitude: 8.0), day: day)
        let report = try #require(found)

        #expect(abs(try #require(report.newSnow24hCm) - 12.5) < 0.001)
        #expect(abs(try #require(report.depthCm) - 42) < 0.001)
        #expect(report.snowWaterEquivalentCm == nil)

        #expect(report.source.providerID == "open-meteo")
        #expect(report.source.attribution == "Open-Meteo (modelled)")
        #expect(report.source.isModelled)
        #expect(report.source.stationName == nil)
    }

    @Test func marineReadingGivesSeaTemperatureAndWaves() async throws {
        let (provider, http) = makeMarine()
        let found = try await provider.reading(at: kiritimati, day: marineDay)
        let reading = try #require(found)

        // openmeteo-marine.json, 2026-11-20: 24 hourly temperatures of 29.9…30.0 °C,
        // wave_height_max 1.56 m and swell_wave_height_max 1.30 m.
        let temperature = try #require(reading.seaTemperature)
        #expect(abs(temperature.min - 29.9) < 0.001)
        #expect(abs(temperature.max - 30.0) < 0.001)
        #expect(abs(temperature.mean - 29.95) < 0.001)
        #expect(abs(try #require(reading.waveHeightMaxMetres) - 1.56) < 0.001)
        #expect(abs(try #require(reading.swellHeightMaxMetres) - 1.30) < 0.001)

        #expect(reading.source.providerID == "open-meteo-marine")
        #expect(reading.source.attribution == "Open-Meteo Marine (modelled)")
        #expect(reading.source.isModelled)

        let url = try #require(http.requested.first).absoluteString
        #expect(url.contains("latitude=1.87") && url.contains("longitude=-157.4"))
        #expect(url.contains("start_date=2026-11-20") && url.contains("end_date=2026-11-20"))
        #expect(url.contains("daily=wave_height_max,swell_wave_height_max"))
        #expect(url.contains("hourly=sea_surface_temperature"))
    }

    @Test func marineIsNilWhereTheModelHasNothing() async throws {
        // An inland point: every value in the reply is null.
        let provider = OpenMeteoMarine(http: InlineHTTPClient(body: """
        {"daily":{"time":["2026-11-20"],"wave_height_max":[null],"swell_wave_height_max":[null]},
         "hourly":{"time":["2026-11-20T00:00"],"sea_surface_temperature":[null]}}
        """))
        #expect(try await provider.reading(at: Coordinate(latitude: 47.03, longitude: 8.0), day: marineDay) == nil)
    }
}

/// Serves one literal reply, for the cases no fixture covers.
private struct InlineHTTPClient: HTTPClient {
    let body: String
    func data(from url: URL) async throws -> Data { Data(body.utf8) }
}

private func snowDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}
