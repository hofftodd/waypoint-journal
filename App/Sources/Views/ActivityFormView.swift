import SwiftUI
import JournalCore

/// Renders any activity's fields from its `FieldSpec`s (docs/plan.md, UI conventions).
/// One control per `FieldKind`; values are stored in SI and shown in the user's units.
/// A value the app filled shows a small badge until the user edits it.
struct ActivityFormView: View {
    let specs: [FieldSpec]
    @Binding var values: FieldValues
    /// Where the day's weather came from, shown under the weather icons.
    var weatherSource: String? = nil

    private var system: MeasurementSystemChoice {
        Locale.current.measurementSystem == .us ? .us : .metric
    }

    private var sections: [(title: String, specs: [FieldSpec])] {
        var order: [String] = []
        var grouped: [String: [FieldSpec]] = [:]
        for spec in specs {
            if grouped[spec.section] == nil { order.append(spec.section) }
            grouped[spec.section, default: []].append(spec)
        }
        return order.map { ($0, grouped[$0]!) }
    }

    var body: some View {
        ForEach(sections, id: \.title) { section in
            Section(section.title) {
                ForEach(section.specs) { spec in
                    row(spec)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ spec: FieldSpec) -> some View {
        let auto = spec.source != .manual && values[spec.id] != nil && !values.userEdited.contains(spec.id)
        switch spec.kind {
        case .text where spec.source == .weatherSummary:
            WeatherPicker(label: spec.label, text: textBinding(spec.id), isAutomatic: auto, source: weatherSource)
        case .text:
            LabeledContent {
                TextField(spec.label, text: textBinding(spec.id), prompt: Text(spec.placeholder ?? ""))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
            } label: { label(spec, auto: auto) }
        case .longText:
            VStack(alignment: .leading, spacing: 4) {
                label(spec, auto: auto)
                TextField(spec.label, text: textBinding(spec.id), prompt: Text(spec.placeholder ?? ""), axis: .vertical)
                    .labelsHidden()
                    .lineLimit(2...8)
            }
        case .number(let unit):
            LabeledContent {
                HStack(spacing: 4) {
                    TextField(spec.label, value: numberBinding(spec.id, unit), format: .number.precision(.fractionLength(0...1)), prompt: Text("—"))
                        .labelsHidden()
                        .multilineTextAlignment(.trailing)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Text(Units.display(0, unit, system: system).symbol)
                        .foregroundStyle(.secondary)
                }
            } label: { label(spec, auto: auto) }
        case .integer:
            LabeledContent {
                TextField(spec.label, value: integerBinding(spec.id), format: .number, prompt: Text("—"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
            } label: { label(spec, auto: auto) }
        case .toggle:
            Toggle(isOn: boolBinding(spec.id)) { label(spec, auto: auto) }
        case .choice(let options):
            Picker(selection: textBinding(spec.id)) {
                Text("—").tag("")
                ForEach(options, id: \.self) { Text($0).tag($0) }
            } label: { label(spec, auto: auto) }
        case .people:
            PeopleField(label: spec.label, people: peopleBinding(spec.id))
        case .catches:
            CatchesField(catches: catchesBinding(spec.id), system: system)
        case .waypoints(let kinds):
            WaypointsField(label: spec.label, kinds: kinds, waypoints: waypointsBinding(spec.id))
        }
    }

    private func label(_ spec: FieldSpec, auto: Bool) -> some View {
        HStack(spacing: 4) {
            Text(spec.label)
            if auto {
                Image(systemName: "sparkles")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Filled in automatically")
            }
        }
    }

    // MARK: Bindings. Every edit goes through `setByUser`, so enrichment won't overwrite it.

    private func textBinding(_ id: String) -> Binding<String> {
        Binding {
            if case .text(let s) = values[id] { s } else { "" }
        } set: {
            values.setByUser(id, $0.isEmpty ? nil : .text($0))
        }
    }

    private func numberBinding(_ id: String, _ unit: UnitKind) -> Binding<Double?> {
        Binding {
            if case .number(let v) = values[id] { Units.display(v, unit, system: system).value } else { nil }
        } set: {
            values.setByUser(id, $0.map { .number(Units.stored(fromDisplay: $0, unit, system: system)) })
        }
    }

    private func integerBinding(_ id: String) -> Binding<Int?> {
        Binding {
            if case .integer(let v) = values[id] { v } else { nil }
        } set: {
            values.setByUser(id, $0.map { .integer($0) })
        }
    }

    private func boolBinding(_ id: String) -> Binding<Bool> {
        Binding {
            if case .bool(let v) = values[id] { v } else { false }
        } set: {
            values.setByUser(id, .bool($0))
        }
    }

    private func peopleBinding(_ id: String) -> Binding<[String]> {
        Binding {
            if case .people(let p) = values[id] { p } else { [] }
        } set: {
            values.setByUser(id, $0.isEmpty ? nil : .people($0))
        }
    }

    private func catchesBinding(_ id: String) -> Binding<[Catch]> {
        Binding {
            if case .catches(let c) = values[id] { c } else { [] }
        } set: {
            values.setByUser(id, $0.isEmpty ? nil : .catches($0))
        }
    }

    private func waypointsBinding(_ id: String) -> Binding<[Waypoint]> {
        Binding {
            if case .waypoints(let w) = values[id] { w } else { [] }
        } set: {
            values.setByUser(id, $0.isEmpty ? nil : .waypoints($0))
        }
    }
}

/// Names separated by commas, shown as a comma list.
private struct PeopleField: View {
    let label: String
    @Binding var people: [String]
    /// What the user typed, kept as is: rebuilding it from the names on every keystroke
    /// dropped a comma the moment it was typed.
    @State private var text = ""

    var body: some View {
        LabeledContent(label) {
            TextField(label, text: $text, prompt: Text("Names, separated by commas"))
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .onAppear { text = people.joined(separator: ", ") }
                .onChange(of: text) { people = Self.names(in: text) }
                .onChange(of: people) {
                    // Changed elsewhere (another device, the AI): show it, unless it's what's typed.
                    if Self.names(in: text) != people { text = people.joined(separator: ", ") }
                }
        }
    }

    static func names(in text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

private struct CatchesField: View {
    @Binding var catches: [Catch]
    let system: MeasurementSystemChoice

    var body: some View {
        ForEach($catches) { $item in
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    TextField("Species", text: $item.species).font(.headline)
                    Toggle("Released", isOn: $item.released).labelsHidden()
                    Image(systemName: item.released ? "arrow.uturn.backward.circle" : "basket")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(item.released ? "Released" : "Kept")
                }
                HStack {
                    TextField("Length", value: Binding {
                        item.lengthCm.map { Units.display($0, .length, system: system).value }
                    } set: {
                        item.lengthCm = $0.map { Units.stored(fromDisplay: $0, .length, system: system) }
                    }, format: .number.precision(.fractionLength(0...1)))
                    Text(Units.display(0, .length, system: system).symbol).foregroundStyle(.secondary)
                    TextField("Fly, lure or bait", text: $item.method)
                }
                .font(.subheadline)
            }
        }
        .onDelete { catches.remove(atOffsets: $0) }
        Button("Add fish", systemImage: "plus.circle") {
            catches.append(Catch(time: .now))
        }
    }
}

private struct WaypointsField: View {
    let label: String
    let kinds: [WaypointKind]
    @Binding var waypoints: [Waypoint]

    var body: some View {
        ForEach($waypoints) { $point in
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: point.kind.symbol)
                    .foregroundStyle(point.isSuggested ? .secondary : .primary)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    TextField(point.kind.title, text: $point.name)
                    if point.kind == .rapid {
                        TextField("Grade", text: $point.grade).font(.subheadline)
                    }
                    TextField("Notes", text: $point.notes, axis: .vertical)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if point.isSuggested {
                    Button("Keep") { point.isSuggested = false }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
        }
        .onDelete { waypoints.remove(atOffsets: $0) }
        Menu {
            ForEach(kinds, id: \.self) { kind in
                Button(kind.title, systemImage: kind.symbol) {
                    waypoints.append(Waypoint(kind: kind, time: .now))
                }
            }
        } label: {
            Label("Add \(label.lowercased())", systemImage: "plus.circle")
        }
    }
}
