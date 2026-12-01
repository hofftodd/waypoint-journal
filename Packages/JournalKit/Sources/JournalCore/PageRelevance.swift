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
    static func normalized(_ s: String) -> String {
        let base = s.range(of: " (").map { String(s[..<$0.lowerBound]) } ?? s
        return base.lowercased().trimmingCharacters(in: .whitespaces)
    }
}
