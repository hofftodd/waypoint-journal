import SwiftUI
import JournalCore
import JournalStore

/// What a reading view shows (docs/plan.md, Reading mode).
enum ReadingScope {
    case day(JournalDay)
    case trip(Trip)
    /// Every day of one activity across trips, newest first: a fishing log, a ski log.
    case log(ActivityKind, [JournalDay])

    var days: [JournalDay] {
        switch self {
        case .day(let day): [day]
        case .trip(let trip): trip.allDays
        case .log(let kind, let days): days.filter { $0.activity == kind }.sorted { $0.date > $1.date }
        }
    }

    var title: String {
        switch self {
        case .day(let day): day.title.isEmpty ? day.date.formatted(date: .long, time: .omitted) : day.title
        case .trip(let trip): trip.name
        case .log(let kind, _): "\(kind.title) log"
        }
    }
}

/// The journal typeset for reading. The same views render the PDF (`ReadingPDF`).
struct ReadingView: View {
    let scope: ReadingScope
    @State private var pdfURL: URL?
    @State private var makingPDF = false
    @State private var pdfError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 48) {
                ReadingTitleBlock(scope: scope)
                if case .trip(let trip) = scope {
                    ReadingTripBody(trip: trip, depth: 0)
                } else {
                    ForEach(scope.days) { day in
                        ReadingDayView(day: day)
                        Divider()
                    }
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle(scope.title)
        .toolbar {
            if let pdfURL {
                ShareLink(item: pdfURL) { Label("Share or print PDF", systemImage: "square.and.arrow.up") }
            } else if makingPDF {
                ProgressView().controlSize(.small)
            } else {
                Button("Make PDF", systemImage: "doc.richtext") { makePDF() }
            }
        }
        .alert("Couldn't make the PDF", isPresented: Binding { pdfError != nil } set: { if !$0 { pdfError = nil } }) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(pdfError ?? "")
        }
    }

    /// Rendering is on the main actor; yield first so the progress indicator shows.
    private func makePDF() {
        makingPDF = true
        Task {
            await Task.yield()
            do { pdfURL = try ReadingPDF.render(scope) } catch { pdfError = error.localizedDescription }
            makingPDF = false
        }
    }
}

struct ReadingTitleBlock: View {
    let scope: ReadingScope

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .trip(let trip) = scope,
               let image = FocusedImage(trip.featuredPhoto, large: true) {
                HeaderFrame(maxHeight: 420) { image }
            }
            Text(scope.title)
                .font(.largeTitle.weight(.semibold))
                .fontDesign(.serif)
            if let first = scope.days.first?.date, let last = scope.days.last?.date, scope.days.count > 1 {
                Text("\(first.formatted(date: .long, time: .omitted)) – \(last.formatted(date: .long, time: .omitted))")
                    .foregroundStyle(.secondary)
            }
            if case .log(.fishing, _) = scope {
                FishingTotals(days: scope.days)
            } else if scope.days.count > 1 {
                TripTotals(days: scope.days)
            }
        }
    }
}

/// A trip's writing, then its days and sub-trips in date order, sub-trips with headings.
struct ReadingTripBody: View {
    let trip: Trip
    let depth: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 40) {
            if !trip.entryPlainText.isEmpty {
                MarkdownText(trip.entryMarkdown).font(.body)
            }
            ForEach(SidebarRow.children(of: trip)) { row in
                switch row {
                case .day(let day):
                    ReadingDayView(day: day)
                    Divider()
                case .trip(let sub):
                    VStack(alignment: .leading, spacing: 8) {
                        if let image = FocusedImage(sub.featuredPhoto, large: true) {
                            HeaderFrame(maxHeight: 300) { image }
                        }
                        Label(sub.name, systemImage: sub.activity?.symbol ?? "suitcase")
                            .font(depth == 0 ? .title.weight(.semibold) : .title2.weight(.semibold))
                            .fontDesign(.serif)
                        if let span = sub.span {
                            Text("\(span.start.formatted(date: .long, time: .omitted)) – \(span.end.formatted(date: .long, time: .omitted)) · \(sub.plannedDayCount ?? sub.allDays.count) days")
                                .foregroundStyle(.secondary)
                        }
                    }
                    ReadingTripBody(trip: sub, depth: depth + 1)
                }
            }
        }
    }
}

