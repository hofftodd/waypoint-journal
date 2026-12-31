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

/// A stop the phone recorded (a `PlaceVisit`), as the night sees it: where, from when to
/// when, and what reverse geocoding called it.
public struct NightStop: Sendable, Hashable {
    public var coordinate: Coordinate
    public var arrival: Date
    /// Nil while the stop is open; it then lasts until the next stop's arrival.
    public var departure: Date?
    public var name: String?
    public var poiCategory: String?
    public var locality: String?

    public init(coordinate: Coordinate, arrival: Date, departure: Date? = nil,
                name: String? = nil, poiCategory: String? = nil, locality: String? = nil) {
        self.coordinate = coordinate; self.arrival = arrival; self.departure = departure
        self.name = name; self.poiCategory = poiCategory; self.locality = locality
    }

    /// Reverse geocoding names a house by its street address ("31 Orawia Rd", "9371"), and
    /// a business by its own name with a category.
    public var isStreetAddress: Bool {
        guard poiCategory == nil, let first = name?.trimmingCharacters(in: .whitespaces).first else { return false }
        return first.isNumber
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
    /// Signs of a house: a home's building outline or a street address point.
    private static let houseKinds: Set<String> = ["building=house", "building=detached", "building=semidetached_house",
                                                  "building=terrace", "building=bungalow", "building=residential",
                                                  "building=farm", "addr=housenumber"]
    /// How close a house must be for the night to be in it.
    private static let houseRangeMetres = 40.0
    /// How far each kind may be to name the night.
    private static let campRangeMetres = 150.0, lodgingRangeMetres = 100.0
    private static let riverRangeMetres = 300.0, landmarkRangeMetres = 5000.0

    /// The night's location and the hours spent there, or nil when nothing was held long
    /// enough (moving all night, or no usable fixes).
    public static func locate(points: [TrackPoint], evening day: Date, timeZone: TimeZone)
        -> (coordinate: Coordinate, hours: Double)? {
        guard let (start, end) = window(evening: day, timeZone: timeZone) else { return nil }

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

    /// The night from the stops the phone recorded, for when it logged no fixes overnight:
    /// a phone lying still in a lodge records a stop from evening to morning and nothing else.
    /// Each stop counts for the part of 21:00–06:00 it covers; an open stop runs until the
    /// next one starts, and an open last stop doesn't count (it could be still going).
    public static func locate(stops: [NightStop], evening day: Date, timeZone: TimeZone)
        -> (coordinate: Coordinate, hours: Double)? {
        guard let (start, end) = window(evening: day, timeZone: timeZone) else { return nil }
        let sorted = stops.sorted { $0.arrival < $1.arrival }
        // Each place's spans of the window; the same stop is sometimes recorded twice, so
        // its hours are the spans' union, not their sum.
        var places: [(centroid: Coordinate, count: Int, spans: [(Date, Date)])] = []
        for (i, stop) in sorted.enumerated() {
            let next = sorted[(i + 1)...].first { $0.arrival > stop.arrival }?.arrival
            guard let departure = stop.departure ?? next else { continue }
            let span = (max(stop.arrival, start), min(departure, end))
            guard span.1 > span.0 else { continue }
            if let j = places.firstIndex(where: { $0.centroid.distance(to: stop.coordinate) <= clusterRadiusMetres }) {
                let n = Double(places[j].count), c = places[j].centroid
                places[j].centroid = Coordinate(latitude: (c.latitude * n + stop.coordinate.latitude) / (n + 1),
                                                longitude: (c.longitude * n + stop.coordinate.longitude) / (n + 1))
                places[j].count += 1
                places[j].spans.append(span)
            } else {
                places.append((stop.coordinate, 1, [span]))
            }
        }
        func unionHours(_ spans: [(Date, Date)]) -> Double {
            var total = 0.0, reached = Date.distantPast
            for (from, to) in spans.sorted(by: { $0.0 < $1.0 }) where to > reached {
                total += to.timeIntervalSince(max(from, reached))
                reached = to
            }
            return total / 3600
        }
        guard let best = places.map({ ($0.centroid, unionHours($0.spans)) }).max(by: { $0.1 < $1.1 }),
              best.1 >= minHours else { return nil }
        return (best.0, best.1)
    }

    /// The night from fixes or from stops, whichever accounts for more of it.
    public static func locate(points: [TrackPoint], stops: [NightStop], evening day: Date, timeZone: TimeZone)
        -> (coordinate: Coordinate, hours: Double)? {
        let candidates = [locate(points: points, evening: day, timeZone: timeZone),
                          locate(stops: stops, evening: day, timeZone: timeZone)].compactMap { $0 }
        return candidates.max { $0.hours < $1.hours }
    }

    /// 21:00 on the evening of `day` to 06:00 the next morning, local time.
    private static func window(evening day: Date, timeZone: TimeZone) -> (Date, Date)? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let midnight = calendar.startOfDay(for: day)
        guard let start = calendar.date(byAdding: .hour, value: startHour, to: midnight),
              let nextDay = calendar.date(byAdding: .day, value: 1, to: midnight),
              let end = calendar.date(byAdding: .hour, value: endHour, to: nextDay) else { return nil }
        return (start, end)
    }

    /// Name the night from features near its location: a campsite, hut or lodging we are at,
    /// else, at a house (a street address, a home's outline), the town it's in; else a
    /// description from the nearest river and the nearest place, bridge or peak. `stop` is
    /// the recorded stop at the night's location, if there is one.
    public static func name(location: Coordinate, hours: Double, features: [NearbyFeature],
                            stop: NightStop? = nil) -> OvernightStay {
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

        // A house is never a camp, and a peak 3 km off is no way to say where it is: name the
        // town, or ask.
        let atAddress = stop?.isStreetAddress == true
        if atAddress || near.contains(where: { houseKinds.contains($0.feature.kind) && $0.metres <= houseRangeMetres }) {
            let why = atAddress ? "a street address" : "a house on the map"
            let town = named({ $0.kind.hasPrefix("place=") }, within: landmarkRangeMetres)?.feature.name
                ?? stop?.locality.flatMap { $0.isEmpty ? nil : $0 }
            guard let town else { return stay(.lodging, "", .locationOnly, why) }
            return stay(.lodging, "House in \(town)", .described, "\(why) in \(town)")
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
