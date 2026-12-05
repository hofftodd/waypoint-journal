import SwiftUI
import SwiftData
import JournalCore
import JournalStore
import JournalPlatform

/// A trip: its name, dates, activity and writing, then its sub-trips and days.
struct TripView: View {
    @Bindable var trip: Trip
    let select: (SidebarItem) -> Void
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @State private var fillTask: Task<Void, Never>?

    var body: some View {
        Form {
            Section {
                FeaturedHeader(photo: trip.featuredPhoto)
                TextField("Trip name", text: $trip.name, prompt: Text("Trip name")).labelsHidden().font(.title2.weight(.semibold))
                if !trip.path.dropLast().isEmpty {
                    Text("Part of " + trip.path.dropLast().map(\.name).joined(separator: " › "))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                DatePicker("Starts", selection: Binding { trip.startDate ?? .now } set: { trip.startDate = $0 }, displayedComponents: .date)
                DatePicker("Ends", selection: Binding { trip.endDate ?? trip.startDate ?? .now } set: { trip.endDate = $0 }, displayedComponents: .date)
                Picker("Kind of trip", selection: Binding { trip.activity } set: { trip.activity = $0 }) {
                    Text("General").tag(ActivityKind?.none)
                    ForEach(ActivityKind.allCases) { Label($0.title, systemImage: $0.symbol).tag(ActivityKind?.some($0)) }
                }
            }
            Section("Featured photo") {
                FeaturedPhotoPicker(
                    candidates: trip.allDays.flatMap { $0.sortedPhotos.filter(\.accepted) }
                        .sorted { ($0.isImportant ? 0 : 1) < ($1.isImportant ? 0 : 1) },
                    current: trip.featuredPhoto
                ) { trip.featuredPhoto = $0 }
            }
            Section("About this trip") {
                TextField("About this trip", text: Binding {
                    trip.entryMarkdown
                } set: {
                    trip.entryMarkdown = $0
                }, prompt: Text("Write about the trip as a whole (Markdown)"), axis: .vertical)
                .labelsHidden()
                .lineLimit(3...12)
                .fontDesign(.serif)
                if !trip.summary.isEmpty {
                    Text(trip.summary).font(.callout).italic().foregroundStyle(.secondary)
                }
            }
            Section("Inside") {
                ForEach(SidebarRow.children(of: trip)) { row in
                    Button { select(row.id) } label: {
                        switch row {
                        case .trip(let sub):
                            Label("\(sub.name) · \(sub.spanDescription)", systemImage: sub.activity?.symbol ?? "suitcase")
                        case .day(let day):
                            Label(day.title.isEmpty ? day.date.formatted(date: .abbreviated, time: .omitted) : day.title,
                                  systemImage: day.activity.symbol)
                        }
                    }
                }
                Button("Add sub-trip", systemImage: "plus.rectangle.on.folder") {
                    let sub = Trip(name: "New sub-trip", startDate: trip.startDate, endDate: trip.startDate, parent: trip)
                    context.insert(sub)
                    Trip.fileDays(in: context)
                    select(.trip(sub.id))
                }
                Button("Add day", systemImage: "calendar.badge.plus") {
                    // The next date without an entry; past the end, the trip grows by a day.
                    let date = trip.nextOpenDate ?? .now
                    if let end = trip.endDate, date > end { trip.endDate = date }
                    let day = DayStore.day(for: date, in: context)
                    if day.trip?.id != trip.id, !(day.trip?.isDescendant(of: trip) ?? false) { day.trip = trip }
                    if let kind = day.trip?.path.reversed().compactMap(\.activity).first {
                        day.suggestActivity(kind, source: .rules, reason: "Part of \(day.trip?.name ?? trip.name)")
                    }
                    select(.day(day.id))
                }
            }
        }
        .formStyle(.grouped)
        // New dates pull in the days already written for them.
        .onChange(of: trip.startDate) { datesChanged() }
        .onChange(of: trip.endDate) { datesChanged() }
        .navigationTitle(trip.name)
        .toolbar {
            NavigationLink { ReadingView(scope: .trip(trip)) } label: { Label("Read", systemImage: "book") }
        }
    }

    /// New dates pull in the days already written for them, and past dates with no entry
    /// get one drafted from what the phone recorded (a trip set up afterwards).
    private func datesChanged() {
        Trip.fileDays(in: context)
        fillTask?.cancel()
        fillTask = Task {
            // The pickers fire for every step through the calendar; wait for them to settle.
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            await model.fillMissedDays()
            Trip.fileDays(in: context)
        }
    }
}
