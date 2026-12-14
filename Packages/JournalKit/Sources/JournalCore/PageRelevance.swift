import Foundation

/// Whether a page found by a text search is about where the day happened (docs/plan.md,
/// Discovery → Search). Text search ignores location: "river trail hiking" near Bend once
/// returned Zion, the Black Canyon of the Gunnison, Mount Rushmore and WhatsApp.
public enum PageRelevance {
    /// A page whose own coordinates are this close is about here.
    public static let nearMetres: Double = 50_000
    /// A page named after something nearby may sit further off (a river's coordinates are
    /// its mouth), but not across the continent.
    public static let namedMetres: Double = 300_000

    /// - Parameters:
    ///   - pageCoordinate: the page's primary coordinates, if it has any.
    ///   - nearbyNames: names of what's around the day: map features, stops, the trail the
    ///     user typed.
    public static func isAboutHere(title: String, pageCoordinate: Coordinate?, day: Coordinate,
                                   nearbyNames: [String]) -> Bool {
        let distance = pageCoordinate.map { $0.distance(to: day) }
        if let distance, distance <= nearMetres { return true }
        guard distance.map({ $0 <= namedMetres }) ?? true else { return false }
        let name = normalized(title)
        guard name.count >= 4 else { return false }
        // "Benham Falls" may sit inside "River Trail: Aspen Camp to almost Benham Falls"; a
        // single word ("River") has to be the whole name ("Bend").
        let multiword = name.contains(" ")
        return nearbyNames.contains { multiword ? normalized($0).contains(name) : normalized($0) == name }
    }

    /// Lowercased, without a disambiguation suffix: "Deschutes River (Oregon)" → "deschutes river".
    // MARK: Worth reading

    /// Kinds of page that are near a place without being about a day out there. A geographic
    /// search returns whatever has coordinates: Maupin's high school, a radio mast, the site
    /// of a crime. And a text search returns the state the place is in.
    static let offTopic = [
        "school", "college", "university", "radio station", "television station", "tv station", "broadcast",
        "newspaper", "company", "corporation", "business", "airline", "church", "cemetery", "hospital", "prison",
        "shooting", "murder", "massacre", "killing", "crash", "disaster", "election", "politician", "footballer",
        "player", "actor", "singer", "musician", "band", "album", "film", "novel", "census", "historic house",
        "u.s. state", "state of the united states", "sovereign state", "country in", "island country",
        "region of new zealand", "province of",
        "gallery", "district council", "city council", "local government", "police station", "airport", "statue", "sculpture",
    ]

    /// Towns and counties are what a day of travel is about, and beside the point for a day
    /// on a river or a trail.
    static let settlements = ["county in", "city in", "town in", "census-designated place", "unincorporated community"]

    /// Mountains are what a hike or a ski day is about, and beside the point for a day on the
    /// water: every model read "Horse Range (Oregon)" for a day rafting the Rogue.
    static let highGround = ["mountain range", "mountain in", "mountains in", "mountain of", "summit in", "peak in", "hill in", "ridge in"]

    /// Whether a page is the wrong kind of thing to read for a journal day, from its title
    /// and the encyclopedia's one-line description. A page with no description is kept.
    public static func isOffTopic(title: String, description: String?, for activity: ActivityKind) -> Bool {
        // "2026 Silver Rail Elementary School shooting": pages that start with a year are events.
        if let first = title.split(separator: " ").first, first.count == 4, let year = Int(first), (1500...2200).contains(year) { return true }
        let text = (title + " | " + (description ?? "")).lowercased()
        if offTopic.contains(where: { text.contains($0) }) { return true }
        if [.fishing, .rafting].contains(activity), highGround.contains(where: { text.contains($0) }) { return true }
        let outdoors = ![.travel, .roadTrip, .home].contains(activity)
        return outdoors && settlements.contains { text.contains($0) }
    }

    /// The map features a day of this activity is about, most central first: the river for
    /// fishing and rafting, the peak or the hut for a hike. Their pages are read before any
    /// page that is merely nearby (rafting the Rogue from Grave Creek once read only about
    /// the creek).
    public static func subjects(of activity: ActivityKind, among features: [NearbyFeature]) -> [NearbyFeature] {
        let kinds: [String] = switch activity {
        case .fishing, .rafting: ["waterway="]
        case .hiking, .biking, .camping: ["natural=peak", "tourism=camp", "tourism=alpine_hut", "tourism=wilderness_hut", "waterway="]
        case .skiing, .backcountrySkiing: ["natural=peak"]
        case .roadTrip, .travel, .home: ["place="]
        }
        func rank(_ f: NearbyFeature) -> Int { kinds.firstIndex { f.kind.hasPrefix($0) } ?? kinds.count }
        var seen = Set<String>()
        return features.filter { rank($0) < kinds.count }
            .sorted { (rank($0), $0.distanceMetres ?? .infinity) < (rank($1), $1.distanceMetres ?? .infinity) }
            .filter { seen.insert($0.name.lowercased()).inserted }
    }

    /// Whether `title` is the page for the feature called `name`: "Rogue River (Oregon)" for
    /// "Rogue River", but not "Rogue River Wars".
    public static func isPage(_ title: String, for name: String) -> Bool {
        // Maps write "Mt. Bachelor"; the encyclopedia writes "Mount Bachelor".
        func spelled(_ s: String) -> String {
            normalized(s).replacingOccurrences(of: "mt. ", with: "mount ").replacingOccurrences(of: "mt ", with: "mount ")
        }
        let wanted = spelled(name)
        return wanted.count >= 4 && spelled(title) == wanted
    }

    static func normalized(_ s: String) -> String {
        let base = s.range(of: " (").map { String(s[..<$0.lowerBound]) } ?? s
        return base.lowercased().trimmingCharacters(in: .whitespaces)
    }
}
