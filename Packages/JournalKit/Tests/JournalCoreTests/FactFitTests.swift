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
        // Fields research suggested itself (".extra." ids) are its own to fill.
        let text = FieldSpec("hiking.extra.trailhead", "Trailhead", .text, section: "S")
        #expect(FactFit.value(fact("River Trail", field: "hiking.extra.trailhead"), for: text) == .text("River Trail"))
        #expect(FactFit.value(fact("unknown", field: "hiking.extra.trailhead"), for: text) == nil)

        let height = FieldSpec("hiking.extra.summit", "Summit", .number(.elevation), section: "S")
        #expect(FactFit.value(fact("1748 m", number: 1748, unit: .elevation, field: "hiking.extra.summit"), for: height) == .number(1748))
        #expect(FactFit.value(fact("steep", field: "hiking.extra.summit"), for: height) == nil)
        #expect(FactFit.value(fact("5 km", number: 5000, unit: .distance, field: "hiking.extra.summit"), for: height) == nil)

        let grade = FieldSpec("hiking.extra.rating", "Difficulty", .choice(["Easy", "Moderate", "Hard"]), section: "S")
        #expect(FactFit.value(fact("moderate", field: "hiking.extra.rating"), for: grade) == .text("Moderate"))
        #expect(FactFit.value(fact("Easy to moderate", field: "hiking.extra.rating"), for: grade) == nil)
        #expect(FactFit.value(fact("A long day", field: "hiking.extra.rating"), for: grade) == nil)
    }

    @Test func researchOnlyFillsFieldsAboutThePlace() {
        func spec(_ id: String, _ kind: ActivityKind) -> FieldSpec { ActivityCatalog.fields(for: kind).first { $0.id == id }! }
        // The place: what kind of water, the river's name, its grade.
        #expect(FactFit.value(fact("River", field: "fishing.waterType"), for: spec("fishing.waterType", .fishing)) == .text("River"))
        #expect(FactFit.value(fact("Deschutes River", field: "fishing.water"), for: spec("fishing.water", .fishing)) == .text("Deschutes River"))
        #expect(FactFit.value(fact("III", field: "rafting.grade"), for: spec("rafting.grade", .rafting)) == .text("III"))
        // A name field takes a name, not a sentence about the place.
        #expect(FactFit.value(fact("Diversions reduce river flow April through October", field: "fishing.water"), for: spec("fishing.water", .fishing)) == nil)
        #expect(FactFit.value(fact("Wild and Scenic lower Rogue River (\"wild\" stretch)", field: "rafting.river"), for: spec("rafting.river", .rafting)) == nil)
        // The traveller's day: what they saw, did and thought. Haiku filled all of these.
        #expect(FactFit.value(fact("Disc golf", field: "travel.highlight"), for: spec("travel.highlight", .travel)) == nil)
        #expect(FactFit.value(fact("Flight", field: "travel.transport"), for: spec("travel.transport", .travel)) == nil)
        #expect(FactFit.value(fact("Salmonflies, May to mid-June", field: "fishing.hatch"), for: spec("fishing.hatch", .fishing)) == nil)
        #expect(FactFit.value(fact("Columbia River redband trout", field: "hiking.wildlife"), for: spec("hiking.wildlife", .hiking)) == nil)
        #expect(FactFit.value(fact("Special permits required on Tribal lands", field: "hiking.notes"), for: spec("hiking.notes", .hiking)) == nil)
    }

    @Test func whatOlderBuildsResearchedIntoExperienceFieldsIsCleared() {
        var v = FieldValues(values: [
            "travel.highlight": .text("Disc golf"),
            "travel.transport": .text("Flight"),
            "travel.notes": .text("mine"),
        ], userEdited: ["travel.notes"])
        v.removeMisfits(specs: ActivityCatalog.fields(for: .travel))
        #expect(v["travel.highlight"] == nil)
        #expect(v["travel.transport"] == nil)
        #expect(v["travel.notes"] == .text("mine"))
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
