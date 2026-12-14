import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The day's avalanche forecast in Canada, from Avalanche Canada's public API (no key),
/// which also carries the Parks Canada forecasts and Avalanche Québec's for the Chic-Chocs.
///
/// One request: `forecasts/en/products/point?lat=…&long=…&date=…` gives the forecast that
/// was in effect at that point and time, past seasons included. A point outside every
/// forecast area gets a reply with an empty id.
public struct AvalancheCanadaProvider: AvalancheProvider {
    public let id = "avalanche-canada"

    public var http: any HTTPClient
    public var baseURL: URL

    public init(http: any HTTPClient, baseURL: URL = URL(string: "https://avcan-services-api.prod.avalanche.ca/forecasts/en")!) {
        self.http = http
        self.baseURL = baseURL
    }

    public func covers(_ c: Coordinate) -> Bool { GeoBox.canada.contains(c) }

    public func forecast(at c: Coordinate, day: DateInterval) async throws -> AvalancheForecast? {
        guard covers(c) else { return nil }
        let middle = day.start.addingTimeInterval(day.duration / 2)
        var components = URLComponents(url: baseURL.appendingPathComponent("products/point"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.4f", c.latitude)),
            URLQueryItem(name: "long", value: String(format: "%.4f", c.longitude)),
            URLQueryItem(name: "date", value: Self.stamp(middle)),
        ]
        let product = try JSONDecoder().decode(Product.self, from: try await http.data(from: components.url!))
        return Self.forecast(from: product, day: day)
    }

    static func forecast(from product: Product, day: DateInterval) -> AvalancheForecast? {
        guard let report = product.report, !product.id.isEmpty else { return nil }
        // Only the forecast that covered the day's middle (the point lookup asks for that time).
        let middle = day.start.addingTimeInterval(day.duration / 2)
        if let issued = ZoneOutline.date(report.dateIssued), issued > middle { return nil }
        if let until = ZoneOutline.date(report.validUntil), until <= middle { return nil }

        // Ratings come one per day, each stamped with a time on its local day: the day's own.
        let rating = (report.dangerRatings ?? []).first { r in
            ZoneOutline.date(r.date?.value).map(day.contains) ?? false
        }
        let danger = rating.flatMap { r in
            AvalancheDanger(upper: Self.level(r.ratings?.alp), middle: Self.level(r.ratings?.tln),
                            lower: Self.level(r.ratings?.btl))
        }
        let problems = (report.problems ?? []).compactMap(AvalancheProblem.init)
        let bottomLine = report.highlights.map(HTMLText.plainText).flatMap { $0.isEmpty ? nil : $0 }
        // Out of season the product stays up with every band "norating" and no problems.
        guard danger != nil || !problems.isEmpty else { return nil }

        let owner = product.owner?.display.flatMap { $0.isEmpty ? nil : $0 } ?? "Avalanche Canada"
        let zone = report.title.flatMap { $0.isEmpty ? nil : $0 } ?? owner
        return AvalancheForecast(
            centerID: product.owner?.value.flatMap { $0.isEmpty ? nil : $0 } ?? "avalanche-canada",
            centerName: owner,
            zoneName: zone,
            danger: danger,
            problems: problems,
            bottomLine: bottomLine,
            publishedAt: ZoneOutline.date(report.dateIssued),
            expiresAt: ZoneOutline.date(report.validUntil),
            url: product.url.flatMap { $0.isEmpty ? nil : URL(string: $0) },
            source: DataSource(providerID: "avalanche-canada", stationID: product.area?.id,
                               stationName: zone, attribution: owner)
        )
    }

    /// "low" … "extreme" to 1…5; "norating" and "earlyseason" are no rating.
    private static func level(_ band: Product.Band?) -> Int? {
        guard let value = band?.rating?.value?.lowercased() else { return nil }
        return AvalancheDanger.names.firstIndex { $0.lowercased() == value }.map { $0 + 1 }
    }

    /// "2026-01-04T20:00:00.000Z", the form the site itself sends.
    private static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    // MARK: - API reply

    struct Product: Decodable {
        struct Value: Decodable { let value: String?; let display: String? }
        struct Area: Decodable { let id: String? }
        struct Band: Decodable { let rating: Value? }
        struct Ratings: Decodable { let alp: Band?; let tln: Band?; let btl: Band? }
        struct DayRating: Decodable { let date: Value?; let ratings: Ratings? }
        struct Problem: Decodable {
            struct Size: Decodable { let min: String?; let max: String? }
            struct Details: Decodable {
                let elevations: [Value]?
                let aspects: [Value]?
                let likelihood: Value?
                let expectedSize: Size?
            }
            let type: Value?
            let data: Details?
        }
        struct Report: Decodable {
            let dateIssued: String?
            let validUntil: String?
            let title: String?
            let highlights: String?
            let dangerRatings: [DayRating]?
            let problems: [Problem]?
        }

        let id: String
        let url: String?
        let area: Area?
        let owner: Value?
        let report: Report?
    }
}

extension AvalancheProblem {
    /// From Avalanche Canada's problem: elevations "alp", "tln", "btl"; aspects "n" … "nw";
    /// expected size "1.0" to "2.0".
    init?(_ p: AvalancheCanadaProvider.Product.Problem) {
        guard let name = p.type?.display, !name.isEmpty else { return nil }
        let bands = ["alp": 0, "tln": 1, "btl": 2]
        let elevations = Set((p.data?.elevations ?? []).compactMap { $0.value.flatMap { bands[$0] } })
        let aspects = Set((p.data?.aspects ?? []).compactMap { a in
            a.value.flatMap { Self.compassShort.firstIndex(of: $0.uppercased()) }
        })
        func size(_ text: String?) -> String? {
            guard let text, let number = Double(text) else { return nil }
            return number == number.rounded() ? String(Int(number)) : String(number)
        }
        let sizes = [size(p.data?.expectedSize?.min), size(p.data?.expectedSize?.max)].compactMap { $0 }
        self.init(name: name,
                  likelihood: p.data?.likelihood?.value.flatMap(Self.likelihood),
                  sizes: sizes,
                  aspects: aspects.sorted().map { Self.compassShort[$0] },
                  elevations: elevations.sorted().map { Self.bands[$0] })
    }

    /// "likely_possible" → "likely to possible", "veryLikely_likely" → "very likely to likely".
    static func likelihood(_ value: String) -> String? {
        let words = value.split(separator: "_").map { part in
            part.reduce(into: "") { text, ch in
                if ch.isUppercase { text += " " + ch.lowercased() } else { text.append(ch) }
            }
        }.filter { !$0.isEmpty }
        return words.isEmpty ? nil : words.joined(separator: " to ")
    }
}
