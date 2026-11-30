import SwiftUI
import JournalCore
import JournalStore
import SwiftData
import JournalPlatform

/// Start or stop a recording, and drop pins with one tap (works offline).
struct RecordingControls: View {
    @Environment(ActivityRecorder.self) private var recorder
    @Environment(\.modelContext) private var context

    var body: some View {
        #if os(iOS)
        if recorder.isRecording {
            Menu {
                ForEach([WaypointKind.rapid, .campsite, .scout, .portage, .swim, .catchSpot, .viewpoint, .hut], id: \.self) { kind in
                    Button(kind.title, systemImage: kind.symbol) { addPin(kind) }
                }
                Divider()
                Button("Stop recording", systemImage: "stop.circle", role: .destructive) { recorder.stop() }
            } label: {
                Label(status, systemImage: "record.circle").foregroundStyle(.red)
            }
        } else {
            Menu {
                Button("Record today", systemImage: "figure.hiking") { recorder.start(.singleDay) }
                Button("Record a multi-day trip", systemImage: "tent") { recorder.start(.multiDay) }
            } label: {
                Label("Record", systemImage: "record.circle")
            }
        }
        #endif
    }

    private var status: String {
        var parts = ["\(recorder.pointCount) pts"]
        if let used = recorder.batteryUsed { parts.append("\(Int(used * 100))% battery") }
        return parts.joined(separator: " · ")
    }

    /// Adds the pin to today's field that accepts its kind, or to the night for camps.
    private func addPin(_ kind: WaypointKind) {
        let pin = recorder.dropPin(kind)
        let day = DayStore.day(for: .now, in: context)
        if kind == .campsite || kind == .hut {
            day.suggestOvernight(OvernightStay(waypoint: pin, confidence: .locationOnly, reason: "Pin you dropped", hoursAtLocation: 0))
            return
        }
        var values = day.fields
        let spec = (ActivityCatalog.fields(for: day.activity) + day.extraFieldSpecs).first { spec in
            if case .waypoints(let kinds) = spec.kind { return kinds.contains(kind) } else { return false }
        }
        guard let spec else { return }
        var list: [Waypoint] = if case .waypoints(let w) = values[spec.id] { w } else { [] }
        list.append(pin)
        values.setByUser(spec.id, .waypoints(list))
        day.fields = values
    }
}
