import Foundation

/// One candidate overnight spot: fixes within the cluster radius of its centroid, and the
/// hours those fixes stand for.
private struct NightCluster {
    var centroid: Coordinate
    var fixes: Int
    var hours: Double

    mutating func add(_ coordinate: Coordinate, hours added: Double) {
        let n = Double(fixes)
        centroid = Coordinate(latitude: (centroid.latitude * n + coordinate.latitude) / (n + 1),
                              longitude: (centroid.longitude * n + coordinate.longitude) / (n + 1))
        fixes += 1
        hours += added
    }
}

/// A nearby feature with its distance from the night's location.
private struct Near {
    let feature: NearbyFeature
    let coordinate: Coordinate
    let metres: Double
}

/// Where the user slept, and what to call it (docs/plan.md, Nights). Pure and
/// Foundation-only: `locate` works offline from the night's GPS fixes, `name` from the OSM
/// features fetched when online.
public enum OvernightInference {
    /// Fixes worse than this are dropped.
    private static let maxAccuracyMetres = 100.0
    /// A fix joins the first cluster whose centroid is within this many metres.
    private static let clusterRadiusMetres = 150.0
    /// A fix stands for the time until the next one, but no longer than this.
    private static let maxGapSeconds = 3 * 3600.0
    /// The cluster with the most time must hold this many hours to be the night.
    private static let minHours = 4.0
    /// The night window in local time: 21:00 to 06:00 the next morning.
    private static let startHour = 21, endHour = 6

    private static let campsiteKinds: Set<String> = ["tourism=camp_site", "tourism=camp_pitch", "tourism=caravan_site"]
    private static let hutKinds: Set<String> = ["tourism=alpine_hut", "tourism=wilderness_hut"]
    private static let lodgingKinds: Set<String> = ["tourism=hotel", "tourism=motel", "tourism=guest_house",
                                                    "tourism=hostel", "tourism=chalet", "tourism=apartment"]
    private static let waterwayKinds: Set<String> = ["waterway=river", "waterway=stream"]
    /// How far each kind may be to name the night.
    private static let campRangeMetres = 150.0, lodgingRangeMetres = 100.0
    private static let riverRangeMetres = 300.0, landmarkRangeMetres = 5000.0

