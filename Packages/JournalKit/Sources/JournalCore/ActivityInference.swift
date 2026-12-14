import Foundation

/// Rules that turn a day's signals into scored activity guesses (docs/plan.md, Activity
/// choice, step 1). The on-device model sees these scores as evidence and makes the final
/// pick; when no model is available the top guess here is used. Scores are relative.
public enum ActivityInference {
    public static func guesses(_ s: DaySignals) -> [ActivityGuess] {
        var score: [ActivityKind: Double] = [:]
        var reasons: [ActivityKind: [String]] = [:]
        func add(_ kind: ActivityKind, _ points: Double, _ why: String) {
            score[kind, default: 0] += points
            reasons[kind, default: []].append(why)
        }
        func hours(_ seconds: Double) -> String { String(format: "%.1f h", seconds / 3600) }

        // Places (MapKit POI categories and names).
        for v in s.visits where v.durationSeconds >= 20 * 60 {
            let place = v.name ?? "a stop"
            let category = v.poiCategory ?? ""
            let name = (v.name ?? "").lowercased()
            if category.contains("Skiing") || name.contains("ski area") || name.contains("ski field") {
                add(.skiing, 3, "\(hours(v.durationSeconds)) at \(place) (ski area)")
            }
            if category.contains("Campground") || name.contains("campsite") || name.contains("campground") || name.contains("holiday park") {
                add(.camping, 2, "stopped at \(place) (campground)")
            }
            if category.contains("Hiking") || category.contains("NationalPark") || name.contains("track") || name.contains("trailhead") {
                add(.hiking, 1.5, "\(place) (trail or park)")
            }
            if category.contains("Fishing") || name.contains("boat ramp") || name.contains("fishing access") {
                add(.fishing, 2, "\(place) (fishing access)")
            }
            if category.contains("Museum") || category.contains("Landmark") || category.contains("Restaurant") || category.contains("Cafe") {
                add(.travel, 0.5, "\(place)")
            }
        }

        // Workouts: the user said what they were doing, so this outweighs everything else.
        // Apple has no backcountry type, so a hike or ski workout whose track climbed on skins
        // and skied down is a tour.
        let touring = (s.track?.tourLaps ?? 0) > 0
        for w in s.workouts where w.durationSeconds >= 20 * 60 {
            guard var kind = w.kind else { continue }
            if touring, [.hiking, .skiing].contains(kind) { kind = .backcountrySkiing }
            var why = "\(w.name) workout, \(hours(w.durationSeconds))"
            if let d = w.distanceMetres, d > 0 { why += String(format: ", %.1f km", d / 1000) }
            add(kind, 4 + min(w.durationSeconds / 3600, 4) * 0.5, why)
        }

        // Movement.
        let walking = s.motion[.walking, default: 0] + s.motion[.running, default: 0]
        let cycling = s.motion[.cycling, default: 0]
        let driving = s.motion[.automotive, default: 0]
        if cycling >= 45 * 60 { add(.biking, 2 + min(cycling / 3600, 4) * 0.5, "\(hours(cycling)) cycling") }
        if walking >= 2 * 3600 { add(.hiking, 1 + min(walking / 3600, 6) * 0.3, "\(hours(walking)) on foot") }
        if driving >= 3 * 3600 { add(.roadTrip, 1.5 + min(driving / 3600, 8) * 0.25, "\(hours(driving)) driving") }

        // Track shape.
        if let t = s.track {
            if t.skiRuns >= 2 { add(.skiing, 2 + Double(min(t.skiRuns, 15)) * 0.2, "\(t.skiRuns) lift-and-run laps") }
            if t.tourLaps > 0 {
                add(.backcountrySkiing, 2.5 + Double(min(t.tourLaps, 6)) * 0.3,
                    "\(t.tourLaps) skin-and-ski \(t.tourLaps == 1 ? "lap" : "laps"), \(Int(t.skinVerticalMetres)) m skinned")
            }
            if t.elevationGainMetres >= 400, walking >= 3600 { add(.hiking, 1.5, "\(Int(t.elevationGainMetres)) m of climbing on foot") }
            if t.elevationGainMetres >= 300, cycling >= 3600 { add(.biking, 1, "\(Int(t.elevationGainMetres)) m of climbing on a bike") }
            // Steady 1–4 m/s with little climbing near a river: drifting downstream.
            if let gauge = s.nearestGaugeMetres, gauge < 3000, t.movingTimeSeconds >= 2 * 3600,
               (1...4).contains(t.averageMovingSpeedMPS), t.elevationGainMetres < 100, cycling < 1800, driving < 1800 {
                add(.rafting, 2.5, "hours moving at river speed along a river")
            }
        }

        // Photos (Vision labels).
        let p = s.photoLabels
        func label(_ names: [String]) -> Double { names.compactMap { p[$0] }.max() ?? 0 }
        let fish = label(["fish", "trout", "salmon", "fishing", "fishing_rod"])
        if fish > 0.4 { add(.fishing, 2 * fish, "fish in your photos") }
        let snow = label(["snow", "skiing", "ski", "snowboarding"])
        if snow > 0.4 { add(.skiing, (s.isWinter ? 1.5 : 0.7) * snow, "snow in your photos") }
        let raft = label(["raft", "rafting", "kayak", "canoe", "paddle"])
        if raft > 0.4 { add(.rafting, 2 * raft, "boats in your photos") }
        let bike = label(["bicycle", "bike", "cycling", "mountain_bike"])
        if bike > 0.4 { add(.biking, 1.5 * bike, "bikes in your photos") }
        let tent = label(["tent", "camping", "campfire", "sleeping_bag"])
        if tent > 0.4 { add(.camping, 1.5 * tent, "a camp in your photos") }
        let trail = label(["hiking", "trail", "mountain", "backpack"])
        if trail > 0.4 { add(.hiking, 0.8 * trail, "trail or mountain photos") }

        // Near a river gauge with fish or a fishing stop: lean fishing over rafting.
        if let gauge = s.nearestGaugeMetres, gauge < 2000, fish > 0.4 { add(.fishing, 0.5, "near a river") }

        // Words the user has already written.
        if let text = s.userText?.lowercased(), !text.isEmpty {
            let words: [(ActivityKind, [String])] = [
                (.fishing, ["fish", "trout", "fly", "caught", "hatch"]), (.skiing, ["ski", "powder", "lift", "run"]),
                (.backcountrySkiing, ["skin", "touring", "backcountry", "splitboard", "avalanche", "transition"]),
                (.hiking, ["hike", "trail", "summit", "track"]), (.biking, ["bike", "ride", "cycled"]),
                (.rafting, ["raft", "rapid", "paddle", "river trip"]), (.camping, ["camp", "tent", "campsite"]),
                (.roadTrip, ["drove", "road trip", "drive"]),
            ]
            for (kind, keys) in words where keys.contains(where: text.contains) { add(kind, 1, "you wrote about it") }
        }

        // Near home or away: the fallback when nothing else stands out. Home is the default.
        if let away = s.furthestFromHomeMetres, away >= DayWorthiness.awayMetres {
            add(.travel, 1, String(format: "%.0f km from home", away / 1000))
        } else if let away = s.furthestFromHomeMetres {
            add(.home, 1, away < 1000 ? "stayed home" : "stayed near home")
        } else {
            add(.home, 0.5, "default")
        }

        let total = score.values.reduce(0, +)
        return score
            .map { ActivityGuess(kind: $0.key, confidence: total > 0 ? $0.value / total : 0, reasons: reasons[$0.key] ?? []) }
            .sorted { $0.confidence != $1.confidence ? $0.confidence > $1.confidence : $0.kind.rawValue < $1.kind.rawValue }
    }
}
