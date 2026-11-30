import Foundation
import Testing
@testable import JournalCore

struct USGSProviderTests {
    private let point = Coordinate(latitude: 45.6, longitude: -110.56)
    private let day = DateInterval(start: usgsDate("2026-07-10T14:00:00Z"), end: usgsDate("2026-07-10T15:00:00Z"))

    private func makeProvider() -> (USGSProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([
            ("monitoring-locations", "usgs-sites.json"),
            ("continuous", "usgs-continuous.json"),
        ])
        return (USGSProvider(http: http), http)
    }

    @Test func nearestGaugesAreSortedAndWaterBodiesParsed() async throws {
        let (provider, _) = makeProvider()
        let gauges = try await provider.nearestGauges(to: point, within: 30_000)

        let distances = gauges.map { point.distance(to: $0.coordinate) }
        #expect(distances == distances.sorted())
        #expect(distances.allSatisfy { $0 <= 30_000 })
        #expect(gauges.allSatisfy { $0.providerID == "usgs" })

        // The closest feature in usgs-sites.json.
        #expect(gauges.first?.id == "USGS-06192500")
        #expect(gauges.first?.name == "Yellowstone River near Livingston, MT")
        #expect(gauges.first?.waterBody == "Yellowstone River")

        // Only the first location phrase belongs to the water body; "nr" counts too.
        #expect(try #require(gauges.first { $0.id == "USGS-06192050" }).waterBody == "Mill Creek")
        #expect(try #require(gauges.first { $0.id == "USGS-06195500" }).waterBody == "Willow Creek")
        // No phrase at all: no water body.
        #expect(try #require(gauges.first { $0.id == "USGS-452945110345901" }).waterBody == nil)
    }

    @Test func readingConvertsToSIUnits() async throws {
        let (provider, _) = makeProvider()
        let gauge = Gauge(id: "USGS-06192500", name: "Yellowstone River near Livingston, MT",
                          coordinate: point, providerID: "usgs")
        let reading = try await provider.reading(gauge: gauge, day: day)

        // Fixture discharge: 5320 ft³/s four times, 5300 once.
        let flow = try #require(reading.flow)
        #expect(abs(flow.min - Units.cubicMetresPerSecond(fromCubicFeetPerSecond: 5300)) < 0.001)
        #expect(abs(flow.max - Units.cubicMetresPerSecond(fromCubicFeetPerSecond: 5320)) < 0.001)
        #expect(abs(flow.mean - Units.cubicMetresPerSecond(fromCubicFeetPerSecond: 5316)) < 0.001)

        // No 00065 in the fixture.
        #expect(reading.stage == nil)

        let temperature = try #require(reading.temperature)
        #expect(abs(temperature.min - 16.6) < 0.001)
        #expect(abs(temperature.max - 16.6) < 0.001)

        #expect(reading.source.providerID == "usgs")
        #expect(reading.source.stationID == "USGS-06192500")
        #expect(reading.source.attribution == "USGS Water Data")
    }

    @Test func requestsCarryBBoxAndTimeRange() async throws {
        let (provider, http) = makeProvider()
        _ = try await provider.nearestGauges(to: point, within: 30_000)
        _ = try await provider.reading(gauge: Gauge(id: "USGS-06192500", name: "Yellowstone River",
                                                    coordinate: point, providerID: "usgs"), day: day)

        let requested = http.requested.map { $0.absoluteString.removingPercentEncoding ?? $0.absoluteString }
        let box = point.boundingBox(metres: 30_000)
        #expect(requested.contains { $0.contains("collections/monitoring-locations/items")
            && $0.contains("bbox=\(box.minLon),\(box.minLat),\(box.maxLon),\(box.maxLat)") })
        #expect(requested.contains { $0.contains("collections/continuous/items")
            && $0.contains("monitoring_location_id=USGS-06192500")
            && $0.contains("time=2026-07-10T14:00:00Z/2026-07-10T15:00:00Z") })
    }

    @Test func coversUSAOnly() {
        let (provider, _) = makeProvider()
        #expect(provider.covers(point))                       // Livingston, MT
        #expect(provider.covers(Coordinate(latitude: 64.84, longitude: -147.72)))  // Fairbanks, AK
        #expect(!provider.covers(Coordinate(latitude: -45.03, longitude: 168.66))) // Queenstown, NZ
    }
}

private func usgsDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}
