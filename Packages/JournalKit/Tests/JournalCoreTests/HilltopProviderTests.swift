import Foundation
import Testing
@testable import JournalCore

struct HilltopProviderTests {
    private let point = Coordinate(latitude: -40.37, longitude: 175.62)   // Teachers College, Manawatū
    private let day = DateInterval(start: hilltopDate("2026-11-19T12:00:00Z"),
                                   end: hilltopDate("2026-11-20T12:00:00Z"))
    private let horizons = HilltopServer.newZealand.first { $0.id == "nz.horizons" }!
    private let gauge = Gauge(id: "Manawatu at Teachers College", name: "Manawatu at Teachers College",
                              coordinate: Coordinate(latitude: -40.37329271, longitude: 175.62770422),
                              providerID: "nz.horizons")

    private func makeProvider() -> (HilltopProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([
            ("SiteList", "hilltop-sitelist.xml"),
            ("Measurement=Flow", "hilltop-getdata.xml"),
            ("GetData", "hilltop-nodata.xml"),
        ])
        return (HilltopProvider(server: horizons, http: http), http)
    }

    @Test func nearestGaugesAreSortedAndWaterBodiesParsed() async throws {
        let (provider, _) = makeProvider()
        let gauges = try await provider.nearestGauges(to: point, within: 20_000)

        #expect(gauges.first?.id == "Manawatu at Teachers College")
        #expect(gauges.first?.name == "Manawatu at Teachers College")
        #expect(gauges.first?.waterBody == "Manawatu")
        #expect(gauges.allSatisfy { $0.providerID == "nz.horizons" })

        let distances = gauges.map { point.distance(to: $0.coordinate) }
        #expect(distances == distances.sorted())
        #expect(distances.allSatisfy { $0 <= 20_000 })

        // The fixture lists 13 sites, one of them ("301029") without coordinates: skipped.
        let wider = try await provider.nearestGauges(to: point, within: 100_000)
        #expect(wider.count == 12)
        #expect(!wider.contains { $0.id == "301029" })
    }

    @Test func readingConvertsFlowAndTreatsNoDataAsNil() async throws {
        let (provider, _) = makeProvider()
        let reading = try await provider.reading(gauge: gauge, day: day)

        // Fixture flow in l/s: 69439.954 minimum, 70477.57 maximum → m³/s.
        let flow = try #require(reading.flow)
        #expect(abs(flow.min - 69.439954) < 0.0001)
        #expect(abs(flow.max - 70.47757) < 0.0001)

        // Stage and water temperature come back as <Error>: nil, and no thrown failure.
        #expect(reading.stage == nil)
        #expect(reading.temperature == nil)

        #expect(reading.source.providerID == "nz.horizons")
        #expect(reading.source.stationID == "Manawatu at Teachers College")
        #expect(reading.source.stationName == "Manawatu at Teachers College")
        #expect(reading.source.attribution == "Horizons Regional Council")
    }

    @Test func failedRequestsGiveAnEmptyReading() async throws {
        // Nothing routes the GetData requests, so every measurement request throws.
        let provider = HilltopProvider(server: horizons, http: FixtureHTTPClient([("SiteList", "hilltop-sitelist.xml")]))
        let reading = try await provider.reading(gauge: gauge, day: day)

        #expect(reading.isEmpty)
        #expect(reading.source.providerID == "nz.horizons")
    }

    @Test func getDataTimesAreNewZealandStandardTime() async throws {
        let (provider, http) = makeProvider()
        _ = try await provider.reading(gauge: gauge, day: day)

        let requested = http.requested.map(\.absoluteString)
        #expect(requested.contains { $0.contains("Request=GetData")
            && $0.contains("Site=Manawatu%20at%20Teachers%20College")
            && $0.contains("Measurement=Flow")
            && $0.contains("From=2026-11-20T00:00:00") && $0.contains("To=2026-11-21T00:00:00") })
        // UTC+12 all year, so midday UTC is midnight in New Zealand.
        #expect(requested.filter { $0.contains("Request=GetData") }.count == 3)
    }

    @Test func coversCouncilAreaOnly() {
        let (provider, _) = makeProvider()
        #expect(provider.covers(Coordinate(latitude: -40.35, longitude: 175.61)))   // Palmerston North
        #expect(!provider.covers(Coordinate(latitude: -45.03, longitude: 168.66)))  // Queenstown, Otago
    }

    @Test func unitsComeFromTheUnitsText() {
        #expect(abs(HilltopUnits.convertFlow(value: 70_477.57, units: " l/s ")! - 70.47757) < 0.0001)
        #expect(HilltopUnits.convertFlow(value: 12.5, units: "cumecs") == 12.5)
        #expect(HilltopUnits.convertFlow(value: 12.5, units: "m³/s") == 12.5)
        #expect(abs(HilltopUnits.convertStage(value: 1234, units: "mm")! - 1.234) < 0.0001)
        #expect(HilltopUnits.convertStage(value: 1.234, units: "m") == 1.234)
        #expect(HilltopUnits.convertTemperature(value: 14.2, units: "Deg C") == 14.2)
        #expect(HilltopUnits.convertTemperature(value: 14.2, units: "°C") == 14.2)

        // Unknown units: no value rather than a guessed one.
        #expect(HilltopUnits.convertFlow(value: 1, units: "cusecs") == nil)
        #expect(HilltopUnits.convertStage(value: 1, units: "ft") == nil)
        #expect(HilltopUnits.convertTemperature(value: 1, units: "°F") == nil)
    }
}

private func hilltopDate(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}
