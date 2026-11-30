import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// One regional council's Hilltop server. New Zealand has several, each with its own
/// endpoint, coverage and units, so there is one `HilltopProvider` per council.
public struct HilltopServer: Sendable, Hashable {
    public let id: String          // "nz.horizons"
    public let name: String        // attribution text, e.g. "Horizons Regional Council"
    public let baseURL: URL        // …/data.hts
    public let box: GeoBox

    public init(id: String, name: String, baseURL: URL, box: GeoBox) {
        self.id = id; self.name = name; self.baseURL = baseURL; self.box = box
    }

    /// The councils with live Hilltop servers (docs/sources-nz.md).
    public static let newZealand: [HilltopServer] = [
        HilltopServer(id: "nz.horizons", name: "Horizons Regional Council",
                      baseURL: URL(string: "https://hilltopserver.horizons.govt.nz/data.hts")!,
                      box: GeoBox(minLat: -41.3, maxLat: -38.4, minLon: 174.4, maxLon: 176.9)),
        HilltopServer(id: "nz.gw", name: "Greater Wellington Regional Council",
                      baseURL: URL(string: "https://hilltop.gw.govt.nz/data.hts")!,
                      box: GeoBox(minLat: -41.65, maxLat: -40.6, minLon: 174.6, maxLon: 176.3)),
        HilltopServer(id: "nz.nrc", name: "Northland Regional Council",
                      baseURL: URL(string: "http://hilltop.nrc.govt.nz/data.hts")!,
                      box: GeoBox(minLat: -36.5, maxLat: -34.3, minLon: 172.5, maxLon: 174.9)),
    ]
}

/// Hilltop servers disagree about units, so every value is converted by the `<Units>` text
/// the server sent with it (docs/sources-nz.md). nil for units we don't recognise.
enum HilltopUnits {
    /// Discharge → m³/s. Horizons uses l/s, Otago cumecs.
    static func convertFlow(value: Double, units: String) -> Double? {
        switch normalise(units) {
        case "l/s": return value / 1000
        case "cumecs", "m3/s", "m³/s": return value
        default: return nil
        }
    }

    /// Gauge height → m.
    static func convertStage(value: Double, units: String) -> Double? {
        switch normalise(units) {
        case "mm": return value / 1000
        case "m": return value
        default: return nil
        }
    }

    /// Water temperature → °C.
    static func convertTemperature(value: Double, units: String) -> Double? {
        switch normalise(units) {
        case "°c", "deg c", "degc", "c": return value
        default: return nil
        }
    }

