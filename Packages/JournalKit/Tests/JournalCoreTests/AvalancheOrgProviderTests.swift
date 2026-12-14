import Foundation
import Testing
@testable import JournalCore

/// avalanche.org replies recorded on 2026-12-14: the zones of the Central Oregon Avalanche
/// Center (Central Cascades, Newberry) and NWAC's Mt Hood; COAA's products published
/// 2026-01-03 to 2026-01-05 UTC; and the Central Cascades forecast for Sunday, January 4.
struct AvalancheOrgProviderTests {
    private let tumalo = Coordinate(latitude: 44.0277, longitude: -121.6564)        // Tumalo Mountain
    private let paulinaPeak = Coordinate(latitude: 43.6886, longitude: -121.2536)   // Newberry
    private let bend = Coordinate(latitude: 44.0582, longitude: -121.3153)
    private let mtHood = Coordinate(latitude: 45.3735, longitude: -121.6959)

    /// A whole local day in Bend.
    private func pacificDay(_ ymd: String) -> DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let parts = ymd.split(separator: "-").map { Int($0)! }
        let start = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))!
        return DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start)!)
    }

    private func makeProvider() -> (AvalancheOrgProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([
            ("products/map-layer", "avalanche-map-layer.json"),
            ("products?", "avalanche-products.json"),
            ("product/177092", "avalanche-product.json"),
        ])
        return (AvalancheOrgProvider(http: http), http)
    }

    private func zones() throws -> [MapLayer.Feature] {
        try JSONDecoder().decode(MapLayer.self, from: Fixture.data("avalanche-map-layer.json")).features ?? []
    }

    private func products() throws -> [Product] {
        try AvalancheOrgProvider.decoder.decode([Product].self, from: Fixture.data("avalanche-products.json"))
    }

    // MARK: - The whole lookup

    @Test func tourNearBachelorGetsThatDaysCentralCascadesForecast() async throws {
        let (provider, http) = makeProvider()
        let found = try await provider.forecast(at: tumalo, day: pacificDay("2026-01-04"))
        let forecast = try #require(found)

        #expect(forecast.centerID == "COAA")
        #expect(forecast.centerName == "Central Oregon Avalanche Center")
        #expect(forecast.zoneName == "Central Cascades")
        let danger = try #require(forecast.danger)
        #expect(danger.upper == 3 && danger.middle == 3 && danger.lower == 1)
        #expect(AvalancheDanger.name(danger.highest) == "Considerable")
        #expect(danger.byBand == "considerable above treeline, considerable near treeline, low below treeline")

        #expect(forecast.problemsText == "Wind slab (likely, size 1–2) on NW–SE aspects, above and near treeline")
        let bottomLine = try #require(forecast.bottomLine)
        #expect(bottomLine.hasPrefix("On Sunday, avalanches will be likely at upper elevations"))
        #expect(!bottomLine.contains("<p>") && !bottomLine.contains("&nbsp;"))

        #expect(forecast.url?.absoluteString == "https://coavalanche.org/pages/forecasts/#/central-cascades")
        #expect(forecast.publishedAt == ISO8601DateFormatter().date(from: "2026-01-04T03:30:00Z"))
        #expect(forecast.source.providerID == "avalanche-org")
        #expect(forecast.source.attribution == "Central Oregon Avalanche Center")
        #expect(forecast.source.stationName == "Central Cascades")

        // The listing asks for the center the zone belongs to, from the day before to the day after.
        let requested = http.requested.map(\.absoluteString)
        #expect(requested.contains { $0.contains("products?avalanche_center_id=COAA")
            && $0.contains("date_start=2026-01-03") && $0.contains("date_end=2026-01-06") })
        #expect(requested.contains { $0.hasSuffix("/product/177092") })
    }

    @Test func noZoneMeansNoForecastAndNoListing() async throws {
        let (provider, http) = makeProvider()
        // Bend itself is ~20 km from the Central Cascades zone.
        #expect(try await provider.forecast(at: bend, day: pacificDay("2026-01-04")) == nil)
        #expect(http.requested.count == 1)   // the map only
    }

    @Test func outsideTheUSNothingIsAsked() async throws {
        let (provider, http) = makeProvider()
        let whistler = Coordinate(latitude: 50.06, longitude: -122.95)
        #expect(try await provider.forecast(at: whistler, day: pacificDay("2026-01-04")) == nil)
        #expect(http.requested.isEmpty)
    }

    // MARK: - Finding the zone

    @Test func theZoneIsTheOneThatHoldsThePointInAnyState() throws {
        let features = try zones()
        #expect(AvalancheOrgProvider.zone(containing: tumalo, in: features)?.name == "Central Cascades")
        #expect(AvalancheOrgProvider.zone(containing: paulinaPeak, in: features)?.name == "Newberry")
        let hood = AvalancheOrgProvider.zone(containing: mtHood, in: features)
        #expect(hood?.name == "Mt Hood" && hood?.centerID == "NWAC")
        #expect(AvalancheOrgProvider.zone(containing: bend, in: features) == nil)
    }

    @Test func aPointJustOutsideAZoneStillGetsIt() throws {
        // About 1.3 km east of the Central Cascades line, below Tumalo.
        let trailhead = Coordinate(latitude: 44.0, longitude: -121.60)
        let zone = try #require(AvalancheOrgProvider.zone(containing: trailhead, in: try zones()))
        #expect(!zone.outline.contains(trailhead))
        #expect(zone.name == "Central Cascades")
        #expect(zone.outline.distance(to: trailhead) < ZoneOutline.edgeToleranceMetres)
    }

    // MARK: - Choosing the day's forecast

    @Test func theForecastInEffectAtMiddayIsChosen() throws {
        let all = try products()
        // Saturday's forecast went out Friday evening; Monday's on Sunday evening.
        #expect(AvalancheOrgProvider.choose(all, zoneID: 2470, day: pacificDay("2026-01-03"))?.id == 177013)
        #expect(AvalancheOrgProvider.choose(all, zoneID: 2470, day: pacificDay("2026-01-04"))?.id == 177092)
        #expect(AvalancheOrgProvider.choose(all, zoneID: 2470, day: pacificDay("2026-01-05"))?.id == 177196)
        #expect(AvalancheOrgProvider.choose(all, zoneID: 2471, day: pacificDay("2026-01-04"))?.id == 177093)
    }

    @Test func aForecastIssuedThatEveningIsTheNextDaysNotThisOnes() throws {
        // Friday the 2nd: Saturday's forecast went out at 7:17 pm Friday. Nothing in the
        // fixture covered Friday's midday, so Friday has no forecast rather than Saturday's.
        #expect(AvalancheOrgProvider.choose(try products(), zoneID: 2470, day: pacificDay("2026-01-02")) == nil)
    }

    @Test func aDayWithOnlyASummaryHasNoForecast() throws {
        // Newberry is forecast on weekends; Monday has the center's general summary only.
        #expect(AvalancheOrgProvider.choose(try products(), zoneID: 2471, day: pacificDay("2026-01-05")) == nil)
    }

    @Test func theDaysOwnRatingIsUsedNotTheOutlook() throws {
        // Saturday's forecast: middle 1 for Saturday, 2 in the outlook for Sunday.
        let day = pacificDay("2026-01-03")
        let listed = try #require(try products().first { $0.id == 177013 })
        let zone = try #require(AvalancheOrgProvider.zone(containing: tumalo, in: try zones()))
        let forecast = try #require(AvalancheOrgProvider.forecast(from: listed, listed: listed, zone: zone, day: day))
        #expect(forecast.danger?.middle == 1)
        #expect(forecast.danger?.upper == 2)
        #expect(forecast.problems.isEmpty)   // the listing has no problems; the full product does
    }

    // MARK: - Wording

    @Test func aspectsReadAsARunWhereTheyAreOne() {
        func text(_ aspects: [String]) -> String? { AvalancheProblem(name: "x", aspects: aspects).aspectText }
        #expect(text(["N", "NE", "E", "SE", "S", "SW", "W", "NW"]) == "all aspects")
        #expect(text(["NW", "N", "NE"].sorted()) == "NW–NE aspects")
        #expect(text(["NE", "E", "SE"]) == "NE–SE aspects")
        #expect(text(["N", "S"]) == "N, S aspects")
        #expect(text(["E"]) == "E aspects")
        #expect(text([]) == nil)
    }

    @Test func aProblemWithoutDetailsIsJustItsName() {
        #expect(AvalancheProblem(name: "Persistent Slab").text == "Persistent slab")
        #expect(AvalancheProblem(name: "Loose Wet", likelihood: "possible", sizes: ["1"],
                                 elevations: ["upper", "middle", "lower"]).text
                == "Loose wet (possible, size 1) on all elevations")
    }

    @Test func noRatingIsNoDanger() {
        #expect(AvalancheDanger(upper: -1, middle: 0, lower: nil) == nil)
        #expect(AvalancheDanger(upper: 4, middle: -1, lower: 2)?.highest == 4)
    }

    @Test func backcountryAvalancheFieldsAreFilledFromTheForecast() {
        let fields = ActivityCatalog.fields(for: .backcountrySkiing)
        #expect(fields.first { $0.id == "backcountrySkiing.avalancheDanger" }?.source == .avalancheDanger)
        #expect(fields.first { $0.id == "backcountrySkiing.avalancheProblems" }?.source == .avalancheProblems)
        // The choice list and the names the forecast gives are the same words.
        if case .choice(let options)? = fields.first(where: { $0.id == "backcountrySkiing.avalancheDanger" })?.kind {
            #expect(options == AvalancheDanger.names)
        } else {
            Issue.record("the danger field is no longer a choice")
        }
    }
}
