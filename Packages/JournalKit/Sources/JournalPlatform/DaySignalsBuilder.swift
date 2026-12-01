import Foundation
import SwiftData
#if os(iOS)
import CoreMotion
#endif
import JournalCore
import JournalStore

/// Gathers the evidence for a day's activity guess (docs/plan.md, Activity choice).
@MainActor
public enum DaySignalsBuilder {
    /// The day's raw fixes, oldest first, from the device-only store.
    public static func samples(for day: JournalDay, in context: ModelContext) -> [TrackPoint] {
        let start = day.interval.start, end = day.interval.end
        let descriptor = FetchDescriptor<LocationSample>(
            predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end },
            sortBy: [SortDescriptor(\.timestamp)])
        let all = (try? context.fetch(descriptor)) ?? []
        // A recorded route (a watch workout, an in-app recording) is the day's track; the
        // phone's occasional background fixes only stand in when there's none. Mixing them
        // drew a straight line from home to the trailhead.
        let recorded = all.filter(\.isActivityRecording)
        return (recorded.count >= 10 ? recorded : all).map(\.trackPoint)
    }

    public static func signals(for day: JournalDay, photos: [PhotoCandidate], in context: ModelContext) async -> DaySignals {
        let points = samples(for: day, in: context)
        let track = points.count >= 10 ? TrackAnalysis.summarize(points) : day.trackSummary
        var labels: [String: Double] = [:]
        for photo in photos { labels.merge(photo.labels, uniquingKeysWith: max) }
        return DaySignals(
            date: day.date,
            coordinate: day.coordinate,
            visits: day.sortedVisits.map {
                VisitSignal(name: $0.name, poiCategory: $0.poiCategory, durationSeconds: $0.duration ?? 0, coordinate: $0.coordinate)
            },
            track: track,
            motion: await motion(in: day.interval),
            photoLabels: labels,
            nearestGaugeMetres: day.conditions.water?.source.distanceMetres
                ?? day.coordinate.flatMap { c in day.conditions.water.map { c.distance(to: $0.gauge.coordinate) } },
            userText: day.entryPlainText.isEmpty ? nil : String(Markdown.plainText(day.entryMarkdown).prefix(2000))
        )
    }

    /// Seconds per motion type from CoreMotion's history (kept by iOS for 7 days).
    static func motion(in interval: DateInterval) async -> [MotionKind: Double] {
        #if os(iOS)
        guard CMMotionActivityManager.isActivityAvailable() else { return [:] }
        let manager = CMMotionActivityManager()
        let cap = min(interval.end, .now)
        // Total up inside the callback so only Sendable values cross the continuation.
        return await withCheckedContinuation { continuation in
            manager.queryActivityStarting(from: interval.start, to: interval.end, to: .main) { list, _ in
                let activities = list ?? []
                var totals: [MotionKind: Double] = [:]
                for (i, a) in activities.enumerated() where a.confidence != .low {
                    let end = i + 1 < activities.count ? activities[i + 1].startDate : cap
                    let seconds = max(0, min(end.timeIntervalSince(a.startDate), 3 * 3600))
                    let kind: MotionKind = a.cycling ? .cycling : a.automotive ? .automotive : a.running ? .running
                        : a.walking ? .walking : a.stationary ? .stationary : .unknown
                    totals[kind, default: 0] += seconds
                }
                continuation.resume(returning: totals)
            }
        }
        #else
        return [:]
        #endif
    }
}
