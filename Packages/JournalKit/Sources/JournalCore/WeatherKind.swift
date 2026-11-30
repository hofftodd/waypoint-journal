import Foundation

/// The weather a day had, as a small set of kinds with an icon each (docs/plan.md, UI
/// conventions → Weather). A day can have several ("Rain, Windy"). The day's Weather field
/// stores them as their titles joined by ", ", so it stays readable text in synced data,
/// and anything WeatherKit or the user wrote maps back onto kinds.
public enum WeatherKind: String, Codable, CaseIterable, Hashable, Sendable {
    case sunny, partlyCloudy, cloudy, fog, haze, drizzle, rain, heavyRain, thunderstorm,
         snow, sleet, hail, windy

    public var title: String {
        switch self {
        case .sunny: "Sunny"
        case .partlyCloudy: "Partly cloudy"
        case .cloudy: "Cloudy"
        case .fog: "Fog"
        case .haze: "Haze"
        case .drizzle: "Drizzle"
        case .rain: "Rain"
        case .heavyRain: "Heavy rain"
        case .thunderstorm: "Thunderstorms"
        case .snow: "Snow"
        case .sleet: "Sleet"
        case .hail: "Hail"
        case .windy: "Windy"
        }
    }

    /// SF Symbol; the `.fill` variants carry Apple's weather colours in multicolor mode.
    public var symbol: String {
        switch self {
        case .sunny: "sun.max.fill"
        case .partlyCloudy: "cloud.sun.fill"
        case .cloudy: "cloud.fill"
        case .fog: "cloud.fog.fill"
        case .haze: "sun.haze.fill"
        case .drizzle: "cloud.drizzle.fill"
        case .rain: "cloud.rain.fill"
        case .heavyRain: "cloud.heavyrain.fill"
        case .thunderstorm: "cloud.bolt.rain.fill"
        case .snow: "cloud.snow.fill"
        case .sleet: "cloud.sleet.fill"
        case .hail: "cloud.hail.fill"
        case .windy: "wind"
        }
    }

    /// Kinds named in free text, in the order they appear (wind last): WeatherKit's descriptions
    /// ("Mostly Clear", "Scattered Thunderstorms", "Blowing Snow"), and what people type
    /// ("sunny and windy", "showers", "bluebird").
    public static func kinds(in text: String) -> [WeatherKind] {
        let lower = text.lowercased()
        var found: [(kind: WeatherKind, at: String.Index)] = []
        func note(_ kind: WeatherKind, _ words: [String]) {
            guard !found.contains(where: { $0.kind == kind }) else { return }
            if let at = words.compactMap({ lower.range(of: $0)?.lowerBound }).min() { found.append((kind, at)) }
        }
        // Most specific first: "thunder" rain is a storm, "heavy rain" is not plain rain.
        note(.thunderstorm, ["thunder", "lightning", "storm"])
        note(.hail, ["hail"])
        note(.sleet, ["sleet", "freezing rain", "wintry mix", "ice pellets"])
        note(.snow, ["snow", "flurr", "blizzard"])
        note(.heavyRain, ["heavy rain", "downpour", "pouring", "torrential"])
        note(.drizzle, ["drizzle", "mist"])
        if !found.contains(where: { [.heavyRain, .thunderstorm, .sleet].contains($0.kind) }) {
            note(.rain, ["rain", "shower", "wet"])
        }
        note(.fog, ["fog"])
        note(.haze, ["haze", "hazy", "smok", "dust"])
        note(.partlyCloudy, ["partly", "mostly clear", "mostly sunny", "few clouds", "sun and cloud", "broken cloud", "scattered cloud"])
        if !found.contains(where: { $0.kind == .partlyCloudy }) {
            note(.cloudy, ["cloud", "overcast", "grey", "gray", "mostly cloudy"])
            note(.sunny, ["sun", "clear", "fine", "bluebird", "fair", "hot"])
        }
        note(.windy, ["wind", "breez", "gust", "blustery", "blowing"])
        // Text order, but wind always last: it qualifies the sky ("Snow, Windy").
        return found.sorted { ($0.kind == .windy ? 1 : 0, $0.at) < ($1.kind == .windy ? 1 : 0, $1.at) }.map(\.kind)
    }

    /// How a set of kinds is stored in the Weather field.
    public static func text(for kinds: [WeatherKind]) -> String {
        kinds.map(\.title).joined(separator: ", ")
    }

    /// The day's kinds from WeatherKit's description plus its wind: a breezy day gets the
    /// wind icon even when the description is only about cloud.
    public static func kinds(condition: String, windKph: Double?) -> [WeatherKind] {
        var kinds = kinds(in: condition)
        if let wind = windKph, wind >= 30, !kinds.contains(.windy) { kinds.append(.windy) }
        return kinds
    }
}
