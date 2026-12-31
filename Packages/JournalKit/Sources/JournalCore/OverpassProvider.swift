import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Named OpenStreetMap features near a point, through the Overpass API: what the day was
/// next to where no provider exists (water, campsites and huts, villages, peaks, bridges).
/// One query, no key.
public struct OverpassProvider: FeatureProvider {
    public var http: any HTTPClient
    public var endpoint: URL
    /// Seconds to wait before each further try when the server turns a request away. It's
    /// a shared public server and is often at capacity for a few seconds (502, 504, 429).
    public var retryDelays: [Double]

    public init(http: any HTTPClient, endpoint: URL = URL(string: "https://overpass-api.de/api/interpreter")!,
                retryDelays: [Double] = [3, 8]) {
        self.http = http
        self.endpoint = endpoint
        self.retryDelays = retryDelays
    }

    /// The reply, trying again when the server is busy or the connection fails.
    private func fetch(_ url: URL) async throws -> Data {
        var delays = retryDelays[...]
        while true {
            do {
                return try await http.data(from: url)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // A bad query (400) won't get better; a busy server or a dropped connection may.
                if case HTTPError.status(let code, _) = error, code != 429, code < 500 { throw error }
                guard let delay = delays.popFirst() else { throw error }
                try await Task.sleep(for: .seconds(delay))
            }
        }
    }

    /// Named features within the distance it makes sense to mention them from: a river you
    /// can hear at 300 m, a campsite you can drive to, a village you can see the lights of.
    public static func query(around c: Coordinate) -> String {
        """
        [out:json][timeout:25];
        (
          nwr["waterway"~"^(river|stream)$"]["name"](around:300,\(c.latitude),\(c.longitude));
          nwr["tourism"~"^(camp_site|camp_pitch|caravan_site|alpine_hut|wilderness_hut|hotel|motel|guest_house|hostel|chalet|apartment)$"](around:2000,\(c.latitude),\(c.longitude));
          nwr["place"~"^(village|hamlet|town|locality|suburb)$"]["name"](around:5000,\(c.latitude),\(c.longitude));
          nwr["natural"="peak"]["name"](around:5000,\(c.latitude),\(c.longitude));
          nwr["bridge"]["name"](around:3000,\(c.latitude),\(c.longitude));
          nwr["building"~"^(house|detached|semidetached_house|terrace|bungalow|residential|farm)$"](around:40,\(c.latitude),\(c.longitude));
          nwr["addr:housenumber"](around:40,\(c.latitude),\(c.longitude));
        );
        out center tags;
        """
    }

    /// Named features within `metres`, nearest first. Ones without a coordinate are skipped,
    /// and so are unnamed ones, except houses and address points ("building=house",
    /// "addr=housenumber"): those say a night was spent at a house, name or not.
    public func features(near c: Coordinate, within metres: Double) async throws -> [NearbyFeature] {
        let data = try await fetch(requestURL(Self.query(around: c)))
        let reply = try JSONDecoder().decode(OverpassReply.self, from: data)

        return reply.elements.compactMap { element -> NearbyFeature? in
            guard let point = element.coordinate, let kind = element.kind else { return nil }
            let name = element.tags?.name ?? ""
            guard !name.isEmpty || kind.hasPrefix("building=") || kind == "addr=housenumber" else { return nil }
            var distance = c.distance(to: point)
            // A river's point is the middle of a long line, which can be 20 km off; the
            // query only returns water within 300 m, so that's how far it is at most.
            if kind.hasPrefix("waterway=") { distance = min(distance, 300) }
            guard distance <= metres else { return nil }
            return NearbyFeature(name: name, kind: kind, coordinate: point,
                                 distanceMetres: distance, wikipedia: element.tags?.wikipedia)
        }
        .sorted { ($0.distanceMetres ?? 0) < ($1.distanceMetres ?? 0) }
    }

