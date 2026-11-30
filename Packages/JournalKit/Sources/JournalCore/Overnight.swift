import Foundation

/// How sure the app is about where the user slept.
public enum OvernightConfidence: String, Codable, Sendable, Comparable {
    /// No night location (moving all night, no data): ask the user.
    case unknown
    /// A location but no name the app could find nearby: ask the user to name it.
    case locationOnly
    /// Named from the nearest landmark ("Camp on the Shotover, 2 km below Skippers Bridge").
    case described
    /// Matched to a camp found by research (a river guide's camp list); ask the user to confirm.
    case researched
    /// Matched a named campsite, hut or lodging within range.
    case named
    /// The user entered or confirmed it. Never replaced automatically.
    case confirmed

    private var rank: Int { [.unknown, .locationOnly, .described, .researched, .named, .confirmed].firstIndex(of: self)! }
    public static func < (a: Self, b: Self) -> Bool { a.rank < b.rank }
}

/// Where the user spent the night after a day (docs/plan.md, Nights). Stored on the
/// evening's `JournalDay`.
public struct OvernightStay: Codable, Hashable, Sendable {
    /// `.campsite`, `.lodging` or `.hut`, with name, coordinate and notes.
    public var waypoint: Waypoint
    public var confidence: OvernightConfidence
    /// Why the app thinks so, for the UI ("8 h here overnight; DOC campsite 40 m away").
    public var reason: String
    /// Hours spent at the location between 21:00 and 06:00 local.
    public var hoursAtLocation: Double

    public init(waypoint: Waypoint, confidence: OvernightConfidence, reason: String, hoursAtLocation: Double) {
        self.waypoint = waypoint; self.confidence = confidence; self.reason = reason; self.hoursAtLocation = hoursAtLocation
    }

    /// The morning prompt asks when the app couldn't name the place.
    public var needsUser: Bool { confidence <= .locationOnly }
    /// A researched match the user should confirm.
    public var needsConfirmation: Bool { confidence == .researched }
}

public enum RiverSide: String, Codable, Sendable { case left, right }

/// A camp from a river or trail guide, found by research (docs/plan.md, Nights).
public struct CampListing: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// Distance along the river or trail as the source states it, in `mileUnit`.
    public var riverMile: Double?
    public var mileUnit: UnitKind?          // .distance means the source's miles; see `riverMileMetres`
    public var milesAreKilometres: Bool
    public var coordinate: Coordinate?
    public var side: RiverSide?
    public var description: String
    public var sourceURL: URL
    public var quote: String

    public init(id: UUID = UUID(), name: String, riverMile: Double? = nil, milesAreKilometres: Bool = false,
                coordinate: Coordinate? = nil, side: RiverSide? = nil, description: String = "",
                sourceURL: URL, quote: String) {
        self.id = id; self.name = name; self.riverMile = riverMile; self.mileUnit = riverMile == nil ? nil : .distance
        self.milesAreKilometres = milesAreKilometres; self.coordinate = coordinate; self.side = side
        self.description = description; self.sourceURL = sourceURL; self.quote = quote
    }

    /// The listed position in metres from the river's or trail's mile 0.
    public var riverMileMetres: Double? {
        riverMile.map { $0 * (milesAreKilometres ? 1000 : 1609.344) }
    }
}
