import SwiftUI
import SwiftData
import JournalCore
import JournalStore

/// Sidebar of days, newest first, and the selected day. Placeholder until DayView lands.
struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \JournalDay.date, order: .reverse) private var days: [JournalDay]
    @State private var selection: JournalDay.ID?

    var body: some View {
        NavigationSplitView {
            List(days, selection: $selection) { day in
                VStack(alignment: .leading, spacing: 2) {
                    Text(day.title.isEmpty ? day.date.formatted(date: .complete, time: .omitted) : day.title)
                        .font(.headline)
                    if let activity = day.activity {
                        Label(activity.title, systemImage: activity.symbol)
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Journal")
            .toolbar {
                Button("Today", systemImage: "square.and.pencil", action: addToday)
            }
        } detail: {
            if let day = days.first(where: { $0.id == selection }) {
                Text(day.date.formatted(date: .complete, time: .omitted)).font(.title)
            } else {
                ContentUnavailableView("No day selected", systemImage: "book.closed")
            }
        }
    }

    private func addToday() {
        let start = Calendar.current.startOfDay(for: .now)
        if let existing = days.first(where: { $0.date == start }) {
            selection = existing.id
            return
        }
        let day = JournalDay(date: .now)
        context.insert(day)
        selection = day.id
    }
}
