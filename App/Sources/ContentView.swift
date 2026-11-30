import SwiftUI
import SwiftData
import JournalCore
import JournalStore

enum SidebarItem: Hashable {
    case trip(UUID)
    case day(UUID)
    /// Every day of one activity, typeset: the fishing log, the ski log.
    case log(ActivityKind)
}

/// Sidebar tree of trips, sub-trips and days (docs/plan.md, Organisation), and the selection.
struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<Trip> { $0.parent == nil }, sort: \Trip.startDate, order: .reverse) private var rootTrips: [Trip]
    @Query(sort: \JournalDay.date, order: .reverse) private var allDays: [JournalDay]
    @Query private var allTrips: [Trip]
    @State private var selection: SidebarItem?
    @State private var showingSettings = false
    @State private var pendingDelete: SidebarRow?
    @State private var search = ""

    /// Activities with days to make a log of (travel days aren't a log).
    private var logKinds: [ActivityKind] {
        let used = Set(allDays.map(\.activity))
        return ActivityKind.allCases.filter { $0 != .travel && $0 != .home && used.contains($0) }
    }

    /// Days whose title, writing, places or activity contain every word searched for.
    private var searchResults: [JournalDay] {
        let words = search.lowercased().split(separator: " ").map(String.init)
        return allDays.filter { day in
            let haystack = ([day.title, day.entryPlainText, day.summary, day.activity.title, day.trip?.name ?? "",
                             day.overnight?.waypoint.name ?? ""] + day.sortedVisits.compactMap(\.name))
                .joined(separator: " ").lowercased()
            return words.allSatisfy(haystack.contains)
        }
    }

    /// Top-level trips and loose days, newest first.
    private var topLevel: [SidebarRow] {
        let trips = rootTrips.map { SidebarRow.trip($0) }
        let days = allDays.filter { $0.trip == nil }.map { SidebarRow.day($0) }
        return (trips + days).sorted { $0.sortDate > $1.sortDate }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                NeedsYouView { selection = $0 }
                if !search.isEmpty {
                    Section(searchResults.isEmpty ? "No matches" : "\(searchResults.count) found") {
                        ForEach(searchResults) { day in
                            SidebarRowView(row: .day(day), delete: { pendingDelete = $0 })
                        }
                    }
                } else {
                    ForEach(topLevel) { row in
                        SidebarRowView(row: row, delete: { pendingDelete = $0 })
                    }
                    if !logKinds.isEmpty {
                        Section("Logs") {
                            ForEach(logKinds) { kind in
                                Label("\(kind.title) log", systemImage: kind.symbol).tag(SidebarItem.log(kind))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Journal")
            .searchable(text: $search, placement: .sidebar, prompt: "Search days")
            .navigationSplitViewColumnWidth(min: 220, ideal: 270)
            .safeAreaInset(edge: .bottom, spacing: 0) { SyncStatusLine() }
            .onReceive(NotificationCenter.default.publisher(for: .newDay)) { _ in addToday() }
            .onReceive(NotificationCenter.default.publisher(for: .newTrip)) { _ in addTrip() }
            .toolbar {
                #if os(iOS)
                Button("Settings", systemImage: "gear") { showingSettings = true }
                #endif
                RecordingControls()
                Menu {
                    Button("Today", systemImage: "calendar", action: addToday)
                    Button("New trip", systemImage: "suitcase", action: addTrip)
                } label: {
                    Label("New", systemImage: "square.and.pencil")
                }
            }
        } detail: {
            // Its own stack, so Read (and other pushes) get a Back button; reset per selection.
            NavigationStack {
                Group {
                    switch selection {
                    case .day(let id):
                        if let day = allDays.first(where: { $0.id == id }) { DayView(day: day, select: { selection = $0 }) }
                    case .trip(let id):
                        if let trip = allTrips.first(where: { $0.id == id }) { TripView(trip: trip, select: { selection = $0 }) }
                    case .log(let kind):
                        ReadingView(scope: .log(kind, allDays))
                    case nil:
                        ContentUnavailableView("Nothing selected", systemImage: "book.closed",
                                               description: Text(allDays.isEmpty ? "Waypoint drafts today on its own. Or choose New › Today to start writing." : "Choose a day or trip."))
                    }
                }
                .toolbar {
                    if let row = selectedRow {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Delete", systemImage: "trash", role: .destructive) { pendingDelete = row }
                        }
                    }
                }
            }
            .id(selection)
        }
        .confirmationDialog(deleteTitle, isPresented: Binding { pendingDelete != nil } set: { if !$0 { pendingDelete = nil } },
                            titleVisibility: .visible, presenting: pendingDelete) { row in
            switch row {
            case .day(let day):
                Button("Delete Day", role: .destructive) { deleteDay(day) }
            case .trip(let trip):
                if trip.allDays.isEmpty {
                    Button("Delete Trip", role: .destructive) { deleteTrip(trip, keepingDays: true) }
                } else {
                    Button("Delete Trip, Keep Its Days") { deleteTrip(trip, keepingDays: true) }
                    Button("Delete Trip and Its \(trip.allDays.count) Days", role: .destructive) { deleteTrip(trip, keepingDays: false) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { row in
            switch row {
            case .day: Text("Its writing, photos and details are deleted on all your devices. This can't be undone.")
            case .trip(let trip):
                Text(trip.allDays.isEmpty
                     ? "This can't be undone."
                     : "Kept days move out of the trip. Deleted days are removed on all your devices. This can't be undone.")
            }
        }
        #if DEBUG
        // `-selectNewest` selects the newest day; `-openWrite` also opens its writer; `-selectTrip`
        // the newest trip. For screenshots.
        .task {
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-openWrite") || args.contains("-selectNewest") {
                if allDays.isEmpty { addToday() } else { selection = .day(allDays[0].id) }
            }
            if args.contains("-selectTrip"), let trip = rootTrips.first { selection = .trip(trip.id) }
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: Binding { !model.onboarded } set: { _ in }) { OnboardingView() }
        #else
        .sheet(isPresented: Binding { !model.onboarded } set: { _ in }) { OnboardingView().frame(width: 600, height: 640) }
        #endif
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView()
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { showingSettings = false } }
                    }
            }
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 600)
            #endif
        }
    }

    private var selectedRow: SidebarRow? {
        switch selection {
        case .day(let id): allDays.first { $0.id == id }.map(SidebarRow.day)
        case .trip(let id): allTrips.first { $0.id == id }.map(SidebarRow.trip)
        case .log, nil: nil
        }
    }

    private var deleteTitle: String {
        switch pendingDelete {
        case .day(let day): "Delete \(day.title.isEmpty ? day.date.formatted(date: .abbreviated, time: .omitted) : day.title)?"
        case .trip(let trip): "Delete \(trip.name.isEmpty ? "this trip" : trip.name)?"
        case nil: ""
        }
    }

    private func deleteDay(_ day: JournalDay) {
        if selection == .day(day.id) { selection = nil }
        JournalDeletion.delete(day, in: context)
    }

    private func deleteTrip(_ trip: Trip, keepingDays: Bool) {
        if case .trip = selection { selection = nil }
        if !keepingDays, case .day(let id) = selection, trip.allDays.contains(where: { $0.id == id }) { selection = nil }
        JournalDeletion.delete(trip, keepingDays: keepingDays, in: context)
    }

    private func addToday() {
        DismissedDays.remove(.now)
        let start = Calendar.current.startOfDay(for: .now)
        if let existing = allDays.first(where: { $0.date == start }) {
            selection = .day(existing.id)
            return
        }
        let day = JournalDay(date: .now)
        context.insert(day)
        day.fileIntoTrip(from: rootTrips)
        selection = .day(day.id)
    }

    private func addTrip() {
        let trip = Trip(name: "New trip", startDate: Calendar.current.startOfDay(for: .now), endDate: Calendar.current.startOfDay(for: .now))
        context.insert(trip)
        Trip.fileDays(in: context)
        selection = .trip(trip.id)
    }
}

