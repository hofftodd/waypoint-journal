import SwiftUI
import JournalCore
import JournalStore

/// A day's weather as small multicolor icons (docs/plan.md, UI conventions → Weather).
struct WeatherIcons: View {
    let kinds: [WeatherKind]
    var size: Font = .body

    var body: some View {
        HStack(spacing: 4) {
            ForEach(kinds, id: \.self) { kind in
                Image(systemName: kind.symbol)
                    .symbolRenderingMode(.multicolor)
                    .font(size)
                    .help(kind.title)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(WeatherKind.text(for: kinds))
    }
}

/// The Weather field: tap the icons that fit the day; several can be on (rain and wind).
/// Stored as text (`WeatherKind.text`), so what WeatherKit filled in shows up selected.
struct WeatherPicker: View {
    let label: String
    @Binding var text: String
    let isAutomatic: Bool
    var source: String? = nil

    private var selected: [WeatherKind] { WeatherKind.kinds(in: text) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label)
                if isAutomatic {
                    Image(systemName: "sparkles").font(.caption).foregroundStyle(.secondary)
                        .accessibilityLabel("Filled in automatically")
                }
                Spacer()
                if !selected.isEmpty {
                    Text(WeatherKind.text(for: selected)).font(.callout).foregroundStyle(.secondary)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(WeatherKind.allCases, id: \.self) { kind in
                        let on = selected.contains(kind)
                        Button { toggle(kind) } label: {
                            Image(systemName: kind.symbol)
                                .symbolRenderingMode(on ? .multicolor : .monochrome)
                                .font(.title3)
                                .foregroundStyle(on ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                                .frame(width: 44, height: 40)
                                .background(on ? AnyShapeStyle(.tint.opacity(0.18)) : AnyShapeStyle(.clear),
                                            in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)))
                        }
                        .buttonStyle(.plain)
                        .help(kind.title)
                        .accessibilityLabel(kind.title)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            if let source {
                Text("From \(source). High, low and wind below are editable.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func toggle(_ kind: WeatherKind) {
        var kinds = selected
        if let i = kinds.firstIndex(of: kind) { kinds.remove(at: i) } else { kinds.append(kind) }
        // Keep the canonical order so the icons read the same everywhere.
        text = WeatherKind.text(for: WeatherKind.allCases.filter(kinds.contains))
    }
}

extension JournalDay {
    /// The weather to show: the Weather field (the user's pick wins), else WeatherKit's
    /// description.
    var weatherKinds: [WeatherKind] {
        let fieldIDs = (ActivityCatalog.fields(for: activity) + extraFieldSpecs)
            .filter { $0.source == .weatherSummary }.map(\.id)
        for id in fieldIDs {
            if case .text(let text)? = fields[id] {
                let kinds = WeatherKind.kinds(in: text)
                if !kinds.isEmpty { return kinds }
            }
        }
        guard let w = conditions.weather else { return [] }
        return WeatherKind.kinds(condition: w.condition, windKph: w.windKph)
    }
}
