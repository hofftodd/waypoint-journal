import Foundation
import SwiftData
import MapKit
import JournalCore
import JournalStore

/// A day the app isn't sure about (docs/plan.md, Which days get an entry → Asking). It has
/// no entry until the user says it was a day out.
public struct DayCandidate: Codable, Identifiable, Equatable, Sendable {
    /// The start of the day.
    public var date: Date
    /// What was seen, to finish "You …": "spent a while 45 km from home".
    public var seen: String
    public var latitude: Double?
    public var longitude: Double?
    /// The place, once looked up (needs a connection).
    public var placeName: String?

    public var id: Date { date }
    public var coordinate: Coordinate? {
        latitude.flatMap { lat in longitude.map { Coordinate(latitude: lat, longitude: $0) } }
    }

    /// "You spent a while 45 km from home, near Maupin."
    public var sentence: String {
        "You \(seen)" + (placeName.map { ", near \($0)" } ?? "") + "."
    }
}

/// The days waiting for the user's answer. Device-only (the phone is what saw them), kept
/// 30 days. Shown under "Needs you".
@MainActor @Observable
public final class DayQuestions {
    public static let shared = DayQuestions()
    private static let key = "dayCandidates"

    public private(set) var candidates: [DayCandidate] {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(candidates), forKey: Self.key) }
    }

    private init() {
        let stored = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([DayCandidate].self, from: $0) } ?? []
        let cutoff = Date.now.addingTimeInterval(-30 * 86_400)
        candidates = stored.filter { $0.date >= cutoff }
    }

    func ask(_ candidate: DayCandidate) {
        guard !candidates.contains(where: { $0.date == candidate.date }) else { return }
        candidates = (candidates + [candidate]).sorted { $0.date > $1.date }
    }

    func remove(_ date: Date) {
        let start = Calendar.current.startOfDay(for: date)
        if candidates.contains(where: { $0.date == start }) { candidates.removeAll { $0.date == start } }
    }

    /// Yes: make the entry, with the stops logged for the day. The caller drafts it.
    public func accept(_ candidate: DayCandidate, in context: ModelContext) -> JournalDay {
        let day = DayGate.make(candidate.date, in: context)
        try? context.save()
        return day
    }

    /// No: no entry for that date, and nothing at that place is asked about again.
    public func decline(_ candidate: DayCandidate) {
        DismissedDays.add(candidate.date)
        if let place = candidate.coordinate { DayGate.notTripPlaces.append(place) }
        remove(candidate.date)
    }

    /// Looks up the place names still missing. Quietly does nothing offline.
    public func namePlaces() async {
        for candidate in candidates where candidate.placeName == nil {
            guard let c = candidate.coordinate,
                  let request = MKReverseGeocodingRequest(location: CLLocation(latitude: c.latitude, longitude: c.longitude)),
                  let item = try? await request.mapItems.first else { continue }
            let name = item.addressRepresentations?.cityName ?? item.name
            if let i = candidates.firstIndex(where: { $0.date == candidate.date }) { candidates[i].placeName = name }
        }
    }
}
