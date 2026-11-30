import Foundation
import SwiftData
import JournalCore

/// The camp listings research has found for one trip (docs/plan.md, Nights → Research
/// wilderness camps). Device-only: it is a research cache, and keeping it out of the synced
/// store keeps the CloudKit schema unchanged. What it explains is written to each night's
/// `overnight`, which does sync.
@Model
public final class TripCampList {
    public var tripID: UUID = UUID()
    public var listingsData: Data?
    public var updatedAt: Date = Date.now

    public init(tripID: UUID) { self.tripID = tripID }

    public var listings: [CampListing] {
        get { listingsData.flatMap { try? JSONDecoder().decode([CampListing].self, from: $0) } ?? [] }
        set { listingsData = try? JSONEncoder().encode(newValue); updatedAt = .now }
    }

    /// Adds listings not already held. The same camp from a second page (same name and
    /// mile, ignoring case) is kept once; the first copy wins.
    public func merge(_ new: [CampListing]) {
        var all = listings
        var seen = Set(all.map(Self.key))
        for listing in new where seen.insert(Self.key(listing)).inserted { all.append(listing) }
        listings = all
    }

    private static func key(_ listing: CampListing) -> String {
        "\(listing.name.lowercased())|\(listing.riverMile.map { String(format: "%.2f", $0) } ?? "-")"
    }

    /// The list for `trip`, created when `create` is set and there is none yet.
    public static func forTrip(_ trip: Trip, in context: ModelContext, create: Bool = false) -> TripCampList? {
        let id = trip.id
        let descriptor = FetchDescriptor<TripCampList>(predicate: #Predicate { $0.tripID == id })
        if let existing = try? context.fetch(descriptor).first { return existing }
        guard create else { return nil }
        let list = TripCampList(tripID: id)
        context.insert(list)
        return list
    }
}
