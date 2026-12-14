import Foundation
import Testing
@testable import JournalCore

/// Avalanche Canada replies recorded on 2026-12-14 for Sunday, January 4, 2026: the point
/// lookup at Whistler (Avalanche Canada's Sea-to-Sky region) and at Waterton (Parks Canada),
/// and the empty reply a point outside every region gets.
struct AvalancheCanadaProviderTests {
    private let whistler = Coordinate(latitude: 50.116, longitude: -122.957)
    private let waterton = Coordinate(latitude: 49.05, longitude: -113.915)
    private let tumalo = Coordinate(latitude: 44.0277, longitude: -121.6564)

    private func localDay(_ ymd: String, _ zone: String) -> DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        let parts = ymd.split(separator: "-").map { Int($0)! }
        let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
    }

    private func makeHTTP() -> FixtureHTTPClient {
        FixtureHTTPClient([
            ("lat=50.1", "avcan-point-whistler.json"),
            ("lat=49.0", "avcan-point-waterton.json"),
            ("products/point", "avcan-point-empty.json"),
            ("products/map-layer", "avalanche-map-layer.json"),
            ("products?", "avalanche-products.json"),
            ("product/177092", "avalanche-product.json"),
        ])
    }

    @Test func aWhistlerTourGetsThatDaysSeaToSkyForecast() async throws {
        let http = makeHTTP()
        let found = try await AvalancheCanadaProvider(http: http)
            .forecast(at: whistler, day: localDay("2026-01-04", "America/Vancouver"))
        let forecast = try #require(found)

        #expect(forecast.centerName == "Avalanche Canada")
        #expect(forecast.centerID == "avalanche-canada")
        #expect(forecast.zoneName.hasPrefix("Brandywine-Garibaldi"))
        let danger = try #require(forecast.danger)
        #expect(danger.upper == 3 && danger.middle == 3 && danger.lower == 1)
        #expect(forecast.problemsText == "Storm slab (likely, size 1–2) on all aspects, above and near treeline")
        #expect(forecast.bottomLine?.hasPrefix("Expect avalanche danger to increase") == true)
        #expect(forecast.url?.absoluteString.hasPrefix("https://avalanche.ca/forecasts/5a3d8a2d") == true)
        #expect(forecast.source.providerID == "avalanche-canada")

        // Asked at the day's midday, as the site's own archive does.
        let url = try #require(http.requested.first).absoluteString
        #expect(url.contains("/forecasts/en/products/point?lat=50.1160&long=-122.9570&date=2026-01-04T20:00:00.000Z"))
    }

    @Test func parksCanadaForecastsComeThroughTooWithTheDaysOwnRating() async throws {
        let found = try await AvalancheCanadaProvider(http: makeHTTP())
            .forecast(at: waterton, day: localDay("2026-01-04", "America/Edmonton"))
        let forecast = try #require(found)
        #expect(forecast.centerName == "Parks Canada")
        #expect(forecast.zoneName == "Waterton")
        // Three days of ratings; Sunday's is stamped 5 pm Sunday local (00:00 UTC Monday).
        #expect(forecast.danger?.upper == 2 && forecast.danger?.middle == 2 && forecast.danger?.lower == 1)
        #expect(forecast.problemsText == "Wind slab (possible, size 1–2) on W–SE aspects, above and near treeline")
    }

    @Test func aForecastThatHadRunOutIsNotTheDays() async throws {
        // The Whistler reply is valid until 4 pm on the 4th; it isn't Monday's forecast.
        let found = try await AvalancheCanadaProvider(http: makeHTTP())
            .forecast(at: whistler, day: localDay("2026-01-05", "America/Vancouver"))
        #expect(found == nil)
    }

    @Test func aPointOutsideEveryRegionGetsNothing() async throws {
        let calgary = Coordinate(latitude: 51.05, longitude: -114.07)
        #expect(try await AvalancheCanadaProvider(http: makeHTTP())
            .forecast(at: calgary, day: localDay("2026-01-04", "America/Edmonton")) == nil)
    }

    @Test func outOfSeasonIsNoForecast() {
        let product = AvalancheCanadaProvider.Product(
            id: "x", url: nil, area: nil, owner: nil,
            report: .init(dateIssued: "2025-07-13T00:00:00Z", validUntil: "2025-09-30T00:00:00Z", title: "Banff",
                          highlights: "<p>Summer conditions.</p>",
                          dangerRatings: [.init(date: .init(value: "2025-07-15T23:00:00Z", display: "Tuesday"),
                                                ratings: .init(alp: .init(rating: .init(value: "norating", display: nil)),
                                                               tln: .init(rating: .init(value: "norating", display: nil)),
                                                               btl: .init(rating: .init(value: "norating", display: nil))))],
                          problems: []))
        #expect(AvalancheCanadaProvider.forecast(from: product, day: localDay("2025-07-15", "America/Edmonton")) == nil)
    }

    @Test func likelihoodRangesReadAsWords() {
        #expect(AvalancheProblem.likelihood("likely") == "likely")
        #expect(AvalancheProblem.likelihood("likely_possible") == "likely to possible")
        #expect(AvalancheProblem.likelihood("veryLikely_likely") == "very likely to likely")
    }

    // MARK: - Both countries

    @Test func theUSIsAskedFirstAndCanadaWhereItHasNothing() async throws {
        let forecasts = AvalancheForecasts.standard(http: makeHTTP())
        // Bend: avalanche.org's Central Cascades.
        let bend = try await forecasts.forecast(at: tumalo, day: localDay("2026-01-04", "America/Los_Angeles"))
        #expect(bend?.centerID == "COAA")
        // Waterton is inside the US box but in no US zone, so Canada answers.
        let parks = try await forecasts.forecast(at: waterton, day: localDay("2026-01-04", "America/Edmonton"))
        #expect(parks?.zoneName == "Waterton")
        // Whistler is outside the US boxes: only Canada is asked.
        let seaToSky = try await forecasts.forecast(at: whistler, day: localDay("2026-01-04", "America/Vancouver"))
        #expect(seaToSky?.centerName == "Avalanche Canada")
    }

    @Test func nothingOutsideNorthAmerica() async throws {
        let http = makeHTTP()
        let chamonix = Coordinate(latitude: 45.92, longitude: 6.87)
        #expect(try await AvalancheForecasts.standard(http: http).forecast(at: chamonix, day: localDay("2026-01-04", "Europe/Paris")) == nil)
        #expect(http.requested.isEmpty)
    }
}
