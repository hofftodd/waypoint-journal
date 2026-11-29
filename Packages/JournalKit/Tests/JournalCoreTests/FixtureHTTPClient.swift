import Foundation
@testable import JournalCore

/// Serves fixture files for URLs containing a given substring, and records every request.
final class FixtureHTTPClient: HTTPClient, @unchecked Sendable {
    private let routes: [(match: String, file: String)]
    private let lock = NSLock()
    private var _requested: [URL] = []

    /// `routes`: URL substring → fixture file name in `Fixtures/`. First match wins.
    init(_ routes: [(String, String)]) {
        self.routes = routes.map { (match: $0.0, file: $0.1) }
    }

    var requested: [URL] { lock.withLock { _requested } }

    func data(from url: URL) async throws -> Data {
        lock.withLock { _requested.append(url) }
        guard let route = routes.first(where: { url.absoluteString.contains($0.match) }) else {
            throw HTTPError.status(404, url)
        }
        return try Fixture.data(route.file)
    }
}

enum Fixture {
    static func data(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Fixtures")!
        return try Data(contentsOf: url)
    }
}
