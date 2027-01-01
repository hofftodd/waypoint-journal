import Foundation
import JournalCore

/// When the app's own AI and lookups run again on a day (docs/plan.md, When AI runs again).
/// Each automatic run records what it was based on; it runs again only when that changes:
/// the day moves, its activity changes, a track arrives (a watch workout), or the day ends.
/// Update with AI always runs everything.
public extension JournalDay {
    /// What a run named `name` (an `EnrichmentKind` raw value, or "activity") depends on.
    /// Built from synced data only, so every device works out the same answer.
    func runBasis(_ name: String, now: Date = .now) -> String {
        let place = coordinate.map { String(format: "%.2f,%.2f", $0.latitude, $0.longitude) } ?? "-"
        let over = now >= interval.end ? "over" : "open"
        let track = trackSummary.map { "\(Int($0.distanceMetres / 1000))km" } ?? "no track"
        let hasTrack = trackSummary == nil ? "no track" : "track"
        let parts: [String] = switch name {
        case EnrichmentKind.weather.rawValue: [place, over]
        case EnrichmentKind.water.rawValue, EnrichmentKind.snow.rawValue, EnrichmentKind.avalanche.rawValue:
            [place, activity.rawValue, over]
        case EnrichmentKind.discovery.rawValue: [place, activity.rawValue, hasTrack]
        case EnrichmentKind.trail.rawValue: [activity.rawValue, track]
        case "activity": [place, track, "\(sortedVisits.count) stops", over]
        default:   // the summary: everything it writes from
            [place, activity.rawValue, track, "\(activityVisits.count) stops",
             overnight?.waypoint.name ?? "-", conditions.weather == nil ? "no weather" : "weather", trailName ?? "-", over,
             "w\(DayWriter.basisVersion)"]
                // Only when there is one, so a day without a drive after keeps the basis it had.
                + (travelAfter().map { [$0] } ?? [])
                + (isIndoor ? ["indoor"] : [])
        }
        return parts.joined(separator: " · ")
    }

    /// The trail or route the app or the user put in the activity's trail field.
    var trailName: String? {
        ActivityCatalog.fields(for: activity).first { $0.source == .trailName }
            .flatMap { spec in if case .text(let t) = fields[spec.id], !t.isEmpty { t } else { nil } }
    }

    /// Whether the automatic run `name` has nothing new to work from.
    func ranOnCurrentBasis(_ name: String, now: Date = .now) -> Bool {
        conditions.basis?[name] == runBasis(name, now: now)
    }

    /// Note that `name` ran on what the day has now.
    func recordRun(_ name: String, now: Date = .now) {
        var c = conditions
        c.basis = (c.basis ?? [:]).merging([name: runBasis(name, now: now)]) { _, new in new }
        conditions = c
    }
}
