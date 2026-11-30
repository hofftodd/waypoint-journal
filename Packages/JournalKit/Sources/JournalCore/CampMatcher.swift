import Foundation

/// Matches a trip's nights to the camp list a river guide publishes (docs/plan.md, Nights →
/// Research wilderness camps). Two passes: a night sitting on a listing's coordinate, then
/// the listings that only give a river mile, which are aligned a whole trip at a time — a
/// guide's mile 0 is rarely the put-in, but one offset fits every night of the trip.
public enum CampMatcher {
    /// One night of the trip: its number in the trip, where the user slept, and how far down
    /// the route that is from the put-in (nil when the track can't say).
    public struct Night: Sendable, Equatable {
        public var index: Int
        public var coordinate: Coordinate
        public var distanceFromPutInMetres: Double?

        public init(index: Int, coordinate: Coordinate, distanceFromPutInMetres: Double? = nil) {
            self.index = index; self.coordinate = coordinate; self.distanceFromPutInMetres = distanceFromPutInMetres
        }
    }

    /// How far from a listing's coordinate a night may be to count as sitting on it.
    static let coordinateRangeMetres = 300.0
    /// How far from where a night should sit a mile-listed camp may be: ±0.75 mi.
    static let mileRangeMetres = 1_207.0

    /// Metres of track between the put-in and the point nearest `target`: the segment
    /// distances from the point nearest `putIn` — the first point when there is no put-in —
    /// to the point nearest the target. Segments faster than 70 m/s are GPS jumps, not
    /// travel, and don't count, as in `TrackAnalysis`. Nil for a track with no points; 0
    /// when the target is at or above the put-in.
    public static func distanceAlongTrack(to target: Coordinate, track: [TrackPoint], from putIn: Coordinate?) -> Double? {
        let points = track.sorted { $0.time < $1.time }
        guard !points.isEmpty else { return nil }

        func nearestIndex(to fix: Coordinate) -> Int {
            points.indices.min {
                points[$0].coordinate.distance(to: fix) < points[$1].coordinate.distance(to: fix)
            }!
        }

        let start = putIn.map { nearestIndex(to: $0) } ?? 0
        let end = nearestIndex(to: target)
        guard end > start else { return 0 }

        var metres = 0.0
        for i in (start + 1) ... end {
            let seconds = points[i].time.timeIntervalSince(points[i - 1].time)
            let segment = points[i - 1].coordinate.distance(to: points[i].coordinate)
            guard seconds > 0, segment / seconds <= 70 else { continue }   // a jump, not paddling
            metres += segment
        }
        return metres
    }

    /// Which listing explains each night (keyed by `Night.index`). Nights sitting on a
    /// listed coordinate are matched first; the rest are aligned by river mile together, so
    /// the trip's nights come out in the order its camps do. Nights neither pass explains
    /// are left out, for the user to name with the listings as choices.
    public static func match(nights: [Night], listings: [CampListing]) -> [Int: CampListing] {
        var matched: [Int: CampListing] = [:]
        var taken: Set<UUID> = []
        var byMile: [Night] = []

        for night in nights {
            var nearest: (listing: CampListing, metres: Double)?
            for listing in listings {
                guard let coordinate = listing.coordinate else { continue }
                let metres = night.coordinate.distance(to: coordinate)
                if metres <= coordinateRangeMetres, metres < (nearest?.metres ?? .infinity) {
                    nearest = (listing, metres)
                }
            }
            if let nearest {
                matched[night.index] = nearest.listing
                taken.insert(nearest.listing.id)
            } else {
                byMile.append(night)
            }
        }

        let camps = listings.filter { $0.riverMileMetres != nil && !taken.contains($0.id) }
        var best: (matches: [Int: CampListing], errorMetres: Double)?
        for offset in offsets(nights: byMile, camps: camps) {
            let candidate = align(nights: byMile, camps: camps, offset: offset)
            if best == nil || Score(matches: candidate.matches.count, errorMetres: candidate.errorMetres)
                > Score(matches: best!.matches.count, errorMetres: best!.errorMetres) {
                best = candidate
            }
        }
        for (index, listing) in best?.matches ?? [:] { matched[index] = listing }
        return matched
    }

