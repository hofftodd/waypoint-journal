import Foundation
import Testing
@testable import JournalCore

struct FactFitTests {
    let url = URL(string: "https://www.fs.usda.gov/recarea/deschutes")!
    func fact(_ value: String, number: Double? = nil, unit: UnitKind? = nil, field: String) -> DiscoveredFact {
        DiscoveredFact(label: "x", value: value, number: number, unit: unit, scope: .place, fieldID: field,
                       sourceURL: url, sourceTitle: "Deschutes", quote: value)
    }
    var hiking: [String: FieldSpec] { Dictionary(uniqueKeysWithValues: ActivityCatalog.fields(for: .hiking).map { ($0.id, $0) }) }

    @Test func measuredFieldsTakeNothingFromTheWeb() {
        // What the Training Hike got.
        #expect(FactFit.value(fact("less than 90 days per year", field: "hiking.elevationGain"), for: hiking["hiking.elevationGain"]!) == nil)
        #expect(FactFit.value(fact("assigned to roads open for use by high-clearance vehicles", field: "hiking.movingTime"),
                              for: hiking["hiking.movingTime"]!) == nil)
        #expect(FactFit.value(fact("1200", number: 1200, unit: .elevation, field: "hiking.elevationGain"), for: hiking["hiking.elevationGain"]!) == nil)
    }

    @Test func factsFillFieldsTheyFit() {
        let text = FieldSpec("x.trail", "Trail", .text, section: "S")
        #expect(FactFit.value(fact("River Trail", field: "x.trail"), for: text) == .text("River Trail"))
        #expect(FactFit.value(fact("unknown", field: "x.trail"), for: text) == nil)

        let height = FieldSpec("x.h", "Summit", .number(.elevation), section: "S")
        #expect(FactFit.value(fact("1748 m", number: 1748, unit: .elevation, field: "x.h"), for: height) == .number(1748))
        #expect(FactFit.value(fact("steep", field: "x.h"), for: height) == nil)
        #expect(FactFit.value(fact("5 km", number: 5000, unit: .distance, field: "x.h"), for: height) == nil)

        let grade = FieldSpec("x.g", "Difficulty", .choice(["Easy", "Moderate", "Hard"]), section: "S")
        #expect(FactFit.value(fact("moderate", field: "x.g"), for: grade) == .text("Moderate"))
        #expect(FactFit.value(fact("Easy to moderate", field: "x.g"), for: grade) == nil)
        #expect(FactFit.value(fact("A long day", field: "x.g"), for: grade) == nil)
    }

    @Test func misfitsAreClearedButTheUsersValuesStay() {
        var v = FieldValues(values: [
            "hiking.elevationGain": .text("less than 90 days per year"),
            "hiking.chatHistory": .text("unknown"),
            "hiking.distance": .number(8046.72),
            "hiking.trail": .text("River Trail"),
            "travel.highlight": .text("kept: another activity's field"),
        ], userEdited: ["hiking.distance", "hiking.trail"])
        v.removeMisfits(specs: ActivityCatalog.fields(for: .hiking))
        #expect(v["hiking.elevationGain"] == nil)
        #expect(v["hiking.chatHistory"] == nil)
        #expect(v["hiking.distance"] == .number(8046.72))
        #expect(v["hiking.trail"] == .text("River Trail"))
        #expect(v["travel.highlight"] != nil)
    }
}
