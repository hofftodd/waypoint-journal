import Foundation

/// The kind of control a field needs and the type of value it holds.
public enum FieldKind: Codable, Hashable, Sendable {
    case text
    case longText
    case number(UnitKind)
    case integer
    case toggle
    case choice([String])
    case people
    case catches
    /// A list of pins of these kinds, edited in the form and shown on the map.
    case waypoints([WaypointKind])
}

/// Where a draft gets a field's value. `.manual` fields are left for the user.
public enum FieldSource: String, Codable, Hashable, Sendable {
    case manual
    // weather (WeatherKit)
    case weatherSummary, airTempHigh, airTempLow, wind, precipitation
    // water gauge
    case waterBody, gaugeName, waterTemp, waterFlow, waterStage
    // snow station
    case newSnow24h, snowDepth, snowStation
    // avalanche forecast (avalanche.org)
    case avalancheDanger, avalancheProblems
    // places and track
    case primaryPlace, placesVisited, foodPlaces
    /// The mapped trail or route the day's track followed (`TrailMatcher`); the main place until that's known.
    case trailName
    // pins dropped during the day; overnight stops proposed as campsites
    case waypoints, overnightStop
    case trackDistance, elevationGain, movingTime, highPoint, skiRuns, skiVertical, maxSpeed, averageSpeed, drivingTime
    // a ski tour's laps (`TrackSummary.tourLegs`)
    case tourLaps, skinVertical, skinTime, tourDescent
    // Apple Health workouts
    case averageHeartRate, activeEnergy
    /// Whether the day's workouts were indoors (a trainer, a gym): the summary leaves the
    /// weather out.
    case indoorWorkout
}

public struct FieldSpec: Codable, Hashable, Sendable, Identifiable {
    /// Stable id such as `fishing.waterTemp`. Saved entries key values by it; never rename.
    public var id: String
    public var label: String
    public var kind: FieldKind
    public var source: FieldSource
    /// Section heading the form groups this field under.
    public var section: String
    public var placeholder: String?

    public init(_ id: String, _ label: String, _ kind: FieldKind, source: FieldSource = .manual,
                section: String, placeholder: String? = nil) {
        self.id = id; self.label = label; self.kind = kind; self.source = source
        self.section = section; self.placeholder = placeholder
    }
}

public struct Catch: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var species: String
    public var lengthCm: Double?
    public var weightKg: Double?
    /// The fly, lure or bait it took.
    public var method: String
    public var time: Date?
    /// Where it was caught, when known (also shown as a pin).
    public var coordinate: Coordinate?
    public var released: Bool
    public var notes: String

    public init(id: UUID = UUID(), species: String = "", lengthCm: Double? = nil, weightKg: Double? = nil,
                method: String = "", time: Date? = nil, coordinate: Coordinate? = nil, released: Bool = true, notes: String = "") {
        self.id = id; self.species = species; self.lengthCm = lengthCm; self.weightKg = weightKg
        self.method = method; self.time = time; self.coordinate = coordinate; self.released = released; self.notes = notes
    }
}

public enum FieldValue: Codable, Hashable, Sendable {
    case text(String)
    case number(Double)
    case integer(Int)
    case bool(Bool)
    case people([String])
    case catches([Catch])
    case waypoints([Waypoint])
}

/// A day's activity field values plus which ones the user has edited.
/// Enrichment only writes fields the user hasn't touched.
public struct FieldValues: Codable, Hashable, Sendable {
    public var values: [String: FieldValue]
    public var userEdited: Set<String>

    public init(values: [String: FieldValue] = [:], userEdited: Set<String> = []) {
        self.values = values; self.userEdited = userEdited
    }

    public subscript(id: String) -> FieldValue? { values[id] }

    /// A value typed by the user.
    public mutating func setByUser(_ id: String, _ value: FieldValue?) {
        values[id] = value
        userEdited.insert(id)
    }

    /// A value from a draft or enrichment; ignored if the user already edited the field.
    public mutating func setAutomatically(_ id: String, _ value: FieldValue?) {
        guard !userEdited.contains(id) else { return }
        values[id] = value
    }
}