    /// The stay a matched listing proposes: `researched`, so the morning prompt asks "Did
    /// you camp at Lower Cache Bar (mile 31.5)?" rather than taking it as fact.
    public static func stay(for listing: CampListing, at coordinate: Coordinate, hours: Double) -> OvernightStay {
        OvernightStay(
            waypoint: Waypoint(kind: .campsite, name: listing.name, coordinate: coordinate,
                               notes: listing.description, isSuggested: true),
            confidence: .researched,
            reason: reason(for: listing),
            hoursAtLocation: hours)
    }

    // MARK: - Mile alignment

    /// How much of a mile alignment is worth having: more nights matched wins, and only
    /// then the smaller total error.
    private struct Score: Comparable {
        var matches: Int
        var errorMetres: Double

        static func < (a: Self, b: Self) -> Bool {
            a.matches != b.matches ? a.matches < b.matches : a.errorMetres > b.errorMetres
        }
    }

    /// Offsets to try, in metres: the guide's mile 0 at the put-in (0), and every offset
    /// that puts one listing exactly at one night's distance.
    private static func offsets(nights: [Night], camps: [CampListing]) -> [Double] {
        var offsets = [0.0]
        var seen: Set<Double> = [0]
        for night in nights {
            guard let distance = night.distanceFromPutInMetres else { continue }
            for camp in camps {
                guard let mile = camp.riverMileMetres else { continue }
                if seen.insert(mile - distance).inserted { offsets.append(mile - distance) }
            }
        }
        return offsets
    }

    /// The best assignment for one offset: nights in index order against camps in increasing
    /// mile order, a camp within `mileRangeMetres` of where a night should sit scoring that
    /// night and its error. A longest-common-subsequence dynamic program over nights × camps,
    /// which is what keeps the nights in the order the camps are; more nights matched beats
    /// a smaller error.
    private static func align(nights: [Night], camps: [CampListing], offset: Double)
        -> (matches: [Int: CampListing], errorMetres: Double) {
        let nights = nights.sorted { $0.index < $1.index }
        let camps = camps.sorted { ($0.riverMileMetres ?? 0) < ($1.riverMileMetres ?? 0) }

        // The first camp further down the river than camp j: two camps printed at the same
        // mile can't both be used, so a match jumps past them.
        var further = Array(repeating: camps.count, count: camps.count)
        for j in camps.indices {
            var k = j + 1
            while k < camps.count, camps[k].riverMileMetres == camps[j].riverMileMetres { k += 1 }
            further[j] = k
        }

        let nothing = Score(matches: 0, errorMetres: 0)
        var score = Array(repeating: Array(repeating: nothing, count: camps.count + 1), count: nights.count + 1)
        var tookCamp = Array(repeating: Array(repeating: false, count: camps.count + 1), count: nights.count + 1)

        for i in stride(from: nights.count - 1, through: 0, by: -1) {
            for j in stride(from: camps.count - 1, through: 0, by: -1) {
                // Either this night goes unmatched, or this camp is left to a night further
                // down the trip.
                var best = max(score[i + 1][j], score[i][j + 1])
                var took = false
                if let distance = nights[i].distanceFromPutInMetres, let mile = camps[j].riverMileMetres {
                    let error = abs(mile - (distance + offset))
                    if error <= mileRangeMetres {
                        let ahead = score[i + 1][further[j]]
                        let withCamp = Score(matches: ahead.matches + 1, errorMetres: ahead.errorMetres + error)
                        if withCamp > best { best = withCamp; took = true }
                    }
                }
                score[i][j] = best
                tookCamp[i][j] = took
            }
        }

        var matches: [Int: CampListing] = [:]
        var i = 0, j = 0
        while i < nights.count, j < camps.count {
            if tookCamp[i][j] {
                matches[nights[i].index] = camps[j]
                i += 1; j = further[j]
            } else if score[i + 1][j] >= score[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        return (matches, score[0][0].errorMetres)
    }

    // MARK: - The stay

    /// "Mile 31.5 right on the guide's camp list", or a plain "On the guide's camp list"
    /// when the listing gives no mile to say it by.
    private static func reason(for listing: CampListing) -> String {
        guard let mile = listing.riverMile else { return "On the guide's camp list" }
        let distance = String(format: "\(listing.milesAreKilometres ? "Km" : "Mile") %.1f", mile)
        guard let side = listing.side else { return "\(distance) on the guide's camp list" }
        return "\(distance) \(side == .left ? "left" : "right") on the guide's camp list"
    }
}
