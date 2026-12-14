import Foundation

/// The day's activity choice (docs/plan.md, Activity choice, step 2): the model picks from
/// the signals and the rule scores; the top rule guess is the fallback. Never overrides a
/// user's pick (that check lives in `JournalDay.suggestActivity`).
public enum ActivityChooser {
    public struct Choice: Sendable, Equatable {
        public var kind: ActivityKind
        public var reason: String
        /// "rules" or the model id.
        public var decidedBy: String
    }

    static let schema = JSONSchema(name: "activity_choice", root: JSONSchema.object([
        "activity": JSONSchema.string("The day's main activity.", enum: ActivityKind.allCases.map(\.rawValue)),
        "reason": JSONSchema.string("One short clause of evidence, e.g. \"5 h at Coronet Peak and 8 ski laps\"."),
    ]))

    static let instructions = """
    You choose the main activity of a day in a travel journal from evidence about the day. \
    Choose "home" for an ordinary day near home and "travel" for a day away from home, when \
    nothing points clearly to another activity. Choose "backcountrySkiing" over "skiing" when \
    the laps were skinned up rather than ridden up a lift. Base the reason only on \
    the evidence given.
    """

    public static func choose(_ signals: DaySignals, using chain: ResearchModelChain?) async -> Choice? {
        let guesses = ActivityInference.guesses(signals)
        guard let top = guesses.first else { return nil }
        let fallback = Choice(kind: top.kind, reason: top.reasons.filter { $0 != "default" }.prefix(2).joined(separator: "; "),
                              decidedBy: "rules")
        guard let chain else { return fallback }

        var lines = ["Date: \(signals.date.formatted(date: .complete, time: .omitted))"]
        if !signals.visits.isEmpty {
            lines.append("Stops: " + signals.visits.map { "\($0.name ?? "unnamed") (\($0.poiCategory ?? "no category"), \(Int($0.durationSeconds / 60)) min)" }.joined(separator: "; "))
        }
        if !signals.motion.isEmpty {
            lines.append("Movement: " + signals.motion.sorted { $0.value > $1.value }.map { "\($0.key.rawValue) \(Int($0.value / 60)) min" }.joined(separator: ", "))
        }
        if let t = signals.track {
            lines.append("Track: \(Int(t.distanceMetres / 1000)) km, \(Int(t.elevationGainMetres)) m climbing, \(t.skiRuns) lift-served ski laps, \(t.tourLaps) skin-and-ski laps (\(Int(t.skinVerticalMetres)) m skinned), average moving speed \(String(format: "%.1f", t.averageMovingSpeedMPS)) m/s")
        }
        if !signals.photoLabels.isEmpty {
            lines.append("Photo contents: " + signals.photoLabels.sorted { $0.value > $1.value }.prefix(10).map(\.key).joined(separator: ", "))
        }
        if !signals.workouts.isEmpty {
            lines.append("Apple Health workouts (recorded by the user): " + signals.workouts.map {
                "\($0.name) \(Int($0.durationSeconds / 60)) min" + ($0.distanceMetres.map { String(format: ", %.1f km", $0 / 1000) } ?? "")
            }.joined(separator: "; "))
        }
        if let away = signals.furthestFromHomeMetres {
            lines.append(away < DayWorthiness.awayMetres ? "Stayed near home" : "Furthest from home: \(Int(away / 1000)) km")
        }
        if let g = signals.nearestGaugeMetres { lines.append("Nearest river gauge: \(Int(g)) m") }
        lines.append("Rule scores: " + guesses.prefix(4).map { "\($0.kind.rawValue) \(String(format: "%.2f", $0.confidence)) (\($0.reasons.joined(separator: ", ")))" }.joined(separator: "; "))

        guard let (data, modelID) = try? await chain.respond(instructions: instructions, prompt: lines.joined(separator: "\n"), schema: schema),
              let raw = try? JSONDecoder().decode([String: String].self, from: data),
              let kind = raw["activity"].flatMap(ActivityKind.init(rawValue:))
        else { return fallback }
        return Choice(kind: kind, reason: raw["reason"] ?? fallback.reason, decidedBy: modelID)
    }
}