    /// The night's location and the hours spent there, or nil when nothing was held long
    /// enough (moving all night, or no usable fixes).
    public static func locate(points: [TrackPoint], evening day: Date, timeZone: TimeZone)
        -> (coordinate: Coordinate, hours: Double)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .hour, value: startHour, to: midnight),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: midnight),
              let end = calendar.date(byAdding: .hour, value: endHour, to: nextDay) else { return nil }

        let fixes = points
            .filter { $0.horizontalAccuracy <= maxAccuracyMetres && $0.time >= start && $0.time < end }
            .sorted { $0.time < $1.time }
        guard !fixes.isEmpty else { return nil }

        // Each fix stands for the time until the next one; the last until 06:00. Both capped,
        // so a dead radio or a night in the middle of nowhere can't fill the window.
        func held(_ i: Int) -> Double {
            let until = i + 1 < fixes.count ? fixes[i + 1].time : end
            return min(max(until.timeIntervalSince(fixes[i].time), 0), maxGapSeconds) / 3600
        }

        // Greedy clustering in time order: join the first cluster close enough, else start one.
        var clusters: [NightCluster] = []
        for (i, fix) in fixes.enumerated() {
            if let j = clusters.firstIndex(where: { $0.centroid.distance(to: fix.coordinate) <= clusterRadiusMetres }) {
                clusters[j].add(fix.coordinate, hours: held(i))
            } else {
                clusters.append(NightCluster(centroid: fix.coordinate, fixes: 1, hours: held(i)))
            }
        }

        guard let best = clusters.max(by: { $0.hours < $1.hours }), best.hours >= minHours else { return nil }
        return (best.centroid, best.hours)
    }

    /// Name the night from features near its location: a campsite, hut or lodging we are at,
    /// else a description from the nearest river and the nearest place, bridge or peak.
    public static func name(location: Coordinate, hours: Double, features: [NearbyFeature]) -> OvernightStay {
        let near: [Near] = features.compactMap { f in
            f.coordinate.map { Near(feature: f, coordinate: $0, metres: location.distance(to: $0)) }
        }
        // The nearest feature of a kind that has a name to use, within `limit`.
        func named(_ matching: (NearbyFeature) -> Bool, within limit: Double) -> Near? {
            near.filter { matching($0.feature) && !$0.feature.name.isEmpty && $0.metres <= limit }
                .min { $0.metres < $1.metres }
        }
        func stay(_ kind: WaypointKind, _ name: String, _ confidence: OvernightConfidence, _ why: String)
            -> OvernightStay {
            OvernightStay(waypoint: Waypoint(kind: kind, name: name, coordinate: location, isSuggested: true),
                          confidence: confidence, reason: reason(hours, why), hoursAtLocation: hours)
        }

        if let n = named({ campsiteKinds.contains($0.kind) }, within: campRangeMetres) {
            return stay(.campsite, n.feature.name, .named, "\(n.feature.name) is \(metres(n.metres)) m away")
        }
        if let n = named({ hutKinds.contains($0.kind) }, within: campRangeMetres) {
            return stay(.hut, n.feature.name, .named, "\(n.feature.name) is \(metres(n.metres)) m away")
        }
        if let n = named({ lodgingKinds.contains($0.kind) }, within: lodgingRangeMetres) {
            return stay(.lodging, n.feature.name, .named, "\(n.feature.name) is \(metres(n.metres)) m away")
        }

        let river = named({ waterwayKinds.contains($0.kind) }, within: riverRangeMetres)
        let place = named({ isLandmark($0.kind) }, within: landmarkRangeMetres)
        switch (river, place) {
        case let (r?, p?):
            // How far and which way the camp lies from the place: "2.1 km NE of Skippers Bridge".
            let away = String(format: "%.1f km", p.coordinate.distance(to: location) / 1000)
            let title = "Camp on \(r.feature.name), \(away) \(compassDirection(from: p.coordinate, to: location)) of \(p.feature.name)"
            return stay(.campsite, title, .described, title)
        case let (r?, nil):
            return stay(.campsite, "Camp on \(r.feature.name)", .described, "Camp on \(r.feature.name)")
        case let (nil, p?):
            return stay(.campsite, "Camp near \(p.feature.name)", .described, "Camp near \(p.feature.name)")
        case (nil, nil):
            return stay(.campsite, "", .locationOnly, "no named place nearby")
        }
    }

    /// "place=…", "bridge=…" and peaks stand in for a named place.
    private static func isLandmark(_ kind: String) -> Bool {
        kind.hasPrefix("place=") || kind.hasPrefix("bridge=") || kind == "natural=peak"
    }

    /// 8-point compass direction from `from` to `to`: "N", "NE", …
    private static func compassDirection(from: Coordinate, to: Coordinate) -> String {
        let φ1 = from.latitude * .pi / 180, φ2 = to.latitude * .pi / 180
        let dλ = (to.longitude - from.longitude) * .pi / 180
        let θ = atan2(sin(dλ) * cos(φ2), cos(φ1) * sin(φ2) - sin(φ1) * cos(φ2) * cos(dλ)) * 180 / .pi
        let bearing = (θ + 360).truncatingRemainder(dividingBy: 360)
        let points = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return points[Int(((bearing + 22.5) / 45).rounded(.down)) % 8]
    }

    private static func metres(_ m: Double) -> Int { Int(m.rounded()) }

    private static func reason(_ hours: Double, _ tail: String) -> String {
        String(format: "%.1f h here overnight; ", hours) + tail
    }
}
