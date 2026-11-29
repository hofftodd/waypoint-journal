import Testing
@testable import JournalCore

struct ActivityCatalogTests {
    @Test func fieldIDsAreUniqueAndPrefixed() {
        for kind in ActivityKind.allCases {
            let ids = ActivityCatalog.fields(for: kind).map(\.id)
            #expect(Set(ids).count == ids.count, "duplicate field id in \(kind)")
            #expect(ids.allSatisfy { $0.hasPrefix("\(kind.rawValue).") })
        }
    }

    @Test func userEditsSurviveEnrichment() {
        var values = FieldValues()
        values.setByUser("fishing.water", .text("Yellowstone"))
        values.setAutomatically("fishing.water", .text("Mill Creek"))
        values.setAutomatically("fishing.flow", .number(150))
        #expect(values["fishing.water"] == .text("Yellowstone"))
        #expect(values["fishing.flow"] == .number(150))
    }

    @Test func unitRoundTrip() {
        let shown = Units.display(20, .temperature, system: .us)
        #expect(abs(shown.value - 68) < 0.001)
        #expect(abs(Units.stored(fromDisplay: 68, .temperature, system: .us) - 20) < 0.001)
        #expect(abs(Units.stored(fromDisplay: Units.display(155, .flow, system: .us).value, .flow, system: .us) - 155) < 0.001)
    }
}
