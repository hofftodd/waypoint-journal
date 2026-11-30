import SwiftUI
import SwiftData
import JournalCore
import JournalStore

enum SidebarItem: Hashable {
    case trip(UUID)
    case day(UUID)
}

/// Sidebar tree of trips, sub-trips and days (docs/plan.md, Organisation), and the selection.
struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Query(filter: #Predicate<Trip> { $0.parent == nil }, sort: \Trip.startDate, order: .reverse) private var rootTrips: [Trip]
    @Query(sort: \JournalDay.date, order: .reverse) private var allDays: [JournalDay]
    @Query private var allTrips: [Trip]
    @State private var selection: SidebarItem?
    @State private var showingSettings = false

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
                ForEach(topLevel) { row in
                    SidebarRowView(row: row)
                }
            }
            .navigationTitle("Journal")
            .toolbar {
                Button("Settings", systemImage: "gear") { showingSettings = true }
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
                switch selection {
                case .day(let id):
                    if let day = allDays.first(where: { $0.id == id }) { DayView(day: day) }
                case .trip(let id):
                    if let trip = allTrips.first(where: { $0.id == id }) { TripView(trip: trip, select: { selection = $0 }) }
                case nil:
                    ContentUnavailableView("Nothing selected", systemImage: "book.closed")
                }
            }
            .id(selection)
        }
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

    private func addToday() {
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

    var body: some View {
        switch row {
        case .day(let day):
            DayRow(day: day).tag(row.id)
        case .trip(let trip):
            DisclosureGroup {
                ForEach(SidebarRow.children(of: trip)) { child in
                    SidebarRowView(row: child)
                }
            } label: {
                TripRow(trip: trip).tag(row.id)
            }
        }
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
            Label(day.activity.title, systemImage: day.activity.symbol)
                .font(.caption).foregroundStyle(.secondary)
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
