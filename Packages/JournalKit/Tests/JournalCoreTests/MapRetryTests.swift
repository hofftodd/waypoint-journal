import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import JournalCore

/// The map service (Overpass) is a shared public server, often at capacity for a few
/// seconds. Its error was once taken as "nothing nearby", so a day rafting the Rogue never
/// learned of the river. `OverpassProvider` tries again; these pin down when.
struct MapRetryTests {
    static let here = Coordinate(latitude: 42.6486, longitude: -123.5853)
    static let body = #"{"elements":[{"type":"node","id":1,"lat":42.6486,"lon":-123.5853,"tags":{"name":"Grave Creek","waterway":"stream"}}]}"#

    /// Answers with each outcome in turn, then with `body`, and counts the calls.
    final class ScriptedHTTP: HTTPClient, @unchecked Sendable {
        enum Outcome { case status(Int), error(any Error) }
        private let lock = NSLock()
        private var outcomes: [Outcome]
        private let body: String
        private var _calls: [ContinuousClock.Instant] = []
        init(_ outcomes: [Outcome], body: String = MapRetryTests.body) { self.outcomes = outcomes; self.body = body }
        var calls: Int { lock.withLock { _calls.count } }
        /// Time between consecutive calls, in seconds.
        var gaps: [Double] {
            let times = lock.withLock { _calls }
            return zip(times, times.dropFirst()).map { a, b in
                let d = b - a
                return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
            }
        }
        func data(from url: URL) async throws -> Data {
            let next: Outcome? = lock.withLock { _calls.append(.now); return outcomes.isEmpty ? nil : outcomes.removeFirst() }
            switch next {
            case .status(let code): throw HTTPError.status(code, url)
            case .error(let error): throw error
            case nil: return Data(body.utf8)
            }
        }
    }

    func provider(_ http: ScriptedHTTP, delays: [Double] = [0, 0]) -> OverpassProvider {
        OverpassProvider(http: http, retryDelays: delays)
    }

    @Test func waitsAFewSecondsTwiceByDefault() {
        #expect(OverpassProvider(http: ScriptedHTTP([])).retryDelays == [3, 8])
    }

    @Test func aRateLimitIsTriedAgain() async throws {
        let http = ScriptedHTTP([.status(429)])
        let found = try await provider(http).features(near: Self.here, within: 5_000)
        #expect(found.map(\.name) == ["Grave Creek"])
        #expect(http.calls == 2)
    }

    @Test func aDroppedConnectionIsTriedAgain() async throws {
        let http = ScriptedHTTP([.error(URLError(.networkConnectionLost)), .error(URLError(.timedOut))])
        let found = try await provider(http).features(near: Self.here, within: 5_000)
        #expect(found.map(\.name) == ["Grave Creek"])
        #expect(http.calls == 3)
    }

    @Test func eachTryWaitsItsOwnDelay() async throws {
        let http = ScriptedHTTP([.status(503), .status(502)])
        _ = try await provider(http, delays: [0.05, 0.2]).features(near: Self.here, within: 5_000)
        let gaps = http.gaps
        #expect(gaps.count == 2)
        #expect(gaps[0] >= 0.05)
        #expect(gaps[1] >= 0.2)
    }

    @Test func noDelaysMeansOneTry() async {
        let http = ScriptedHTTP([.status(504)])
        await #expect(throws: HTTPError.self) { try await provider(http, delays: []).features(near: Self.here, within: 5_000) }
        #expect(http.calls == 1)
    }

    @Test func theLastErrorIsWhatComesBack() async {
        let http = ScriptedHTTP([.status(502), .status(503), .status(504)])
        let error = await #expect(throws: HTTPError.self) { try await provider(http).features(near: Self.here, within: 5_000) }
        guard case .status(let code, _) = error else { Issue.record("no error"); return }
        #expect(code == 504)
        #expect(http.calls == 3)
    }

    @Test func clientErrorsOtherThanARateLimitArentTriedAgain() async {
        for code in [400, 403, 404] {
            let http = ScriptedHTTP([.status(code)])
            await #expect(throws: HTTPError.self) { try await provider(http).features(near: Self.here, within: 5_000) }
            #expect(http.calls == 1, "\(code)")
        }
    }

    @Test func cancellingStopsTheTries() async {
        let http = ScriptedHTTP([.error(CancellationError())])
        await #expect(throws: CancellationError.self) { try await provider(http).features(near: Self.here, within: 5_000) }
        #expect(http.calls == 1)
    }

    @Test func cancellingDuringTheWaitStopsIt() async {
        let http = ScriptedHTTP([.status(502)])
        let task = Task { try await provider(http, delays: [30]).features(near: Self.here, within: 5_000) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(http.calls == 1)
    }

    @Test func trailsAreTriedAgainToo() async throws {
        let trail = #"{"elements":[{"type":"way","tags":{"name":"Rogue River Trail"},"geometry":[{"lat":42.6486,"lon":-123.5853},{"lat":42.6500,"lon":-123.5900}]}]}"#
        let http = ScriptedHTTP([.status(502)], body: trail)
        let found = try await provider(http).trails(along: [Self.here, Coordinate(latitude: 42.6500, longitude: -123.5900)])
        #expect(found.map(\.name) == ["Rogue River Trail"])
        #expect(http.calls == 2)
    }

    /// What the eval and the app need: a map that's down is an error, never "nothing here".
    @Test func aMapThatStaysDownIsAnErrorNotAnEmptyMap() async {
        let http = ScriptedHTTP([.error(URLError(.cannotConnectToHost)), .status(502), .status(502)])
        await #expect(throws: (any Error).self) { try await provider(http).features(near: Self.here, within: 5_000) }
    }
}
