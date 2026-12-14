import Foundation
import SwiftData
import JournalCore

public enum EnrichmentKind: String, Codable, Sendable, CaseIterable {
    case weather, water, snow, placeName, summary, discovery
    /// The avalanche forecast for a backcountry day.
    case avalanche
    /// The mapped trail the day's track followed.
    case trail
}

/// A lookup that needs the network, waiting for a connection. Device-only store.
@Model
public final class EnrichmentTask {
    public var id: UUID = UUID()
    public var kindRaw: String = EnrichmentKind.weather.rawValue
    public var dayID: UUID = UUID()
    /// For `.placeName`, the visit to name.
    public var targetID: UUID?
    public var latitude: Double = 0
    public var longitude: Double = 0
    public var intervalStart: Date = Date.distantPast
    public var intervalEnd: Date = Date.distantPast
    public var attempts: Int = 0
    public var nextAttempt: Date = Date.now
    public var lastError: String?
    public var createdAt: Date = Date.now

    public static let maxAttempts = 20

    public init(kind: EnrichmentKind, dayID: UUID, coordinate: Coordinate, interval: DateInterval, targetID: UUID? = nil) {
        kindRaw = kind.rawValue; self.dayID = dayID; self.targetID = targetID
        latitude = coordinate.latitude; longitude = coordinate.longitude
        intervalStart = interval.start; intervalEnd = interval.end
    }

    public var kind: EnrichmentKind { EnrichmentKind(rawValue: kindRaw) ?? .weather }
    public var coordinate: Coordinate { Coordinate(latitude: latitude, longitude: longitude) }
    public var interval: DateInterval { DateInterval(start: intervalStart, end: max(intervalEnd, intervalStart)) }
    public var isExhausted: Bool { attempts >= Self.maxAttempts }

    /// Exponential backoff: 1 minute, doubling, capped at 6 hours.
    public func recordFailure(_ error: any Error, now: Date = .now) {
        attempts += 1
        lastError = String(describing: error)
        let delay = min(60 * pow(2, Double(attempts - 1)), 6 * 3600)
        nextAttempt = now.addingTimeInterval(delay)
    }
}
