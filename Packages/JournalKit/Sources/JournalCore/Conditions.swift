import Foundation

/// Where a value came from, shown next to it in the UI.
public struct DataSource: Codable, Hashable, Sendable {
    public var providerID: String          // "usgs", "snotel", "weatherkit", "open-meteo", ...
    public var stationID: String?
    public var stationName: String?
    public var distanceMetres: Double?
    public var fetchedAt: Date
    /// Required attribution text, e.g. "USGS Water Data", "Weather".
    public var attribution: String
    /// True for model output rather than a measurement (Open-Meteo snow depth).
    public var isModelled: Bool

    public init(providerID: String, stationID: String? = nil, stationName: String? = nil,
                distanceMetres: Double? = nil, fetchedAt: Date = .now, attribution: String, isModelled: Bool = false) {
        self.providerID = providerID; self.stationID = stationID; self.stationName = stationName
        self.distanceMetres = distanceMetres; self.fetchedAt = fetchedAt; self.attribution = attribution
        self.isModelled = isModelled
    }
}

/// Minimum, mean and maximum of a series over the day. All in SI units.
public struct DailyRange: Codable, Hashable, Sendable {
    public var min: Double
    public var mean: Double
    public var max: Double
    public init(min: Double, mean: Double, max: Double) { self.min = min; self.mean = mean; self.max = max }

    /// nil for an empty series.
    public init?(_ values: [Double]) {
        guard let lo = values.min(), let hi = values.max() else { return nil }
        self.init(min: lo, mean: values.reduce(0, +) / Double(values.count), max: hi)
    }
}

public struct WeatherSummary: Codable, Hashable, Sendable {
    public var condition: String           // "Partly cloudy"
    public var symbol: String              // SF Symbol from WeatherKit
    public var highC: Double?
    public var lowC: Double?
    public var precipitationMM: Double?
    public var snowfallCm: Double?
    public var windKph: Double?
    public var windDirection: String?      // "NW"
    public var sunrise: Date?
    public var sunset: Date?
    public var source: DataSource

    public init(condition: String, symbol: String, highC: Double? = nil, lowC: Double? = nil,
                precipitationMM: Double? = nil, snowfallCm: Double? = nil, windKph: Double? = nil,
                windDirection: String? = nil, sunrise: Date? = nil, sunset: Date? = nil, source: DataSource) {
        self.condition = condition; self.symbol = symbol; self.highC = highC; self.lowC = lowC
        self.precipitationMM = precipitationMM; self.snowfallCm = snowfallCm; self.windKph = windKph
        self.windDirection = windDirection; self.sunrise = sunrise; self.sunset = sunset; self.source = source
    }
}

public struct Gauge: Codable, Hashable, Sendable, Identifiable {
    public var id: String                  // provider's station id, e.g. "USGS-06192500"
    public var name: String                // "Yellowstone River near Livingston MT"
    public var coordinate: Coordinate
    /// The river or lake, when the provider says (otherwise parsed from `name`).
    public var waterBody: String?
    public var providerID: String

    public init(id: String, name: String, coordinate: Coordinate, waterBody: String? = nil, providerID: String) {
        self.id = id; self.name = name; self.coordinate = coordinate; self.waterBody = waterBody; self.providerID = providerID
    }
}

public struct WaterReading: Codable, Hashable, Sendable {
    public var gauge: Gauge
    public var flow: DailyRange?           // m³/s
    public var stage: DailyRange?          // m
    public var temperature: DailyRange?    // °C
    public var source: DataSource

    public init(gauge: Gauge, flow: DailyRange? = nil, stage: DailyRange? = nil,
                temperature: DailyRange? = nil, source: DataSource) {
        self.gauge = gauge; self.flow = flow; self.stage = stage; self.temperature = temperature; self.source = source
    }

    public var isEmpty: Bool { flow == nil && stage == nil && temperature == nil }
}

public struct SnowReport: Codable, Hashable, Sendable {
    public var newSnow24hCm: Double?
    public var depthCm: Double?
    public var snowWaterEquivalentCm: Double?
    public var source: DataSource

    public init(newSnow24hCm: Double? = nil, depthCm: Double? = nil, snowWaterEquivalentCm: Double? = nil, source: DataSource) {
        self.newSnow24hCm = newSnow24hCm; self.depthCm = depthCm
        self.snowWaterEquivalentCm = snowWaterEquivalentCm; self.source = source
    }
}

/// Everything looked up about a day's conditions. Stored on `JournalDay` as JSON.
public struct ConditionsSnapshot: Codable, Hashable, Sendable {
    public var weather: WeatherSummary?
    public var water: WaterReading?
    public var snow: SnowReport?
    /// The avalanche center's forecast for the day's zone (backcountry days).
    public var avalanche: AvalancheForecast?
    /// What each automatic run (lookups, summary, research, activity) last used, by name:
    /// automatic runs repeat only when this changes (docs/plan.md, Which days get an entry →
    /// When AI runs again). Kept here, in synced data, so the Mac doesn't redo the phone's work.
    public var basis: [String: String]?
    public init(weather: WeatherSummary? = nil, water: WaterReading? = nil, snow: SnowReport? = nil,
                avalanche: AvalancheForecast? = nil) {
        self.weather = weather; self.water = water; self.snow = snow; self.avalanche = avalanche
    }
}
