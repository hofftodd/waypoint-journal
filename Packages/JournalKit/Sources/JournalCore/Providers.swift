import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public protocol HTTPClient: Sendable {
    func data(from url: URL) async throws -> Data
}

public enum HTTPError: Error, Equatable, Sendable {
    case status(Int, URL)
}

/// The production client. Providers never use `URLSession` directly, so tests can swap it.
public struct URLSessionHTTPClient: HTTPClient {
    public var session: URLSession
    public init(session: URLSession = .shared) { self.session = session }

    public func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("WaypointJournal/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw HTTPError.status(http.statusCode, url)
        }
        return data
    }
}

public protocol WaterGaugeProvider: Sendable {
    var id: String { get }
    /// Cheap bounding-box test, no network.
    func covers(_ c: Coordinate) -> Bool
    /// Gauges within `metres`, nearest first.
    func nearestGauges(to c: Coordinate, within metres: Double) async throws -> [Gauge]
    func reading(gauge: Gauge, day: DateInterval) async throws -> WaterReading
}

public protocol SnowProvider: Sendable {
    var id: String { get }
    func covers(_ c: Coordinate) -> Bool
    func report(near c: Coordinate, day: DateInterval) async throws -> SnowReport?
}

/// Providers in priority order; the first that covers a coordinate is used, then the rest
/// that cover it are tried in turn if it finds nothing.
public struct ProviderRegistry: Sendable {
    public var water: [any WaterGaugeProvider]
    public var snow: [any SnowProvider]

    public init(water: [any WaterGaugeProvider], snow: [any SnowProvider]) {
        self.water = water; self.snow = snow
    }

    /// The nearest gauge with data for the day, trying up to `maxGauges` per provider.
    public func waterReading(near c: Coordinate, day: DateInterval, within metres: Double = 15_000,
                             maxGauges: Int = 3) async throws -> WaterReading? {
        for provider in water where provider.covers(c) {
            let gauges = try await provider.nearestGauges(to: c, within: metres)
            for gauge in gauges.prefix(maxGauges) {
                let reading = try await provider.reading(gauge: gauge, day: day)
                if !reading.isEmpty { return reading }
            }
        }
        return nil
    }

    public func snowReport(near c: Coordinate, day: DateInterval) async throws -> SnowReport? {
        for provider in snow where provider.covers(c) {
            if let report = try await provider.report(near: c, day: day) { return report }
        }
        return nil
    }
}
