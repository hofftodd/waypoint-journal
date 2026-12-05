import Foundation

/// A named trail or route from the map, as the lines it's drawn with.
public struct MappedTrail: Sendable, Equatable {
    public var name: String
    /// Each line is a run of points; a trail can be several.
    public var lines: [[Coordinate]]

    public init(name: String, lines: [[Coordinate]]) {
        self.name = name; self.lines = lines
    }
}

/// A trail the day's track followed, and how much of the track was on it.
public struct TrailMatch: Sendable, Equatable {
    public var name: String
    /// 0...1: the share of the track within reach of the trail.
    public var coverage: Double
}

/// Works out which mapped trails a recorded track followed (docs/plan.md, Trails), so the
/// journal can say "the Deschutes River Trail" instead of the car park's name.
public enum TrailMatcher {
    /// A track point this close to a trail's line is on it (GPS drift under trees, and the
    /// map's own error).
    public static let reachMetres: Double = 60
    /// A trail needs this share of the track to be mentioned.
    public static let minimumCoverage = 0.25

    /// Trails the track followed, most-followed first. Trails that share a name are one.
    public static func match(track: [Coordinate], trails: [MappedTrail]) -> [TrailMatch] {
        let points = sample(track, count: 120)
        guard points.count >= 2 else { return [] }
        var byName: [String: (name: String, lines: [[Coordinate]])] = [:]
        for trail in trails where !trail.name.isEmpty {
            let key = trail.name.lowercased()
            byName[key] = (byName[key]?.name ?? trail.name, (byName[key]?.lines ?? []) + trail.lines)
        }
        return byName.values.map { trail in
            let on = points.filter { p in trail.lines.contains { distance(from: p, toLine: $0) <= reachMetres } }.count
            return TrailMatch(name: trail.name, coverage: Double(on) / Double(points.count))
        }
        .filter { $0.coverage >= minimumCoverage }
        .sorted { ($0.coverage, $1.name) > ($1.coverage, $0.name) }
    }

    /// The words for the journal's trail field: the main trail, and a second when the day
    /// was split between two. Nil when no trail covers enough of the track.
    public static func description(_ matches: [TrailMatch]) -> String? {
        guard let first = matches.first else { return nil }
        if matches.count > 1, first.coverage < 0.7, matches[1].coverage >= 0.3 {
            return "\(first.name) and \(matches[1].name)"
        }
        return first.name
    }

    /// `count` points spread evenly along `path` (all of them when it has fewer).
    public static func sample(_ path: [Coordinate], count: Int) -> [Coordinate] {
        guard path.count > count, count >= 2 else { return path }
        return (0..<count).map { path[$0 * (path.count - 1) / (count - 1)] }
    }

    /// Metres from `p` to the nearest point of the line through `line`'s points.
    static func distance(from p: Coordinate, toLine line: [Coordinate]) -> Double {
        guard let first = line.first else { return .infinity }
        guard line.count > 1 else { return p.distance(to: first) }
        // Flat-earth metres around p: fine over the tens of metres that matter here.
        let metresPerLat = 111_320.0, metresPerLon = 111_320.0 * cos(p.latitude * .pi / 180)
        func local(_ c: Coordinate) -> (x: Double, y: Double) {
            ((c.longitude - p.longitude) * metresPerLon, (c.latitude - p.latitude) * metresPerLat)
        }
        var best = Double.infinity
        var a = local(first)
        for c in line.dropFirst() {
            let b = local(c)
            let dx = b.x - a.x, dy = b.y - a.y
            let length2 = dx * dx + dy * dy
            // Where along a→b the origin (p) projects, clamped to the segment.
            let t = length2 > 0 ? max(0, min(1, -(a.x * dx + a.y * dy) / length2)) : 0
            let x = a.x + t * dx, y = a.y + t * dy
            best = min(best, (x * x + y * y).squareRoot())
            a = b
        }
        return best
    }
}
