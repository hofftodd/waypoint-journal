import Foundation

public enum ActivityKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case home, fishing, skiing, backcountrySkiing, hiking, biking, rafting, camping, roadTrip, travel

    public var id: String { rawValue }

    /// What a day is until the AI or the user picks something more specific.
    public static let defaultKind: ActivityKind = .home

    public var title: String {
        switch self {
        case .home: "Home"
        case .fishing: "Fishing"
        case .skiing: "Alpine skiing"
        case .backcountrySkiing: "Backcountry skiing"
        case .hiking: "Hiking"
        case .biking: "Bike trip"
        case .rafting: "Rafting"
        case .camping: "Camping"
        case .roadTrip: "Road trip"
        case .travel: "Travel"
        }
    }

    /// Whether a day of this activity is only its activity: a ski day's entry is the time on
    /// the mountain, so the shops on the way home stay out of its places, map, photos and
    /// summary (`ActivitySpan`). Other days tell the whole day.
    public var keepsToItsSpan: Bool { self == .skiing || self == .backcountrySkiing }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .home: "house"
        case .fishing: "fish"
        case .skiing: "figure.skiing.downhill"
        case .backcountrySkiing: "figure.skiing.crosscountry"
        case .hiking: "figure.hiking"
        case .biking: "bicycle"
        case .rafting: "figure.water.fitness"
        case .camping: "tent"
        case .roadTrip: "car.side"
        case .travel: "suitcase"
        }
    }
}
