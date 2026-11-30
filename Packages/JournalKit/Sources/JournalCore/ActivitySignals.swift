import Foundation

/// Movement types from CoreMotion's activity classifier.
public enum MotionKind: String, Codable, Sendable, CaseIterable {
    case stationary, walking, running, cycling, automotive, unknown
}

public struct VisitSignal: Codable, Hashable, Sendable {
    public var name: String?
    /// MapKit POI category raw value, e.g. "MKPOICategorySkiing", "MKPOICategoryRestaurant".
    public var poiCategory: String?
    public var durationSeconds: Double
    public var coordinate: Coordinate

    public init(name: String?, poiCategory: String?, durationSeconds: Double, coordinate: Coordinate) {
        self.name = name; self.poiCategory = poiCategory; self.durationSeconds = durationSeconds; self.coordinate = coordinate
    }
}

/// Everything the activity guess looks at. Built in JournalPlatform from the day's data.
public struct DaySignals: Codable, Hashable, Sendable {
    public var date: Date
    public var coordinate: Coordinate?
    public var visits: [VisitSignal]
    public var track: TrackSummary?
    /// Seconds spent in each motion type.
    public var motion: [MotionKind: Double]
    /// Vision image classification labels across the day's photos → highest confidence seen
    /// (0...1), e.g. "fish": 0.82, "snow": 0.9, "raft": 0.6, "bicycle": 0.7.
    public var photoLabels: [String: Double]
    /// Metres to the nearest river gauge, when one was looked up.
    public var nearestGaugeMetres: Double?
    /// Free text the user has typed in the entry already, if any.
    public var userText: String?
    /// Workouts from Apple Health that overlap the day.
    public var workouts: [WorkoutSignal]
    /// How far the day went from home (`HomeEstimate`), when home is known.
    public var furthestFromHomeMetres: Double?

    public init(date: Date, coordinate: Coordinate? = nil, visits: [VisitSignal] = [], track: TrackSummary? = nil,
                motion: [MotionKind: Double] = [:], photoLabels: [String: Double] = [:],
                nearestGaugeMetres: Double? = nil, userText: String? = nil, workouts: [WorkoutSignal] = [],
                furthestFromHomeMetres: Double? = nil) {
        self.date = date; self.coordinate = coordinate; self.visits = visits; self.track = track
        self.motion = motion; self.photoLabels = photoLabels; self.nearestGaugeMetres = nearestGaugeMetres
        self.userText = userText; self.workouts = workouts
        self.furthestFromHomeMetres = furthestFromHomeMetres
    }

    /// Month 1–12 in the day's hemisphere sense: winter is Dec–Feb north, Jun–Aug south.
    public var isWinter: Bool {
        let month = Calendar(identifier: .gregorian).component(.month, from: date)
        let southern = coordinate?.isSouthernHemisphere ?? false
        return southern ? (6...8).contains(month) : [12, 1, 2].contains(month)
    }
}

public struct ActivityGuess: Codable, Hashable, Sendable {
    public var kind: ActivityKind
    /// 0...1. Scores from rules are relative; the top guess is what matters.
    public var confidence: Double
    /// Short human-readable evidence, e.g. "3 h at Coronet Peak (ski area)".
    public var reasons: [String]

    public init(kind: ActivityKind, confidence: Double, reasons: [String]) {
        self.kind = kind; self.confidence = confidence; self.reasons = reasons
    }
}