/// One day: photo, title, place line, the user's words, photos, then the facts.
struct ReadingDayView: View {
    let day: JournalDay
    private var system: MeasurementSystemChoice { Locale.current.measurementSystem == .us ? .us : .metric }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            heading
            entry
            photoGrid
            factsBlock
        }
    }

    /// The day in pieces for print, each kept whole on a page (`ReadingPDF`), with the gap
    /// above each. On one long sheet cut every 9 inches, photos were cut in half, captions
    /// split from their photos and lines of writing cut through.
    func printBlocks(width: CGFloat) -> [(view: AnyView, gap: CGFloat)] {
        var blocks: [(AnyView, CGFloat)] = [(AnyView(VStack(alignment: .leading, spacing: 16) { heading }), 16)]
        if !day.entryPlainText.isEmpty {
            for (index, paragraph) in MarkdownText.printBlocks(day.entryMarkdown).enumerated() { blocks.append((paragraph, index == 0 ? 16 : 10)) }
        } else if !day.summary.isEmpty {
            blocks.append((AnyView(entry), 16))
        }
        let photos = shownPhotos
        for photo in photos.filter(\.isImportant) {
            if let whole = WholePhoto(photo, large: true, maxHeight: Self.starredMaxHeight) { blocks.append((AnyView(whole), 16)) }
        }
        // The same rows as on screen, a row to a block; print gets the sharper rendition.
        let rest = photos.filter { !$0.isImportant }.compactMap { WholePhoto($0, large: true) }
        for (index, row) in PhotoRows.rows(aspects: rest.map { Double($0.aspect) }, width: width).enumerated() {
            blocks.append((AnyView(HStack(alignment: .top, spacing: 8) {
                ForEach(row, id: \.index) { item in rest[item.index].frame(width: item.width) }
            }.frame(maxWidth: .infinity, alignment: .leading)), index == 0 ? 16 : 8))
        }
        if !factRows.isEmpty { blocks.append((AnyView(VStack(alignment: .leading, spacing: 16) { factsBlock }), 16)) }
        return blocks
    }

    @ViewBuilder
    private var heading: some View {
            if let image = FocusedImage(day.featuredPhoto, large: true) {
                HeaderFrame(maxHeight: 360) { image }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(day.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year()).uppercased())
                    .font(.caption.weight(.semibold)).tracking(1.5)
                    .foregroundStyle(.secondary)
                Text(day.title.isEmpty ? day.activity.title : day.title)
                    .font(.title.weight(.semibold)).fontDesign(.serif)
                if !PlaceNames.places(day.activityVisits.compactMap(\.name)).isEmpty {
                    Text(PlaceNames.places(day.activityVisits.compactMap(\.name)).joined(separator: " · "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if !day.weatherKinds.isEmpty {
                    HStack(spacing: 8) {
                        WeatherIcons(kinds: day.weatherKinds, size: .title3)
                        if let w = day.conditions.weather, let high = w.highC {
                            Text([high, w.lowC].compactMap { $0 }
                                .map { Units.display($0, .temperature, system: system) }
                                .map { "\($0.value.formatted(.number.precision(.fractionLength(0)))) \($0.symbol)" }
                                .joined(separator: " / "))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
            }
    }

    @ViewBuilder
    private var entry: some View {
            if !day.entryPlainText.isEmpty {
                MarkdownText(day.entryMarkdown)
                    .font(.body)
            } else if !day.summary.isEmpty {
                Text(day.summary)
                    .font(.body).fontDesign(.serif).italic().lineSpacing(6)
            }
    }

    /// The featured photo isn't repeated below.
    private var shownPhotos: [JournalPhoto] {
        day.sortedPhotos.filter { $0.accepted && $0.id != day.featuredPhoto?.id }
    }

    /// A starred photo is as wide as the page unless that would make it taller than this.
    private static let starredMaxHeight: CGFloat = 520

    /// Starred photos on their own, the rest in rows, all at their own shapes with nothing
    /// cropped (`PhotoRows`); the featured photo isn't repeated.
    @ViewBuilder
    private var photoGrid: some View {
        let photos = shownPhotos
        ForEach(photos.filter(\.isImportant)) { photo in
            WholePhoto(photo, large: true, maxHeight: Self.starredMaxHeight)
        }
        let rest = photos.filter { !$0.isImportant }.compactMap { WholePhoto($0, large: false) }
        if !rest.isEmpty { PhotoRowsView(photos: rest) }
    }

    /// Only fields with values, as a two-column list; pins and catches as short lines.
    /// Label and value for every field with something in it, then where the night was spent
    /// (the night's own section, not a field: see DayView).
    private var factRows: [(String, String)] {
        let specs = (ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs).filter { $0.source != .overnightStop }
        var rows: [(String, String)] = specs.compactMap { spec in
            guard let value = day.fields[spec.id], let text = ReadingFormat.text(value, kind: spec.kind, system: system) else { return nil }
            return (spec.label, text)
        }
        if let night = day.overnight, night.confidence >= .named || !night.waypoint.name.isEmpty {
            let w = night.waypoint
            let name = w.name.isEmpty ? w.kind.title : "\(w.name) (\(w.kind.title.lowercased()))"
            rows.append(("Night", [name, w.notes.isEmpty ? nil : w.notes].compactMap { $0 }.joined(separator: ". ")))
        }
        return rows
    }

    @ViewBuilder
    private var factsBlock: some View {
        let rows = factRows
        if !rows.isEmpty {
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 6) {
                ForEach(rows, id: \.0) { row in
                    GridRow {
                        Text(row.0).foregroundStyle(.secondary)
                        Text(row.1)
                    }
                }
            }
            .font(.callout)
            .padding(.top, 8)
        }
        let sources = [day.conditions.weather?.source, day.conditions.water?.source, day.conditions.snow?.source,
                       day.conditions.avalanche?.source].compactMap { $0 }
        if !sources.isEmpty {
            Text("Sources: " + sources.map { [$0.stationName, $0.attribution].compactMap { $0 }.joined(separator: ", ") }.joined(separator: "; "))
                .font(.caption2).foregroundStyle(.tertiary)
        }
    }
}

/// Days, distance, climbing and nights out across a trip or log.
private struct TripTotals: View {
    let days: [JournalDay]
    private var system: MeasurementSystemChoice { Locale.current.measurementSystem == .us ? .us : .metric }

    /// A field the user corrected wins over the track summary.
    private func total(_ source: FieldSource, track: (TrackSummary) -> Double) -> Double {
        days.map { day in
            let specs = ActivityCatalog.fields(for: day.activity).filter { $0.source == source }
            for spec in specs { if case .number(let v)? = day.fields[spec.id] { return v } }
            return day.trackSummary.map(track) ?? 0
        }.reduce(0, +)
    }

    var body: some View {
        let distance = total(.trackDistance) { $0.distanceMetres }
        let climb = total(.elevationGain) { $0.elevationGainMetres }
        let nights = days.filter { $0.overnight != nil }.count
        HStack(spacing: 24) {
            stat("\(days.count)", "days")
            if distance > 0 { stat(measure(distance, .distance), "travelled") }
            if climb > 0 { stat(measure(climb, .elevation), "climbed") }
            if nights > 0 { stat("\(nights)", nights == 1 ? "night out" : "nights out") }
        }
        .padding(.top, 8)
    }

    private func measure(_ value: Double, _ kind: UnitKind) -> String {
        let shown = Units.display(value, kind, system: system)
        return "\(shown.value.formatted(.number.precision(.fractionLength(0)))) \(shown.symbol)"
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Days, fish and species across a fishing log.
private struct FishingTotals: View {
    let days: [JournalDay]

    var body: some View {
        let catches = days.flatMap { day -> [Catch] in
            if case .catches(let c) = day.fields["fishing.catches"] { c } else { [] }
        }
        let species = Dictionary(grouping: catches.filter { !$0.species.isEmpty }, by: \.species)
            .map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
        HStack(spacing: 24) {
            stat("\(days.count)", "days")
            stat("\(catches.count)", "fish")
            stat("\(species.count)", "species")
        }
        .padding(.top, 8)
        if !species.isEmpty {
            Text(species.map { "\($0.0) \($0.1)" }.joined(separator: " · "))
                .font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading) {
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
    }
}

enum ReadingFormat {
    static func text(_ value: FieldValue, kind: FieldKind, system: MeasurementSystemChoice) -> String? {
        switch value {
        case .text(let s): return s.isEmpty ? nil : s
        case .integer(let i): return "\(i)"
        case .bool(let b): return b ? "Yes" : "No"
        case .people(let p): return p.isEmpty ? nil : p.formatted(.list(type: .and))
        case .number(let v):
            guard case .number(let unit) = kind else { return v.formatted() }
            if unit == .duration {
                return Duration.seconds(v).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
            }
            let shown = Units.display(v, unit, system: system)
            return "\(shown.value.formatted(.number.precision(.fractionLength(0...1)))) \(shown.symbol)"
        case .catches(let c):
            guard !c.isEmpty else { return nil }
            return c.map { item in
                [item.species.isEmpty ? "Fish" : item.species,
                 item.lengthCm.map { let d = Units.display($0, .length, system: system); return "\(d.value.formatted(.number.precision(.fractionLength(0)))) \(d.symbol)" },
                 item.method.isEmpty ? nil : "on \(item.method)",
                 item.released ? nil : "kept"].compactMap { $0 }.joined(separator: " ")
            }.joined(separator: "\n")
        case .waypoints(let w):
            let confirmed = w.filter { !$0.isSuggested }
            guard !confirmed.isEmpty else { return nil }
            return confirmed.map { p in
                [p.name.isEmpty ? p.kind.title : p.name, p.grade.isEmpty ? nil : "(\(p.grade))", p.notes.isEmpty ? nil : "– \(p.notes)"]
                    .compactMap { $0 }.joined(separator: " ")
            }.joined(separator: "\n")
        }
    }
}
