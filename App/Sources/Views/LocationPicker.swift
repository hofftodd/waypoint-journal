import SwiftUI
import MapKit
import CoreLocation
import JournalCore
import JournalStore

/// The day's location row: where it happened, and the button to set or change it.
struct DayLocationRow: View {
    @Bindable var day: JournalDay
    let onChange: () -> Void
    @State private var picking = false

    var body: some View {
        Button { picking = true } label: {
            HStack {
                Label(title, systemImage: day.coordinate == nil ? "mappin.slash" : "mappin.and.ellipse")
                    .foregroundStyle(day.coordinate == nil ? .secondary : .primary)
                Spacer()
                Text(day.coordinate == nil ? "Set location" : "Change")
                    .foregroundStyle(.tint)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Choose where this day happened")
        #if DEBUG
        .task { if ProcessInfo.processInfo.arguments.contains("-openLocation") { picking = true } }
        #endif
        .sheet(isPresented: $picking) {
            LocationPicker(start: day.coordinate, startName: day.userLocation?.name) { coordinate, name in
                day.setLocationByUser(coordinate, name: name)
                onChange()
            }
            #if os(macOS)
            .frame(minWidth: 560, minHeight: 620)
            #endif
        }
    }

    private var title: String {
        guard let c = day.coordinate else { return "No location yet" }
        return day.userLocation?.name ?? day.sortedVisits.compactMap(\.name).first ?? c.formatted
    }
}

/// Pick a place: search by name, tap the map, or use where you are now. The name comes
/// from the search result or from the map's address for a tapped spot, and can be edited.
struct LocationPicker: View {
    let start: Coordinate?
    let startName: String?
    let save: (Coordinate, String?) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var position: MapCameraPosition = .automatic
    @State private var pin: CLLocationCoordinate2D?
    @State private var name = ""
    @State private var query = ""
    @State private var search = PlaceSearch()
    @State private var locating = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                if !query.isEmpty && !search.results.isEmpty {
                    List(search.results, id: \.self) { completion in
                        Button { Task { await choose(completion) } } label: {
                            VStack(alignment: .leading) {
                                Text(completion.title)
                                if !completion.subtitle.isEmpty {
                                    Text(completion.subtitle).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    .listStyle(.plain)
                } else {
                    map
                    details
                }
            }
            .navigationTitle("Day location")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if let pin {
                            save(Coordinate(latitude: pin.latitude, longitude: pin.longitude),
                                 name.trimmingCharacters(in: .whitespaces))
                        }
                        dismiss()
                    }
                    .disabled(pin == nil)
                }
            }
        }
        .onAppear {
            name = startName ?? ""
            if let start {
                pin = start.clLocation
                position = .region(MKCoordinateRegion(center: start.clLocation, latitudinalMeters: 4000, longitudinalMeters: 4000))
            }
        }
        .onChange(of: query) { search.update(query) }
    }

    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search", text: $query, prompt: Text("Search for a place, trail or town"))
                .labelsHidden()
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly).buttonStyle(.plain).foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
        .padding()
    }

    private var map: some View {
        MapReader { proxy in
            Map(position: $position) {
                if let pin { Marker(name.isEmpty ? "Here" : name, coordinate: pin).tint(.orange) }
            }
            .mapStyle(.standard(elevation: .realistic))
            .onTapGesture { point in
                if let coordinate = proxy.convert(point, from: .local) {
                    Task { await drop(at: coordinate, nameFromMap: true) }
                }
            }
            .overlay(alignment: .top) {
                Text("Tap the map to put the pin where you were")
                    .font(.caption).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.thinMaterial, in: Capsule())
                    .padding(8)
            }
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Only once there is a pin to name; a boxed field on its own read as a second search.
            if pin != nil {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Image(systemName: "mappin").foregroundStyle(.orange).accessibilityHidden(true)
                        Text("Name").foregroundStyle(.secondary)
                        TextField("Name", text: $name, prompt: Text("e.g. Benham Falls trailhead"))
                            .labelsHidden()
                            .textFieldStyle(.plain)
                            .submitLabel(.done)
                    }
                    Text("What to call this place in the journal.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
            }
            HStack {
                Button { Task { await useCurrentLocation() } } label: {
                    Label("Use my current location", systemImage: "location.fill")
                }
                .disabled(locating)
                if locating { ProgressView().controlSize(.small) }
                Spacer()
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
        }
        .padding()
    }

    // MARK: - Actions

    private func choose(_ completion: MKLocalSearchCompletion) async {
        guard let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start().mapItems.first
        else { message = "Couldn't find that place. Try tapping the map."; query = ""; return }
        query = ""
        name = item.name ?? completion.title
        await drop(at: item.location.coordinate, nameFromMap: false)
    }

    private func drop(at coordinate: CLLocationCoordinate2D, nameFromMap: Bool) async {
        pin = coordinate
        message = nil
        withAnimation {
            position = .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 4000, longitudinalMeters: 4000))
        }
        guard nameFromMap else { return }
        // A tapped spot gets the map's name for it; the user can change it.
        if let request = MKReverseGeocodingRequest(location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)),
           let item = try? await request.mapItems.first {
            name = item.name ?? item.addressRepresentations?.cityName ?? name
        }
    }

    private func useCurrentLocation() async {
        locating = true
        defer { locating = false }
        #if os(iOS)
        let session = CLServiceSession(authorization: .whenInUse)
        defer { session.invalidate() }
        #else
        let manager = CLLocationManager()
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        #endif
        do {
            for try await update in CLLocationUpdate.liveUpdates() {
                if update.authorizationDenied || update.authorizationDeniedGlobally {
                    message = "Location access is off for Waypoint Journal. Turn it on in Settings, or search or tap the map."
                    return
                }
                if let location = update.location, location.horizontalAccuracy <= 200 {
                    await drop(at: location.coordinate, nameFromMap: true)
                    return
                }
            }
        } catch {
            message = "Couldn't get your location. Search or tap the map instead."
        }
    }
}

/// Place suggestions as the user types (MapKit's completer).
@MainActor @Observable
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func update(_ query: String) {
        if query.isEmpty { results = [] } else { completer.queryFragment = query }
    }

    // MapKit calls the delegate on the main thread, where the completer was made.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated { self.results = Array(self.completer.results.prefix(8)) }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: any Error) {
        MainActor.assumeIsolated { self.results = [] }
    }
}