    private static func normalise(_ units: String) -> String {
        units.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// A Hilltop regional-council river gauge client: `SiteList` finds sites, `GetData` gives
/// the day's series. XML over plain HTTP GET, no key.
public struct HilltopProvider: WaterGaugeProvider {
    /// The measurements a reading is made of.
    private static let flowMeasurement = "Flow"
    private static let stageMeasurement = "Stage"
    private static let temperatureMeasurement = "Water Temperature"

    public let server: HilltopServer
    public var http: any HTTPClient

    public init(server: HilltopServer, http: any HTTPClient) {
        self.server = server
        self.http = http
    }

    public var id: String { server.id }

    public func covers(_ c: Coordinate) -> Bool {
        server.box.contains(c)
    }

    /// Gauges within `metres`, nearest first. Sites without coordinates are skipped.
    public func nearestGauges(to c: Coordinate, within metres: Double) async throws -> [Gauge] {
        let data = try await http.data(from: requestURL([
            URLQueryItem(name: "Service", value: "Hilltop"),
            URLQueryItem(name: "Request", value: "SiteList"),
            URLQueryItem(name: "Location", value: "LatLong"),
            URLQueryItem(name: "Measurement", value: Self.flowMeasurement),
        ]))
        let reply = parseHilltopXML(data)

        return reply.sites.compactMap { site -> (gauge: Gauge, metres: Double)? in
            guard let point = site.coordinate else { return nil }
            let distance = c.distance(to: point)
            guard distance <= metres else { return nil }
            return (Gauge(id: site.name, name: site.name, coordinate: point,
                          waterBody: Self.waterBody(in: site.name), providerID: server.id), distance)
        }
        .sorted { $0.metres < $1.metres }
        .map(\.gauge)
    }

    /// Flow, stage and water temperature, one request each. A measurement that comes back
    /// with an `<Error>`, or whose request fails, is nil rather than a failed reading.
    public func reading(gauge: Gauge, day: DateInterval) async throws -> WaterReading {
        WaterReading(
            gauge: gauge,
            flow: await series(gauge: gauge, measurement: Self.flowMeasurement, day: day,
                               convert: HilltopUnits.convertFlow),
            stage: await series(gauge: gauge, measurement: Self.stageMeasurement, day: day,
                                convert: HilltopUnits.convertStage),
            temperature: await series(gauge: gauge, measurement: Self.temperatureMeasurement, day: day,
                                      convert: HilltopUnits.convertTemperature),
            source: DataSource(providerID: server.id, stationID: gauge.id, stationName: gauge.name,
                               attribution: server.name)
        )
    }

    /// One measurement's day, converted to SI, or nil when it has no usable data.
    private func series(gauge: Gauge, measurement: String, day: DateInterval,
                        convert: (Double, String) -> Double?) async -> DailyRange? {
        guard let data = try? await http.data(from: requestURL([
            URLQueryItem(name: "Service", value: "Hilltop"),
            URLQueryItem(name: "Request", value: "GetData"),
            URLQueryItem(name: "Site", value: gauge.id),
            URLQueryItem(name: "Measurement", value: measurement),
            URLQueryItem(name: "From", value: Self.stamp(day.start)),
            URLQueryItem(name: "To", value: Self.stamp(day.end)),
        ])) else { return nil }

        let reply = parseHilltopXML(data)
        guard !reply.isError, let units = reply.units else { return nil }
        return DailyRange(reply.values.compactMap { convert($0, units) })
    }

    /// Site names have spaces and slashes, so the query is built by `URLComponents`.
    private func requestURL(_ query: [URLQueryItem]) -> URL {
        var components = URLComponents(url: server.baseURL, resolvingAgainstBaseURL: false)!
        components.queryItems = query
        return components.url!
    }

    /// Hilltop times carry no zone and are New Zealand standard time (UTC+12) all year.
    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 43_200)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return formatter.string(from: date)
    }

    /// The river or lake: the name up to the first location phrase, nil when there is none.
    private static func waterBody(in name: String) -> String? {
        let separators = [" at ", " near ", " below ", " above ", " u/s ", " d/s "]
        let cuts = separators.compactMap { name.range(of: $0, options: .caseInsensitive)?.lowerBound }
        guard let cut = cuts.min() else { return nil }
        let body = name[name.startIndex..<cut].trimmingCharacters(in: .whitespaces)
        return body.isEmpty ? nil : body
    }
}

// MARK: - XML responses

private struct HilltopSite {
    let name: String              // the site name doubles as its id
    let coordinate: Coordinate?   // nil when the server lists no coordinates
}

/// The parts of a Hilltop reply we use: `<Site>`s from `SiteList`, `<Units>` and `<I1>`
/// values from `GetData`, and `<Error>` for "no data" (which still arrives as HTTP 200).
private final class HilltopXMLReader: NSObject, XMLParserDelegate {
    private(set) var sites: [HilltopSite] = []
    private(set) var units: String?
    private(set) var values: [Double] = []
    private(set) var isError = false

    private var text = ""
    private var siteName: String?
    private var latitude: Double?
    private var longitude: Double?

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        text = ""
        if elementName == "Site" { siteName = attributeDict["Name"] }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "Error": isError = true
        case "Units": units = units ?? value
        case "I1": if let number = Double(value) { values.append(number) }  // gaps are "*" or empty
        case "Latitude": latitude = Double(value)
        case "Longitude": longitude = Double(value)
        case "Site": endSite()
        default: break
        }
        text = ""
    }

    private func endSite() {
        defer { siteName = nil; latitude = nil; longitude = nil }
        guard let name = siteName else { return }
        let coordinate: Coordinate?
        if let lat = latitude, let lon = longitude {
            coordinate = Coordinate(latitude: lat, longitude: lon)
        } else {
            coordinate = nil      // some sites are listed without coordinates
        }
        sites.append(HilltopSite(name: name, coordinate: coordinate))
    }
}

private func parseHilltopXML(_ data: Data) -> HilltopXMLReader {
    let reader = HilltopXMLReader()
    let parser = XMLParser(data: data)
    parser.delegate = reader
    _ = parser.parse()      // a malformed reply (an error page) simply yields nothing
    return reader
}