enum SidebarRow: Identifiable {
    case trip(Trip)
    case day(JournalDay)

    var id: SidebarItem {
        switch self {
        case .trip(let t): .trip(t.id)
        case .day(let d): .day(d.id)
        }
    }

    var sortDate: Date {
        switch self {
        case .trip(let t): t.span?.start ?? t.createdAt
        case .day(let d): d.date
        }
    }

    /// Inside a trip: sub-trips and own days in date order.
    static func children(of trip: Trip) -> [SidebarRow] {
        (trip.sortedChildren.map(SidebarRow.trip) + trip.ownDays.map(SidebarRow.day))
            .sorted { $0.sortDate < $1.sortDate }
    }
}

private struct SidebarRowView: View {
    let row: SidebarRow
    let delete: (SidebarRow) -> Void

    var body: some View {
        switch row {
        case .day(let day):
            DayRow(day: day).tag(row.id)
                .contextMenu { deleteButton }
                .swipeActions { swipeDelete }
        case .trip(let trip):
            DisclosureGroup {
                ForEach(SidebarRow.children(of: trip)) { child in
                    SidebarRowView(row: child, delete: delete)
                }
            } label: {
                TripRow(trip: trip).tag(row.id)
                    .contextMenu { deleteButton }
                    .swipeActions { swipeDelete }
            }
        }
    }

    /// No destructive role here: that would remove the row before the confirmation.
    private var swipeDelete: some View {
        Button("Delete", systemImage: "trash") { delete(row) }.tint(.red)
    }

    private var deleteButton: some View {
        Button("Delete", systemImage: "trash", role: .destructive) { delete(row) }
    }
}

private struct RowThumb: View {
    let photo: JournalPhoto?
    var body: some View {
        if let image = photo?.thumbnail.flatMap(PlatformImage.init(data:)) {
            Image(platformImage: image).resizable().scaledToFill()
                .frame(width: 36, height: 36).clipShape(.rect(cornerRadius: 6))
        }
    }
}

private struct DayRow: View {
    let day: JournalDay
    var body: some View {
        HStack {
        RowThumb(photo: day.featuredPhoto)
        VStack(alignment: .leading, spacing: 2) {
            Text(day.title.isEmpty ? day.date.formatted(.dateTime.weekday(.abbreviated).month().day()) : day.title)
                .lineLimit(1)
            HStack(spacing: 6) {
                Label(day.activity.title, systemImage: day.activity.symbol)
                    .font(.caption).foregroundStyle(.secondary)
                WeatherIcons(kinds: day.weatherKinds, size: .caption)
            }
        }
        }
    }
}

private struct TripRow: View {
    let trip: Trip
    var body: some View {
        HStack {
        RowThumb(photo: trip.featuredPhoto)
        VStack(alignment: .leading, spacing: 2) {
            Label(trip.name.isEmpty ? "Untitled trip" : trip.name, systemImage: trip.activity?.symbol ?? "suitcase")
                .font(.headline).lineLimit(1)
            if let span = trip.span {
                Text(span.start.formatted(.dateTime.month().day()) + " – " + span.end.formatted(.dateTime.month().day().year()))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        }
    }
}
