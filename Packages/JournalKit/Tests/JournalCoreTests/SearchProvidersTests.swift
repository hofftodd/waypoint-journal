import Foundation
import Testing
@testable import JournalCore

struct SearchProvidersTests {
    private let kiritimati = Coordinate(latitude: 1.87, longitude: -157.4)
    private let twelveMileDelta = Coordinate(latitude: -45.0671, longitude: 168.5448)

    private func makeWikipedia() -> (WikipediaProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([
            ("geosearch", "wikipedia-geosearch.json"),
            ("extracts", "wikipedia-extract.json"),
        ])
        return (WikipediaProvider(http: http), http)
    }

    /// The same client, the travel guide's host.
    private func makeWikivoyage() -> (WikipediaProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([("list=search", "wikivoyage-search.json")])
        return (WikipediaProvider(http: http, host: "en.wikivoyage.org", id: "wikivoyage"), http)
    }

    private func makeOverpass() -> (OverpassProvider, FixtureHTTPClient) {
        let http = FixtureHTTPClient([("interpreter", "overpass-camp.json")])
        return (OverpassProvider(http: http), http)
    }

    /// The request as sent, with the percent-encoding undone.
    private func decoded(_ url: URL) -> String {
        url.absoluteString.removingPercentEncoding ?? url.absoluteString
    }

    // MARK: - Wikipedia

    @Test func wikipediaNearbyGivesPagesAndDistances() async throws {
        let (provider, http) = makeWikipedia()
        let found = try await provider.nearby(kiritimati)

        // wikipedia-geosearch.json, in the order the API returned them.
        #expect(found.map(\.title) == ["Outline of Kiribati", "Kiritimati", "Vaskess Bay", "Paris, Kiribati"])
        #expect(found.map(\.snippet) == ["621.6 m away", "4007.7 m away", "8783.2 m away", "9025.8 m away"])
        #expect(found.allSatisfy { $0.providerID == "wikipedia" })

        #expect(found[0].url.absoluteString == "https://en.wikipedia.org/wiki/Outline_of_Kiribati")
        // Spaces become underscores; the comma is encoded.
        #expect(found[3].url.absoluteString == "https://en.wikipedia.org/wiki/Paris%2C_Kiribati")

        let url = try #require(http.requested.first)
        #expect(url.host == "en.wikipedia.org" && url.path == "/w/api.php")
        let requested = decoded(url)
        #expect(requested.contains("action=query") && requested.contains("list=geosearch"))
        #expect(requested.contains("gscoord=1.87|-157.4"))
        #expect(requested.contains("gsradius=10000") && requested.contains("gslimit=10"))
        #expect(requested.contains("format=json"))
    }