    /// Named paths and walking or cycling routes within 60 m of `track`, with their lines
    /// clipped to the track's surroundings (a long-distance route would otherwise bring its
    /// whole length).
    public static func trailQuery(along track: [Coordinate]) -> String {
        let points = TrailMatcher.sample(track, count: 40)
        let line = points.map { String(format: "%.5f,%.5f", $0.latitude, $0.longitude) }.joined(separator: ",")
        let lats = points.map(\.latitude), lons = points.map(\.longitude)
        let pad = 0.01
        let box = String(format: "%.5f,%.5f,%.5f,%.5f", (lats.min() ?? 0) - pad, (lons.min() ?? 0) - pad,
                         (lats.max() ?? 0) + pad, (lons.max() ?? 0) + pad)
        return """
        [out:json][timeout:25];
        (
          way["highway"~"^(path|footway|track|bridleway|cycleway|steps)$"]["name"](around:60,\(line));
          relation["route"~"^(hiking|foot|bicycle|mtb)$"]["name"](around:60,\(line));
        );
        out tags geom(\(box));
        """
    }

    /// The mapped trails near `track` (at least two points), for `TrailMatcher`.
    public func trails(along track: [Coordinate]) async throws -> [MappedTrail] {
        guard track.count >= 2 else { return [] }
        let data = try await fetch(requestURL(Self.trailQuery(along: track)))
        return try Self.trails(from: data)
    }

    static func trails(from data: Data) throws -> [MappedTrail] {
        try JSONDecoder().decode(TrailReply.self, from: data).elements.compactMap { element in
            guard let name = element.tags?.name, !name.isEmpty else { return nil }
            let lines = ([element.geometry] + (element.members ?? []).map(\.geometry))
                .compactMap { $0?.compactMap { $0.flatMap { p in p.lat.flatMap { lat in p.lon.map { Coordinate(latitude: lat, longitude: $0) } } } } }
                .filter { !$0.isEmpty }
            return lines.isEmpty ? nil : MappedTrail(name: name, lines: lines)
        }
    }

    /// `HTTPClient` only knows GET, so the QL goes in the query string, fully encoded —
    /// Overpass takes it either way, and half-escaped brackets do not survive proxies.
    private func requestURL(_ ql: String) -> URL {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        components.percentEncodedQuery = "data=\(ql.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        return components.url!
    }
}

// MARK: - Overpass reply

private struct OverpassReply: Decodable {
    struct Element: Decodable {
        struct Center: Decodable {
            let lat: Double?
            let lon: Double?
        }
        struct Tags: Decodable {
            let name: String?
            let tourism: String?
            let waterway: String?
            let place: String?
            let natural: String?
            let bridge: String?
            let building: String?
            let housenumber: String?
            let wikipedia: String?

            enum CodingKeys: String, CodingKey {
                case name, tourism, waterway, place, natural, bridge, building, wikipedia
                case housenumber = "addr:housenumber"
            }
        }

        let lat: Double?
        let lon: Double?
        let center: Center?
        let tags: Tags?

        /// Nodes carry `lat`/`lon`; ways and relations only get a `center` because the query
        /// asks for `out center`.
        var coordinate: Coordinate? {
            if let lat, let lon { return Coordinate(latitude: lat, longitude: lon) }
            guard let center, let lat = center.lat, let lon = center.lon else { return nil }
            return Coordinate(latitude: lat, longitude: lon)
        }

        /// The main tag as "key=value", most specific first.
        var kind: String? {
            for (key, value) in [("tourism", tags?.tourism), ("waterway", tags?.waterway),
                                 ("place", tags?.place), ("natural", tags?.natural),
                                 ("bridge", tags?.bridge), ("building", tags?.building)] {
                if let value { return "\(key)=\(value)" }
            }
            return tags?.housenumber == nil ? nil : "addr=housenumber"
        }
    }

    let elements: [Element]
}

/// Ways carry `geometry`; relations carry it on each member. Points outside the clip box
/// come back as null.
private struct TrailReply: Decodable {
    struct Point: Decodable {
        let lat: Double?
        let lon: Double?
    }
    struct Member: Decodable {
        let geometry: [Point?]?
    }
    struct Tags: Decodable {
        let name: String?
    }
    struct Element: Decodable {
        let tags: Tags?
        let geometry: [Point?]?
        let members: [Member]?
    }

    let elements: [Element]
}
