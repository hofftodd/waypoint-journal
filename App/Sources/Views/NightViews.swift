import SwiftUI
import MapKit
import SwiftData
import JournalCore
import JournalStore

/// The night after a day (docs/plan.md, Nights): what the app thinks, and a way to fix it.
struct NightSection: View {
    @Bindable var day: JournalDay
    @State private var editing = false

    var body: some View {
        Section {
            if let stay = day.overnight {
                Button { editing = true } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Image(systemName: stay.waypoint.kind.symbol).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(stay.waypoint.name.isEmpty ? "Unnamed spot" : stay.waypoint.name)
                            Text(stay.reason).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if stay.needsUser || stay.needsConfirmation {
                            Text(stay.needsConfirmation ? "Is this right?" : "Name it")
                                .font(.caption.bold()).foregroundStyle(.tint)
                        }
                    }
                }
                .buttonStyle(.plain)
            } else {
                Button(Calendar.current.isDateInToday(day.date) ? "Where are you staying tonight?" : "Where did you stay that night?",
                       systemImage: "tent") { editing = true }
            }
        } header: {
            Text("Night")
        }
        .sheet(isPresented: $editing) { NightSheet(day: day) }
    }
}

/// "Where did you camp last night?": the spot on a map, recent names, a name field.
struct NightSheet: View {
    @Bindable var day: JournalDay
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: WaypointKind = .campsite
    @State private var notes = ""

    private var stay: OvernightStay? { day.overnight }

    /// Names already used on this trip, newest first, to pick from.
    private var recentNames: [String] {
        let days = day.trip?.path.first?.allDays ?? []
        var seen = Set<String>()
        return days.reversed().compactMap { $0.overnight?.waypoint.name }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .prefix(8).map { $0 }
    }

    var body: some View {
        NavigationStack {
            Form {
                if let c = stay?.waypoint.coordinate {
                    Section {
                        Map(initialPosition: .region(MKCoordinateRegion(
                            center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                            latitudinalMeters: 1500, longitudinalMeters: 1500))) {
                            Marker(name.isEmpty ? "You slept here" : name, systemImage: kind.symbol,
                                   coordinate: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude))
                        }
                        .frame(height: 220)
                        .listRowInsets(EdgeInsets())
                        if let stay { Text(stay.reason).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                if let stay, stay.needsConfirmation {
                    Section {
                        Button("Yes, \(stay.waypoint.name)", systemImage: "checkmark.circle") {
                            day.setOvernightByUser(stay.waypoint)
                            dismiss()
                        }
                    } header: {
                        Text("Did you camp here?")
                    }
                }
                Section("Name") {
                    Picker("Kind", selection: $kind) {
                        ForEach([WaypointKind.campsite, .lodging, .hut], id: \.self) {
                            Label($0.title, systemImage: $0.symbol).tag($0)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField("Name", text: $name, prompt: Text("e.g. Lower Cache Bar")).labelsHidden()
                    TextField("Notes", text: $notes, prompt: Text("Notes: water, shade, sandflies…"), axis: .vertical).labelsHidden()
                }
                if !recentNames.isEmpty {
                    Section("Used on this trip") {
                        ForEach(recentNames, id: \.self) { n in Button(n) { name = n } }
                    }
                }
            }
            .navigationTitle(day.date.formatted(.dateTime.weekday(.wide).month().day()) + " night")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Later") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        var w = stay?.waypoint ?? Waypoint(kind: kind)
                        w.kind = kind; w.name = name; w.notes = notes
                        day.setOvernightByUser(w)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear {
                name = stay?.confidence == .confirmed ? stay?.waypoint.name ?? "" : ""
                kind = stay?.waypoint.kind ?? .campsite
                notes = stay?.waypoint.notes ?? ""
            }
        }
    }
}

/// Nights that need the user: unnamed, or a researched match to confirm.
struct NeedsYouView: View {
    @Query(sort: \JournalDay.date, order: .reverse) private var days: [JournalDay]
    let select: (SidebarItem) -> Void

    static func needsYou(_ day: JournalDay) -> Bool {
        guard let stay = day.overnight else { return false }
        return stay.needsUser || stay.needsConfirmation
    }

    var body: some View {
        let pending = days.filter(Self.needsYou)
        if !pending.isEmpty {
            Section {
                ForEach(pending) { day in
                    Button { select(.day(day.id)) } label: {
                        Label("\(day.date.formatted(.dateTime.month().day())): \(day.overnight?.needsConfirmation == true ? "is this where you stayed?" : "where did you stay?")",
                              systemImage: "tent")
                    }
                }
            } header: {
                Label("Needs you · \(pending.count)", systemImage: "exclamationmark.circle")
            }
        }
    }
}