    @Test func wikipediaNearbyRadiusIsCappedAtTenKilometres() async throws {
        let (provider, http) = makeWikipedia()
        _ = try await provider.nearby(kiritimati, radiusMetres: 50_000, limit: 3)

        let requested = decoded(try #require(http.requested.first))
        #expect(requested.contains("gsradius=10000"))     // geosearch refuses anything larger
        #expect(requested.contains("gslimit=3"))
    }

    @Test func wikipediaPageGivesThePlainTextExtract() async throws {
        let (provider, http) = makeWikipedia()
        let page = try await provider.page(title: "Kiritimati")

        #expect(page.title == "Kiritimati")
        #expect(page.url.absoluteString == "https://en.wikipedia.org/wiki/Kiritimati")
        #expect(page.text.contains("also known as Christmas Island"))
        #expect(page.text.contains("UTC+14"))
        // explaintext: paragraphs on their own lines, no markup and no entity left over.
        #expect(page.text.split(separator: "\n").count > 1)
        #expect(!page.text.contains("<") && !page.text.contains("&amp;"))

        let requested = decoded(try #require(http.requested.first))
        #expect(requested.contains("prop=extracts") && requested.contains("explaintext=1"))
        #expect(requested.contains("titles=Kiritimati"))
        #expect(requested.contains("redirects=1") && requested.contains("format=json"))
    }

    // MARK: - Wikivoyage

    @Test func wikivoyageSearchStripsSnippetTags() async throws {
        let (provider, http) = makeWikivoyage()
        let found = try await provider.search("Kiritimati", near: kiritimati, limit: 5)

        #expect(found.map(\.title) == ["Kiritimati", "Kiribati", "Line Islands (Kiribati)",
                                       "Tabuaeran", "Nonouti"])
        #expect(found.allSatisfy { $0.providerID == "wikivoyage" })

        // The <span class="searchmatch"> the API marks hits with is gone, the text is not.
        #expect(found.allSatisfy { !$0.snippet.contains("<span") && $0.snippet.contains("Kiritimati") })
        #expect(found[0].snippet.contains("Kiritimati, also known as Christmas Island"))
        // The non-breaking spaces between number and unit come back as spaces.
        #expect(found[0].snippet.contains("642 km2, 248 mi2"))

        #expect(found[0].url.absoluteString == "https://en.wikivoyage.org/wiki/Kiritimati")
        #expect(found[2].url.absoluteString == "https://en.wikivoyage.org/wiki/Line_Islands_%28Kiribati%29")

        let requested = decoded(try #require(http.requested.first))
        #expect(requested.contains("list=search") && requested.contains("srsearch=Kiritimati"))
        #expect(requested.contains("srlimit=5") && requested.contains("format=json"))
    }

    // MARK: - Overpass

    @Test func overpassParsesNamedFeaturesAndSortsByDistance() async throws {
        let (provider, _) = makeOverpass()
        let found = try await provider.features(near: twelveMileDelta, within: 5_000)

        // Every element in overpass-camp.json is named and within 5 km of the campsite.
        #expect(found.count == 9)
        let distances = found.compactMap(\.distanceMetres)
        #expect(distances.count == 9)
        #expect(distances == distances.sorted())

        // The campsite the day was spent at: a way, so its `center` is the coordinate.
        #expect(found[0].name == "Twelve Mile Delta Campsite")
        #expect(found[0].kind == "tourism=camp_site")
        #expect(try #require(found[0].distanceMetres) < 5)
        #expect(found[0].coordinate == Coordinate(latitude: -45.0671088, longitude: 168.5448032))

        #expect(found[1].name == "Twelve Mile Creek")
        #expect(found[1].kind == "waterway=stream")
        // Its middle is 347 m off, but the query only returns water within 300 m.
        #expect(try #require(found[1].distanceMetres) == 300)

        // Nodes carry lat/lon; the two bridge ways share one name.
        #expect(found.contains { $0.name == "Wedge Peak" && $0.kind == "natural=peak" })
        #expect(found.contains { $0.name == "Kirks Terrace" && $0.kind == "place=locality" })
        #expect(found.filter { $0.name == "Mt Crichton Loop Track" && $0.kind == "bridge=yes" }.count == 2)

        // None of the fixture's features has a `wikipedia` tag of its own.
        #expect(found.allSatisfy { $0.wikipedia == nil })
    }

    @Test func overpassKeepsOnlyWhatIsWithin() async throws {
        let (provider, _) = makeOverpass()
        let found = try await provider.features(near: twelveMileDelta, within: 2_000)

        #expect(found.map(\.name) == ["Twelve Mile Delta Campsite", "Twelve Mile Creek",
                                      "Mt Crichton Loop Track"])
        #expect(found.allSatisfy { ($0.distanceMetres ?? 0) <= 2_000 })
    }

    // A night at a house: the house and its address point come back unnamed, and still count;
    // an unnamed river doesn't. A hut that's also a building stays a hut.
    @Test func overpassKeepsUnnamedHousesForTheNight() async throws {
        let provider = OverpassProvider(http: InlineHTTPClient(body: """
        {"elements":[
          {"type":"way","id":1,"center":{"lat":-45.06030,"lon":168.54930},"tags":{"building":"house"}},
          {"type":"node","id":2,"lat":-45.06031,"lon":168.54925,"tags":{"addr:housenumber":"12","addr:street":"Any Rd"}},
          {"type":"way","id":3,"center":{"lat":-45.06040,"lon":168.54940},"tags":{"waterway":"stream"}},
          {"type":"way","id":4,"center":{"lat":-45.06100,"lon":168.55000},"tags":{"name":"Okaka Lodge","tourism":"alpine_hut","building":"yes"}}
        ]}
        """))
        let found = try await provider.features(near: Coordinate(latitude: -45.0603, longitude: 168.5493), within: 5_000)
        #expect(Set(found.map(\.kind)) == ["building=house", "addr=housenumber", "tourism=alpine_hut"])
        #expect(found.first { $0.kind == "tourism=alpine_hut" }?.name == "Okaka Lodge")
    }

    // The Rogue at Grave Creek: the river's own point is the middle of a line 20 km long.
    @Test func overpassKeepsARiverWhoseMiddleIsFarAway() async throws {
        let provider = OverpassProvider(http: InlineHTTPClient(body: """
        {"elements":[
          {"type":"relation","id":1,"center":{"lat":42.50,"lon":-123.38},"tags":{"name":"Rogue River","waterway":"river","wikipedia":"en:Rogue River (Oregon)"}},
          {"type":"node","id":2,"lat":42.30,"lon":-123.38,"tags":{"name":"Faraway","place":"village"}}
        ]}
        """))
        let found = try await provider.features(near: Coordinate(latitude: 42.6486, longitude: -123.5853), within: 5_000)
        #expect(found.map(\.name) == ["Rogue River"])
        #expect(found[0].distanceMetres == 300)
        #expect(found[0].wikipedia == "en:Rogue River (Oregon)")
    }

    // The public server is often at capacity for a few seconds; that isn't "nothing nearby".
    @Test func overpassTriesAgainWhenTheServerIsBusy() async throws {
        let body = #"{"elements":[{"type":"node","id":1,"lat":42.6486,"lon":-123.5853,"tags":{"name":"Grave Creek","waterway":"stream"}}]}"#
        let here = Coordinate(latitude: 42.6486, longitude: -123.5853)
        let busyTwice = FlakyHTTPClient(failures: [502, 504], body: body)
        let found = try await OverpassProvider(http: busyTwice, retryDelays: [0, 0]).features(near: here, within: 5_000)
        #expect(found.map(\.name) == ["Grave Creek"])
        #expect(busyTwice.calls == 3)

        // Still busy after the tries it has: an error, not an empty list.
        let down = FlakyHTTPClient(failures: [502, 502, 502], body: body)
        await #expect(throws: HTTPError.self) { try await OverpassProvider(http: down, retryDelays: [0, 0]).features(near: here, within: 5_000) }
        #expect(down.calls == 3)

        // A bad request won't get better.
        let bad = FlakyHTTPClient(failures: [400], body: body)
        await #expect(throws: HTTPError.self) { try await OverpassProvider(http: bad, retryDelays: [0, 0]).features(near: here, within: 5_000) }
        #expect(bad.calls == 1)
    }

    @Test func overpassSkipsUnnamedFeaturesAndFeaturesWithoutAPlace() async throws {
        let provider = OverpassProvider(http: InlineHTTPClient(body: """
        {"elements":[
          {"type":"node","id":1,"lat":-45.0,"lon":168.5,"tags":{"natural":"peak"}},
          {"type":"node","id":2,"lat":-45.0,"lon":168.5,"tags":{"place":"hamlet","name":"Nugget Point",
           "wikipedia":"en:Nugget Point"}},
          {"type":"way","id":3,"tags":{"tourism":"camp_site","name":"Somewhere Without A Center"}}]}
        """))
        let found = try await provider.features(near: Coordinate(latitude: -45.0, longitude: 168.5),
                                                within: 10_000)

        #expect(found.map(\.name) == ["Nugget Point"])         // unnamed, then unlocatable, both dropped
        #expect(found.first?.kind == "place=hamlet")
        #expect(found.first?.wikipedia == "en:Nugget Point")
    }

    @Test func overpassQueryCoversTheSevenFeatureGroups() {
        let ql = OverpassProvider.query(around: twelveMileDelta)

        #expect(ql.hasPrefix("[out:json][timeout:25];"))
        #expect(ql.hasSuffix("out center tags;"))
        #expect(ql.components(separatedBy: ";").filter { $0.contains("around:") }.count == 7)
        for radius in ["around:300", "around:2000", "around:5000", "around:3000", "around:40"] {
            #expect(ql.contains(radius), "missing the \(radius) group")
        }
        #expect(ql.contains(#""waterway"~"^(river|stream)$""#))
        #expect(ql.contains("camp_site") && ql.contains("wilderness_hut") && ql.contains("apartment"))
        #expect(ql.contains(#""natural"="peak""#) && ql.contains(#""bridge""#))
        #expect(ql.contains(#""building"~"^(house|"#) && ql.contains(#""addr:housenumber""#))
        #expect(ql.contains("-45.0671,168.5448"))
    }

    @Test func overpassSendsTheQueryEncodedInTheURL() async throws {
        let (provider, http) = makeOverpass()
        _ = try await provider.features(near: twelveMileDelta, within: 5_000)

        // GET only, so the QL rides in the query string, percent-encoded.
        let raw = try #require(http.requested.first).absoluteString
        #expect(raw.hasPrefix("https://overpass-api.de/api/interpreter?data=%5Bout%3Ajson%5D"))
        #expect(raw.contains("around%3A300"))

        let requested = decoded(try #require(http.requested.first))
        #expect(requested.contains(#"nwr["waterway"~"^(river|stream)$"]["name"](around:300,-45.0671,168.5448)"#))
        #expect(requested.contains("out center tags;"))
    }

    // MARK: - HTML

    @Test func htmlTextReducesAPageToText() {
        let url = URL(string: "https://www.doc.govt.nz/parks-and-recreation/twelve-mile-delta/")!
        let page = HTMLText.document(html: """
        <html><head><TITLE>Twelve Mile Delta &amp; Track &#8212; notes</TITLE>
        <script>var hidden = "not prose";</script>
        <style>body { color: red }</style></head>
        <body>
        <!-- a comment, with <p>markup</p> inside it -->
        <header><h1>Department of Conservation</h1></header>
        <nav><a href="/tracks">All tracks</a></nav>
        <article><section>
        <h2>Getting there</h2>
        <p>Camp at the <b>mouth</b> of the <i>Twelve&nbsp;Mile</i> &#183; creek; DOC says &quot;no fires&quot; &lt;30 m from water &#39;tents only&#39;.</p>
        <div>   Spaced    out    text   </div>
        <p>Ridge &#x2014; 1182 m high.</p>
        <table><tr><th>Facility</th><th>State</th></tr><tr><td>Toilets</td><td>yes</td></tr></table>
        <ul><li>Boating</li><li>Fishing</li></ul>
        </section></article>
        <noscript>Turn on JavaScript to see the map.</noscript>
        <footer>Copyright &quot;DOC&quot;</footer>
        </body></html>
        """, url: url)

        #expect(page.url == url)
        // Case-insensitive <title>, entities decoded, one line.
        #expect(page.title == "Twelve Mile Delta & Track — notes")

        // Nested tags disappear, the text between them stays, entities are resolved.
        #expect(page.text.contains("Camp at the mouth of the Twelve Mile · creek; "
                                   + "DOC says \"no fires\" <30 m from water 'tents only'."))
        #expect(page.text.contains("Spaced out text"))
        #expect(page.text.contains("Ridge — 1182 m high."))
        // Table rows read as " | cell | cell", one row per line.
        #expect(page.text.contains("| Facility | State"))
        #expect(page.text.contains("| Toilets | yes"))
        // Block elements break the line; headings and list items get lines of their own.
        let lines = page.text.split(separator: "\n").map(String.init)
        #expect(lines.contains("Getting there"))
        #expect(lines.contains("Boating") && lines.contains("Fishing"))

        // Scripts, styles, chrome and comments never make it into the text.
        for absent in ["not prose", "color: red", "All tracks", "Turn on JavaScript",
                       "Copyright", "Department of Conservation", "markup"] {
            #expect(!page.text.contains(absent), "kept \(absent)")
        }
        // No tags and no entities left — the only "<" is the one &lt; stood for.
        #expect(!page.text.contains("</") && !page.text.contains("<b>"))
        #expect(!page.text.contains("&amp;") && !page.text.contains("&#"))
        #expect(!page.text.contains("\n\n\n"))     // paragraphs keep one blank line between them
    }
}

/// Serves one literal reply, for the cases no fixture covers.
private struct InlineHTTPClient: HTTPClient {
    let body: String
    func data(from url: URL) async throws -> Data { Data(body.utf8) }
}

/// Fails with the given HTTP statuses, one per call, then serves `body`.
final class FlakyHTTPClient: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var failures: [Int]
    private let body: String
    private var _calls = 0
    init(failures: [Int], body: String) { self.failures = failures; self.body = body }
    var calls: Int { lock.withLock { _calls } }
    func data(from url: URL) async throws -> Data {
        let failure: Int? = lock.withLock { _calls += 1; return failures.isEmpty ? nil : failures.removeFirst() }
        if let failure { throw HTTPError.status(failure, url) }
        return Data(body.utf8)
    }
}
