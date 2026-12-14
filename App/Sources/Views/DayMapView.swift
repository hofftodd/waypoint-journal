import SwiftUI
import MapKit
import JournalCore
import JournalStore

/// The day on a map (docs/plan.md, UI conventions): the track (its synced simplified path,
/// so it shows on every device), the places stopped at, and where the night was spent.
struct DayMapSection: View {
    let day: JournalDay

    private var path: [CLLocationCoordinate2D] { (day.trackSummary?.simplifiedPath ?? []).map(\.clLocation) }
    /// Drawn piece by piece, so a gap in the recording isn't bridged by a straight line.
    private var pieces: [[CLLocationCoordinate2D]] { (day.trackSummary?.pathPieces ?? []).map { $0.map(\.clLocation) } }
    private var stops: [PlaceVisit] { day.activityVisits.filter { ($0.duration ?? 0) >= 10 * 60 || $0.name != nil } }
    private var night: Waypoint? { day.overnight?.waypoint.coordinate == nil ? nil : day.overnight?.waypoint }

    var body: some View {
        if !path.isEmpty || !stops.isEmpty || night != nil {
            Section {
                Map(initialPosition: startPosition, interactionModes: [.pan, .zoom]) {
                    ForEach(pieces.indices, id: \.self) { i in
                        if pieces[i].count >= 2 {
                            MapPolyline(coordinates: pieces[i])
                                .stroke(.orange, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                        }
                    }
                    if let start = path.first {
                        Annotation("Start", coordinate: start) {
                            Circle().fill(.green).stroke(.white, lineWidth: 2).frame(width: 12, height: 12)
                        }
                    }
                    ForEach(stops) { visit in
                        Marker(visit.displayName, systemImage: "mappin", coordinate: visit.coordinate.clLocation)
                            .tint(.teal)
                    }
                    if let night, let coordinate = night.coordinate {
                        Marker(night.name.isEmpty ? "Night" : night.name, systemImage: night.kind.symbol,
                               coordinate: coordinate.clLocation)
                            .tint(.indigo)
                    }
                }
                .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
                .frame(height: 260)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .listRowInsets(EdgeInsets())
                .accessibilityLabel(accessibilitySummary)
            }
        }
    }

    /// Fit everything, but a lone point gets a few kilometres around it, not maximum zoom.
    private var startPosition: MapCameraPosition {
        let points = path + stops.map(\.coordinate.clLocation) + [night?.coordinate?.clLocation].compactMap { $0 }
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return .automatic }
        let center = CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max((maxLat - minLat) * 1.4, 0.03),
                                    longitudeDelta: max((maxLon - minLon) * 1.4, 0.03))
        return .region(MKCoordinateRegion(center: center, span: span))
    }

    private var accessibilitySummary: String {
        var parts: [String] = ["Map of the day"]
        if let t = day.trackSummary, t.distanceMetres > 0 {
            parts.append(Measurement(value: t.distanceMetres, unit: UnitLength.meters).formatted(.measurement(width: .wide, usage: .road)) + " track")
        }
        if !stops.isEmpty { parts.append("stops at " + stops.map(\.displayName).joined(separator: ", ")) }
        if let night { parts.append("night at " + (night.name.isEmpty ? "an unnamed spot" : night.name)) }
        return parts.joined(separator: ", ")
    }
}

extension Coordinate {
    var clLocation: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
}
