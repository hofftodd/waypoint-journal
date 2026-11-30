import Foundation

/// One library photo as the ranking sees it (docs/plan.md, Intelligence → Photo suggestions).
/// Built in JournalPlatform from PhotoKit and Vision; ranked in JournalCore.
public struct PhotoCandidate: Codable, Hashable, Sendable, Identifiable {
    /// `PHAsset.localIdentifier`.
    public var id: String
    public var takenAt: Date
    public var coordinate: Coordinate?
    /// Vision aesthetics overall score, -1...1.
    public var aesthetics: Double
    /// Vision says it's a utility image (receipt, document, screenshot-like).
    public var isUtility: Bool
    public var isScreenshot: Bool
    public var isFavorite: Bool
    public var faceCount: Int
    /// Feature-print distance to the previous photo in time (smaller = more alike); nil for the first.
    public var distanceToPrevious: Double?
    /// Top image classification labels with confidence, e.g. ["fish": 0.8, "river": 0.6].
    public var labels: [String: Double]

    public init(id: String, takenAt: Date, coordinate: Coordinate? = nil, aesthetics: Double, isUtility: Bool = false,
                isScreenshot: Bool = false, isFavorite: Bool = false, faceCount: Int = 0,
                distanceToPrevious: Double? = nil, labels: [String: Double] = [:]) {
        self.id = id; self.takenAt = takenAt; self.coordinate = coordinate; self.aesthetics = aesthetics
        self.isUtility = isUtility; self.isScreenshot = isScreenshot; self.isFavorite = isFavorite
        self.faceCount = faceCount; self.distanceToPrevious = distanceToPrevious; self.labels = labels
    }
}

/// A ranked pick with the reason shown under it ("Sharp, well composed; only photo at Lake Hawea").
public struct PhotoSuggestion: Codable, Hashable, Sendable {
    public var id: String
    public var score: Double
    public var reason: String
    public init(id: String, score: Double, reason: String) { self.id = id; self.score = score; self.reason = reason }
}
