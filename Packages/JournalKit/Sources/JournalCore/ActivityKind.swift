import Foundation

public enum ActivityKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case fishing, skiing, hiking, biking, rafting, roadTrip, sightseeing

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fishing: "Fishing"
        case .skiing: "Skiing"
        case .hiking: "Hiking"
        case .biking: "Bike trip"
        case .rafting: "Rafting"
        case .roadTrip: "Road trip"
        case .sightseeing: "Sightseeing"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .fishing: "fish"
        case .skiing: "figure.skiing.downhill"
        case .hiking: "figure.hiking"
        case .biking: "bicycle"
        case .rafting: "figure.water.fitness"
        case .roadTrip: "car.side"
        case .sightseeing: "building.columns"
        }
    }
}
