import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// MediaWiki search and page text, with no key: Wikipedia's geosearch and extracts, and the
/// same client against Wikivoyage (`host: "en.wikivoyage.org"`, `id: "wikivoyage"`), which
/// is the travel guide and usually has the practical pages about a place.
public struct WikipediaProvider: SearchProvider {
    public let id: String

    public var http: any HTTPClient
    public var host: String      // "en.wikipedia.org", "en.wikivoyage.org"

    /// The furthest geosearch will look.
    private static let maxGeoRadiusMetres = 10_000

    public init(http: any HTTPClient, host: String = "en.wikipedia.org", id: String = "wikipedia") {
        self.http = http
        self.host = host
        self.id = id
    }

    /// Full-text search. The coordinate is `nearby`'s business: a text query reads the same
    /// wherever the day happened.
    public func search(_ query: String, near: Coordinate?, limit: Int) async throws -> [SearchResult] {
        let data = try await http.data(from: apiURL([
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "search"),
            URLQueryItem(name: "srsearch", value: query),
            URLQueryItem(name: "srlimit", value: "\(limit)"),
            URLQueryItem(name: "format", value: "json"),
        ]))
        let reply = try JSONDecoder().decode(SearchReply.self, from: data)

        return (reply.query?.search ?? []).map { hit in
            // Snippets come back with `<span class="searchmatch">` around the hits.
            SearchResult(title: hit.title, url: pageURL(hit.title),
                         snippet: HTMLText.plainText(hit.snippet ?? ""), providerID: id)
        }
    }

    /// Pages about places within `radiusMetres` of the point, nearest first. The snippet is
    /// the distance, which is what decides whether the page is about here or about somewhere
    /// twenty kilometres away.
    public func nearby(_ c: Coordinate, radiusMetres: Int = 10_000,
                       limit: Int = 10) async throws -> [SearchResult] {
        let radius = min(radiusMetres, Self.maxGeoRadiusMetres)
        let data = try await http.data(from: apiURL([
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "list", value: "geosearch"),
            URLQueryItem(name: "gscoord", value: "\(c.latitude)|\(c.longitude)"),
            URLQueryItem(name: "gsradius", value: "\(radius)"),
            URLQueryItem(name: "gslimit", value: "\(limit)"),
            URLQueryItem(name: "format", value: "json"),
        ]))
        let reply = try JSONDecoder().decode(GeoSearchReply.self, from: data)

        return (reply.query?.geosearch ?? []).map { hit in
            SearchResult(title: hit.title, url: pageURL(hit.title),
                         snippet: "\(hit.dist) m away", providerID: id)
        }
    }

    /// One page as plain text, the unit the extract step works on. `redirects=1` so a title
    /// that is a redirect still yields the page it points at.
    public func page(title: String) async throws -> SourceDocument {
        let url = apiURL([
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "prop", value: "extracts"),
            URLQueryItem(name: "explaintext", value: "1"),
            URLQueryItem(name: "titles", value: title),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "redirects", value: "1"),
        ])
        let data = try await http.data(from: url)
        let reply = try JSONDecoder().decode(ExtractReply.self, from: data)

        // `pages` is an object keyed by page id, not a list; one title in, one page out.
        guard let page = reply.query?.pages?.values.first else { throw HTTPError.status(404, url) }
        return SourceDocument(url: pageURL(page.title), title: page.title, text: page.extract ?? "")
    }

    /// Where each page is and what it's about, in a line ("river in Oregon", "high school in
    /// Maupin"), by the title asked for: `PageRelevance` decides from these whether a page is
    /// worth reading. Pages without coordinates or a description simply lack them.
    public func details(of titles: [String]) async throws -> [String: PageDetails] {
        guard !titles.isEmpty else { return [:] }
        let data = try await http.data(from: apiURL([
            URLQueryItem(name: "action", value: "query"),
            URLQueryItem(name: "prop", value: "coordinates|description"),
            URLQueryItem(name: "titles", value: titles.prefix(50).joined(separator: "|")),
            URLQueryItem(name: "redirects", value: "1"),
            URLQueryItem(name: "colimit", value: "50"),
            URLQueryItem(name: "format", value: "json"),
        ]))
        let reply = try JSONDecoder().decode(CoordinatesReply.self, from: data)
        var byTitle: [String: PageDetails] = [:]
        for page in reply.query?.pages?.values ?? [:].values {
            byTitle[page.title] = PageDetails(
                coordinate: page.coordinates?.first.map { Coordinate(latitude: $0.lat, longitude: $0.lon) },
                description: page.description)
        }
        for r in reply.query?.redirects ?? [] { byTitle[r.from] = byTitle[r.to] }
        for n in reply.query?.normalized ?? [] { byTitle[n.from] = byTitle[n.to] }
        return byTitle
    }

    /// Where each page is, by the title asked for (pages without coordinates are left out).
    public func coordinates(of titles: [String]) async throws -> [String: Coordinate] {
        try await details(of: titles).compactMapValues(\.coordinate)
    }

    private func apiURL(_ query: [URLQueryItem]) -> URL {
        var components = URLComponents(string: "https://\(host)/w/api.php")!
        components.queryItems = query
        return components.url!
    }

    private func pageURL(_ title: String) -> URL {
        URL(string: "https://\(host)/wiki/\(Self.pagePath(title))")!
    }

    /// A page title as it appears in a wiki URL: underscores for spaces, everything that is
    /// not path-safe percent-encoded.
    private static func pagePath(_ title: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return title.replacingOccurrences(of: " ", with: "_")
            .addingPercentEncoding(withAllowedCharacters: allowed) ?? title
    }
}

// MARK: - MediaWiki API replies

private struct SearchReply: Decodable {
    struct Hit: Decodable {
        let title: String
        let snippet: String?
    }
    struct Query: Decodable { let search: [Hit]? }
    let query: Query?
}

private struct GeoSearchReply: Decodable {
    struct Hit: Decodable {
        let title: String
        let dist: Double
    }
    struct Query: Decodable { let geosearch: [Hit]? }
    let query: Query?
}

private struct ExtractReply: Decodable {
    struct Page: Decodable {
        let title: String
        let extract: String?
    }
    struct Query: Decodable {
        /// Keyed by page id, so a dictionary rather than an array.
        let pages: [String: Page]?
    }
    let query: Query?
}

private struct CoordinatesReply: Decodable {
    struct Point: Decodable { let lat: Double; let lon: Double }
    struct Page: Decodable {
        let title: String
        let coordinates: [Point]?
        let description: String?
    }
    struct Redirect: Decodable { let from: String; let to: String }
    struct Query: Decodable {
        let pages: [String: Page]?
        let redirects: [Redirect]?
        let normalized: [Redirect]?
    }
    let query: Query?
}

/// What the encyclopedia says a page is, before reading it.
public struct PageDetails: Hashable, Sendable {
    public var coordinate: Coordinate?
    /// The page's one-line description: "river in Oregon, United States".
    public var description: String?

    public init(coordinate: Coordinate? = nil, description: String? = nil) {
        self.coordinate = coordinate; self.description = description
    }
}
