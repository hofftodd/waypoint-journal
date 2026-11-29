import Foundation

public enum WaypointKind: String, Codable, Sendable, CaseIterable {
    case rapid, campsite, lodging, putIn, takeOut, scout, portage, swim, catchSpot, viewpoint, hut, other

    public var title: String {
        switch self {
        case .rapid: "Rapid"
        case .campsite: "Campsite"
        case .lodging: "Lodging"
        case .putIn: "Put-in"
        case .takeOut: "Take-out"
        case .scout: "Scout"
        case .portage: "Portage"
        case .swim: "Swim"
        case .catchSpot: "Fish"
        case .viewpoint: "Viewpoint"
        case .hut: "Hut"
        case .other: "Pin"
        }
    }

    public var symbol: String {
        switch self {
        case .rapid: "water.waves"
        case .campsite: "tent"
        case .lodging: "bed.double"
        case .putIn: "arrow.down.to.line"
        case .takeOut: "arrow.up.to.line"
        case .scout: "binoculars"
        case .portage: "figure.walk"
        case .swim: "figure.pool.swim"
        case .catchSpot: "fish"
        case .viewpoint: "eye"
        case .hut: "house"
        case .other: "mappin"
        }
    }
}

/// A pin the user drops (one tap, works offline) or the app proposes (an overnight stop
/// becomes a campsite). Shown on the day and trip maps.
public struct Waypoint: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: WaypointKind
    public var name: String
    public var coordinate: Coordinate?
    public var time: Date?
    /// Rapids: "I"..."V" or "III+"; empty otherwise.
    public var grade: String
    /// Rapids: the line taken; campsites: water, shade, crowding; lodging: B&B, motel, hut and
    /// what it was like; anything else: free notes.
    public var notes: String
    /// Proposed by the app and not yet confirmed by the user.
    public var isSuggested: Bool

    public init(id: UUID = UUID(), kind: WaypointKind, name: String = "", coordinate: Coordinate? = nil,
                time: Date? = nil, grade: String = "", notes: String = "", isSuggested: Bool = false) {
        self.id = id; self.kind = kind; self.name = name; self.coordinate = coordinate; self.time = time
        self.grade = grade; self.notes = notes; self.isSuggested = isSuggested
    }
}
