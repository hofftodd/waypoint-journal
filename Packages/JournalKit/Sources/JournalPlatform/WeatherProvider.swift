import Foundation
import CoreLocation
import WeatherKit
import JournalCore

/// The day's weather from WeatherKit, which also answers for past dates, so a lookup
/// queued offline still gets that day's weather (docs/plan.md, Offline first).
public struct WeatherProvider: Sendable {
    public init() {}

    public func summary(at c: Coordinate, day: DateInterval) async throws -> WeatherSummary? {
        let location = CLLocation(latitude: c.latitude, longitude: c.longitude)
        let forecast = try await WeatherService.shared.weather(for: location, including: .daily(startDate: day.start, endDate: day.end))
        guard let w = forecast.forecast.first(where: { day.contains($0.date) }) ?? forecast.forecast.first else { return nil }
        let attribution = try? await WeatherService.shared.attribution
        return WeatherSummary(
            condition: w.condition.description,
            symbol: w.symbolName,
            highC: w.highTemperature.converted(to: .celsius).value,
            lowC: w.lowTemperature.converted(to: .celsius).value,
            precipitationMM: w.precipitationAmountByType.rainfall.converted(to: .millimeters).value,
            snowfallCm: w.precipitationAmountByType.snowfallAmount.amount.converted(to: .centimeters).value,
            windKph: w.wind.speed.converted(to: .kilometersPerHour).value,
            windDirection: w.wind.compassDirection.abbreviation,
            sunrise: w.sun.sunrise,
            sunset: w.sun.sunset,
            source: DataSource(providerID: "weatherkit", fetchedAt: .now,
                               attribution: attribution?.serviceName ?? " Weather")
        )
    }
}
