import SwiftUI
import os
import JournalCore
import JournalStore
import JournalPlatform

/// One day's entry, in the section order fixed in docs/plan.md (UI conventions): the
/// user's writing first, then the map, photos and what the app gathered.
struct DayView: View {
    @Bindable var day: JournalDay
    /// Opens another sidebar item (the trip this day belongs to).
    var select: ((SidebarItem) -> Void)? = nil
    @State private var writing = false
    /// What Apple Health had, or why the update stopped (no location), under the progress.
    @State private var updateNote: String?
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
            updateSection
            header
            entrySection
            DayMapSection(day: day)
            DayPhotosSection(day: day)
            activitySection(day.activity)
            // The night has its own section (NightSection); its form fields would only repeat it.
            ActivityFormView(specs: (ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs)
                                .filter { $0.source != .overnightStop },
                             values: Binding { day.fields } set: { day.fields = $0 },
                             weatherSource: day.conditions.weather.map(\.source).map(Self.describe))
            NightSection(day: day)
            ConditionsSection(conditions: day.conditions)
            DiscoveredFactsSection(facts: Binding { day.discoveredFacts } set: { day.discoveredFacts = $0 })
            if IntelligenceSettings.load().discovery == .askFirst, !day.discoveryApproved, day.coordinate != nil {
                Section {
                    Button("Look up facts about this place", systemImage: "magnifyingglass") {
                        day.discoveryApproved = true
                        model.enrichment.enqueue(for: day)
                    }
                } footer: {
                    Text("Sends the place, activity and date to search sites and the AI model; never your photos or writing.")
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(day.title.isEmpty ? day.date.formatted(.dateTime.weekday(.wide).month().day()) : day.title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $writing) { WriteView(day: day) }
        #else
        .sheet(isPresented: $writing) { WriteView(day: day).frame(minWidth: 720, minHeight: 560) }
        #endif
        #if DEBUG
        .task {
            if ProcessInfo.processInfo.arguments.contains("-openWrite") { writing = true }
            if ProcessInfo.processInfo.arguments.contains("-pressUpdate") { await updateNow() }
        }
        #endif
        // Indoor or not changes what the summary says: switching it redoes the summary.
        .onChange(of: day.isIndoor) { model.enrichment.enqueue(for: day) }
        .toolbar {
            if update?.isActive == true {
                ProgressView().controlSize(.small)
                    .help("Updating with AI")
                    .accessibilityLabel("Updating with AI")
            } else {
                Button("Update with AI", systemImage: "sparkles") { Task { await updateNow() } }
                    .help("Fill in this day again from its track, workouts, photos and online sources")
            }
            NavigationLink { ReadingView(scope: .day(day)) } label: {
                Label("Read", systemImage: "book")
            }
            Button("Write", systemImage: "square.and.pencil") { writing = true }
        }
    }

    /// The day's draft and lookups, now rather than at the next launch: rebuild from the
    /// track, workouts and photos, then rerun weather, places, research and the summary.
    /// Pressing it counts as approval for research when discovery is set to ask first.
    /// "Apple Weather" or "Open-Meteo.com · modelled", for the line under the weather icons.
    static func describe(_ source: DataSource) -> String {
        ([source.providerID == "weatherkit" ? "\u{F8FF} Weather" : source.attribution, source.isModelled ? "modelled" : nil]
            .compactMap { $0 }).joined(separator: " · ")
    }

    static let log = Logger(subsystem: "com.hoffmannet.WaypointJournal", category: "update")

    /// This day's Update with AI, kept by the enrichment runner rather than this view: the
    /// lookups outlast the button's own work (a run already going takes them, the summary
    /// waits for the weather), and the progress stays up when the user comes back to the day.
    private var update: DayUpdate? { model.enrichment.updates[day.id] }

    private func updateNow() async {
        guard update?.isActive != true else { return }
        let enrichment = model.enrichment
        enrichment.beginUpdate(for: day, step: "Reading the day's track, workouts and photos")
        updateNote = nil
        day.discoveryApproved = true
        Self.log.info("update: building draft for \(day.date, privacy: .public)")
        let report = await DraftBuilder(container: model.container, enrichment: enrichment).build(day, force: true)
        let health = Self.describe(report)
        Self.log.info("update: draft built; coordinate \(day.coordinate == nil ? "none" : "set", privacy: .public), online \(enrichment.isOnline, privacy: .public)")
        guard day.coordinate != nil else {
            enrichment.endUpdate(for: day)
            updateNote = (health.map { $0 + " " } ?? "") + "Set the day's location so Waypoint can look up its weather and places."
            return
        }
        updateNote = health
        enrichment.startUpdateLookups(for: day)
        // Returns at once when another run is going; that run picks these tasks up, and the
        // progress row follows them either way.
        if enrichment.isOnlineNow { await enrichment.runDue() }
        Self.log.info("update: runDue returned; still running \(enrichment.running, privacy: .public)")
    }

    /// Top of the entry, so it's in view: a spinner and the step while the update runs,
    /// then how it ended.
    @ViewBuilder private var updateSection: some View {
        if update != nil || updateNote != nil {
            Section {
                if let update {
                    switch update.state {
                    case .working:
                        HStack(spacing: 12) {
                            ProgressView()
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Updating with AI…").font(.subheadline.weight(.semibold))
                                if let step = update.step {
                                    Text(step + "…").font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .accessibilityElement(children: .combine)
                    case .offline:
                        statusLine("Offline. The update finishes when you're back online.", "wifi.slash")
                    case .waitingOnModel(let why):
                        statusLine("Waiting for the AI model to write the summary and research. \(why)", "hourglass")
                    case .failed:
                        statusLine("Some lookups didn't work. Waypoint will try them again later.", "exclamationmark.triangle")
                    case .finished(let at):
                        statusLine("Updated with AI at \(at.formatted(date: .omitted, time: .shortened)).", "checkmark.circle")
                    }
                }
                if let updateNote {
                    statusLine(updateNote, "sparkles")
                }
            }
        }
    }

    private func statusLine(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.footnote).foregroundStyle(.secondary)
    }

    /// One line on what Apple Health had for the day, so a missing workout isn't a mystery.
    static func describe(_ report: DraftBuilder.Report) -> String? {
        guard report.healthChecked else { return nil }
        guard !report.workouts.isEmpty else {
            return "No Apple Health workouts found for this day (if you recorded one, check Settings → Health → Data Access & Devices → Waypoint Journal)."
        }
        let list = report.workouts.map { w in
            var s = "\(w.name), \(Duration.seconds(w.durationSeconds).formatted(.units(allowed: [.hours, .minutes], width: .narrow)))"
            if let d = w.distanceMetres, d > 0 {
                s += ", " + Measurement(value: d, unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .road))
            }
            return s
        }
        return "From Apple Health: " + list.joined(separator: "; ") + "."
    }

    private var header: some View {
        Section {
            FeaturedHeader(photo: day.featuredPhoto)
            TextField("Title", text: Binding { day.title } set: { day.setTitleByUser($0) }, prompt: Text("Title"))
                .labelsHidden()
                .font(.title2.weight(.semibold))
            Text(day.date.formatted(date: .complete, time: .omitted))
                .foregroundStyle(.secondary)
            DayLocationRow(day: day) { model.enrichment.requeue(for: day) }
            if let trip = day.trip {
                Button {
                    select?(.trip(trip.id))
                } label: {
                    Label(trip.path.map { $0.name.isEmpty ? "Untitled trip" : $0.name }.joined(separator: " › "),
                          systemImage: "suitcase")
                        .font(.subheadline)
                }
                .buttonStyle(.borderless)
                .disabled(select == nil)
                .accessibilityHint("Opens the trip")
            }
            if day.activityVisits.contains(where: { !$0.isEnteredByUser }) {
                Text(day.activityVisits.filter { !$0.isEnteredByUser }.map(\.displayName).joined(separator: " · "))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func activitySection(_ activity: ActivityKind) -> some View {
        Section {
            activityPicker(title: "Activity")
            if day.activitySource != .user, let reason = day.activityReason {
                Label {
                    Text("Chosen by \(day.activitySource == .ai ? "on-device AI" : "the app") · \(reason)")
                } icon: {
                    Image(systemName: "sparkles")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            if day.needsActivityConfirmation {
                HStack {
                    Text(ActivityQuestion.question(day)).font(.subheadline)
                    Spacer()
                    Button("Yes") {
                        model.enrichment.answerActivity(for: day)
                    }
                    .buttonStyle(.bordered)
                }
                if day.awaitsActivityAnswer() {
                    Text("The summary and research wait for your answer, so they're written about the right day.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Label("marks what Waypoint filled in. Edit any value to replace it.", systemImage: "sparkles")
        }
    }

    private func activityPicker(title: String) -> some View {
        Picker(title, selection: Binding { day.activity } set: {
            // A summary and research held for the user's answer can go ahead now.
            model.enrichment.answerActivity($0, for: day)
        }) {
            ForEach(ActivityKind.allCases) { kind in
                Label(kind.title, systemImage: kind.symbol).tag(kind)
            }
        }
    }

    private var entrySection: some View {
        Section("Journal") {
            Button { writing = true } label: {
                if day.entryPlainText.isEmpty {
                    Label(Calendar.current.isDateInToday(day.date) ? "Write about today" : "Write about this day",
                          systemImage: "pencil.line")
                } else {
                    MarkdownText(day.entryMarkdown, lineLimit: 8)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(.primary)
                }
            }
            .buttonStyle(.plain)
            if !day.summary.isEmpty {
                Text(day.summary)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .italic()
            }
        }
    }
}

/// River and snow readings and the avalanche forecast, with their sources. Read-only here; field values carry edits.
private struct ConditionsSection: View {
    let conditions: ConditionsSnapshot
    private var system: MeasurementSystemChoice { Locale.current.measurementSystem == .us ? .us : .metric }

    var body: some View {
        // Weather lives in the day's fields (with its source under the icons); this is the river,
        // the snow and the avalanche forecast.
        if conditions.water != nil || conditions.snow != nil || conditions.avalanche != nil {
            Section {
                if let water = conditions.water {
                    if let flow = water.flow { LabeledContent("Flow", value: measure(flow.mean, .flow)) }
                    if let temp = water.temperature { LabeledContent("Water", value: measure(temp.mean, .temperature)) }
                    if let stage = water.stage { LabeledContent("Gauge height", value: measure(stage.mean, .stage)) }
                    source(water.source)
                }
                if let snow = conditions.snow {
                    if let new = snow.newSnow24hCm { LabeledContent("New snow", value: measure(new, .snowDepth)) }
                    if let depth = snow.depthCm { LabeledContent("Snow depth", value: measure(depth, .snowDepth)) }
                    source(snow.source)
                }
                if let avalanche = conditions.avalanche {
                    AvalancheRows(forecast: avalanche)
                }
            } header: {
                Text("Conditions")
            } footer: {
                Text("As recorded by the sources. To correct the day's values, edit the fields above.")
            }
        }
    }

    private func measure(_ value: Double, _ kind: UnitKind) -> String {
        let shown = Units.display(value, kind, system: system)
        return "\(shown.value.formatted(.number.precision(.fractionLength(0...1)))) \(shown.symbol)"
    }

    private func source(_ s: DataSource) -> some View {
        Text([s.stationName, s.attribution, s.isModelled ? "modelled" : nil].compactMap { $0 }.joined(separator: " · "))
            .font(.caption)
            .foregroundStyle(.secondary)
    }
}

/// The day's avalanche forecast as its center issued it: the danger by elevation band, the
/// problems, the bottom line, and a link to the zone's forecast page.
private struct AvalancheRows: View {
    let forecast: AvalancheForecast

    var body: some View {
        if let danger = forecast.danger {
            LabeledContent("Avalanche danger", value: AvalancheDanger.name(danger.highest))
            Text(danger.byBand.prefix(1).uppercased() + danger.byBand.dropFirst())
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        ForEach(forecast.problems, id: \.self) { problem in
            Text(problem.text).font(.callout)
        }
        if let bottomLine = forecast.bottomLine {
            Text(bottomLine).font(.callout).foregroundStyle(.secondary)
        }
        let credit = [forecast.zoneName, forecast.centerName].joined(separator: " · ")
        if let url = forecast.url {
            Link(credit, destination: url).font(.caption)
        } else {
            Text(credit).font(.caption).foregroundStyle(.secondary)
        }
    }
}

/// Facts the research step found. Each can be kept or dismissed; sources are one tap away.
private struct DiscoveredFactsSection: View {
    @Binding var facts: [DiscoveredFact]

    var body: some View {
        let visible = facts.indices.filter { facts[$0].status != .dismissed }
        if !visible.isEmpty {
            Section {
                ForEach(visible, id: \.self) { i in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(facts[i].label, value: facts[i].value)
                        HStack {
                            Link(facts[i].sourceTitle, destination: facts[i].sourceURL)
                                .font(.caption)
                            Spacer()
                            if facts[i].status == .suggested {
                                Button("Dismiss") { facts[i].status = .dismissed }
                                Button("Keep") { facts[i].status = .accepted }
                            }
                        }
                        .buttonStyle(.borderless)
                        .font(.caption)
                    }
                }
            } header: {
                Label("Found about this place", systemImage: "magnifyingglass")
            }
        }
    }
}
