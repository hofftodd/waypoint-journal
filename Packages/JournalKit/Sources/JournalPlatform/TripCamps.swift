import Foundation
import SwiftData
import JournalCore
import JournalStore

/// Trip-wide camp matching (docs/plan.md, Nights → Research wilderness camps): every camp
/// listing research has found for a trip, against every night of it at once, so a guide
/// that only gives river miles can still name the nights (CampMatcher). Runs on device and
/// offline once the listings are cached.
@MainActor
enum TripCamps {
    /// Adds `listings` to the trip's cache, then re-aligns the trip's nights.
    static func add(_ listings: [CampListing], to trip: Trip, in context: ModelContext) {
        TripCampList.forTrip(trip, in: context, create: true)?.merge(listings)
        align(trip, in: context)
    }

    /// Matches the trip's located nights to its cached listings and suggests a stay for
    /// each match. Never replaces a confirmed night, or one already named as well.
    static func align(_ trip: Trip, in context: ModelContext) {
        guard let listings = TripCampList.forTrip(trip, in: context)?.listings, !listings.isEmpty else { return }
        let days = trip.allDays
        guard let first = days.first, let last = days.last else { return }

        let track = samples(from: first.interval.start, to: last.interval.end.addingTimeInterval(6 * 3600), in: context)
        var nights: [CampMatcher.Night] = []
        for (index, day) in days.enumerated() {
            guard let coordinate = day.overnight?.waypoint.coordinate else { continue }
            nights.append(CampMatcher.Night(
                index: index, coordinate: coordinate,
                distanceFromPutInMetres: CampMatcher.distanceAlongTrack(to: coordinate, track: track, from: nil)))
        }

        for (index, listing) in CampMatcher.match(nights: nights, listings: listings) {
            let day = days[index]
            guard let stay = day.overnight, let coordinate = stay.waypoint.coordinate else { continue }
            day.suggestOvernight(CampMatcher.stay(for: listing, at: coordinate, hours: stay.hoursAtLocation))
        }
    }

    /// The trip's fixes in time order. A recorded track, when there is one, is denser and
    /// better than background fixes, so it is used on its own.
    private static func samples(from start: Date, to end: Date, in context: ModelContext) -> [TrackPoint] {
        let descriptor = FetchDescriptor<LocationSample>(
            predicate: #Predicate { $0.timestamp >= start && $0.timestamp < end },
            sortBy: [SortDescriptor(\.timestamp)])
        let all = (try? context.fetch(descriptor)) ?? []
        let recorded = all.filter(\.isActivityRecording)
        return (recorded.count >= 50 ? recorded : all).map(\.trackPoint)
    }

    /// The UTM zone a camp atlas near `coordinate` prints its positions in.
    static func utmZone(for coordinate: Coordinate) -> Int {
        min(60, max(1, Int((coordinate.longitude + 180) / 6) + 1))
    }
}
