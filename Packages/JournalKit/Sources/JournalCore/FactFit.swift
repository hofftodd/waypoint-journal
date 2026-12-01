import Foundation

public extension FieldSource {
    /// Measured on the day (track, watch, weather, gauges, the day's own places): a web page
    /// about the place can't know it, so research never fills these.
    var isMeasured: Bool {
        switch self {
        case .manual, .waterBody, .gaugeName, .snowStation: false
        default: true
        }
    }
}

public extension FieldKind {
    /// Whether research can fill this kind of field with a single fact.
    var takesAFact: Bool {
        switch self {
        case .text, .longText, .number, .integer, .choice: true
        case .toggle, .people, .catches, .waypoints: false
        }
    }

    /// Whether `value` is the right type for this field.
    func accepts(_ value: FieldValue) -> Bool {
        switch (self, value) {
        case (.text, .text), (.longText, .text), (.choice, .text): true
        case (.number, .number), (.number, .integer), (.integer, .integer), (.integer, .number): true
        case (.toggle, .bool), (.people, .people), (.catches, .catches), (.waypoints, .waypoints): true
        default: false
        }
    }
}

/// Turns a researched fact into a value for the field it names, or nil when it doesn't fit
/// (docs/plan.md, Discovery → Apply). A model once filled "Elevation gain" with "less than
/// 90 days per year": number fields take numbers, choices take one of their choices, and
/// measured fields take nothing from the web.
public enum FactFit {
    static let empty: Set<String> = ["", "unknown", "n/a", "na", "none", "not specified", "not found", "not available", "-", "?"]

    public static func value(_ fact: DiscoveredFact, for spec: FieldSpec) -> FieldValue? {
        guard !spec.source.isMeasured, spec.kind.takesAFact else { return nil }
        let text = fact.value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !empty.contains(text.lowercased()) else { return nil }
        switch spec.kind {
        case .text, .longText:
            return .text(text)
        case .number(let unit):
            guard let n = fact.number ?? Double(text), n.isFinite else { return nil }
            if let factUnit = fact.unit, unit != .none, factUnit != unit { return nil }
            return .number(n)
        case .integer:
            guard let n = fact.number ?? Double(text), n.isFinite, abs(n) < 1e9 else { return nil }
            return .integer(Int(n.rounded()))
        case .choice(let options):
            let lower = text.lowercased()
            if let exact = options.first(where: { $0.lowercased() == lower }) { return .text(exact) }
            let partial = options.filter { lower.contains($0.lowercased()) }
            return partial.count == 1 ? .text(partial[0]) : nil
        default:
            return nil
        }
    }
}

public extension FieldValues {
    /// Drops values that don't belong: the wrong type for their field, or a field no
    /// activity has. Only values the user didn't type; theirs are left alone.
    mutating func removeMisfits(specs: [FieldSpec]) {
        let byID = Dictionary(specs.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let known = Set(ActivityKind.allCases.flatMap { ActivityCatalog.fields(for: $0).map(\.id) }).union(byID.keys)
        for (id, value) in values where !userEdited.contains(id) {
            if !known.contains(id) || !(byID[id].map { $0.kind.accepts(value) } ?? true) {
                values[id] = nil
            }
        }
    }
}
