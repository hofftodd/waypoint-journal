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

    public init(http: any HTTPClient, endpoint: URL = URL(string: "https://overpass-api.de/api/interpreter")!) {
        self.http = http
        self.endpoint = endpoint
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
        );
        out center tags;
        """
    }

    /// Named features within `metres`, nearest first. Unnamed ones and ones without a
    /// coordinate are skipped: neither tells the journal anything.
    public func features(near c: Coordinate, within metres: Double) async throws -> [NearbyFeature] {
        let data = try await http.data(from: requestURL(Self.query(around: c)))
        let reply = try JSONDecoder().decode(OverpassReply.self, from: data)

        return reply.elements.compactMap { element -> NearbyFeature? in
            guard let name = element.tags?.name, !name.isEmpty,
                  let point = element.coordinate, let kind = element.kind else { return nil }
            let distance = c.distance(to: point)
            guard distance <= metres else { return nil }
            return NearbyFeature(name: name, kind: kind, coordinate: point,
                                 distanceMetres: distance, wikipedia: element.tags?.wikipedia)
        }
        .sorted { ($0.distanceMetres ?? 0) < ($1.distanceMetres ?? 0) }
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
            let wikipedia: String?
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
                                 ("bridge", tags?.bridge)] {
                if let value { return "\(key)=\(value)" }
            }
            return nil
        }
    }

    let elements: [Element]
}
