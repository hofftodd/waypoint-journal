import Foundation
import Testing
@testable import JournalCore

struct TrailMatcherTests {
    /// A point `north` and `east` metres from a spot on the Deschutes.
    func at(_ north: Double, _ east: Double) -> Coordinate {
        Coordinate(latitude: 43.99 + north / 111_320, longitude: -121.41 + east / (111_320 * cos(43.99 * .pi / 180)))
    }
    /// A line north from `from` to `to` metres, `east` metres across, a point every 50 m.
    func line(from: Double, to: Double, east: Double = 0) -> [Coordinate] {
        stride(from: from, through: to, by: 50).map { at($0, east) }
    }

    @Test func theTrailTheTrackFollowedIsNamed() {
        let river = MappedTrail(name: "Deschutes River Trail", lines: [line(from: -200, to: 4_200, east: 15)])
        let road = MappedTrail(name: "Forest Road 41", lines: [line(from: 0, to: 4_000, east: 400)])
        let matches = TrailMatcher.match(track: line(from: 0, to: 4_000), trails: [road, river])
        #expect(matches.map(\.name) == ["Deschutes River Trail"])
        #expect((matches.first?.coverage ?? 0) > 0.95)
        #expect(TrailMatcher.description(matches) == "Deschutes River Trail")
    }

    @Test func aTrailInPiecesIsOneTrail() {
        let pieces = [MappedTrail(name: "Deschutes River Trail", lines: [line(from: 0, to: 2_000)]),
                      MappedTrail(name: "deschutes river trail", lines: [line(from: 2_000, to: 4_000)])]
        let matches = TrailMatcher.match(track: line(from: 0, to: 4_000), trails: pieces)
        #expect(matches.count == 1)
        #expect((matches.first?.coverage ?? 0) > 0.95)
    }

    @Test func aDaySplitBetweenTwoTrailsNamesBoth() {
        let first = MappedTrail(name: "Tumalo Falls Trail", lines: [line(from: 0, to: 2_400)])
        let second = MappedTrail(name: "North Fork Trail", lines: [line(from: 2_500, to: 4_000)])
        let matches = TrailMatcher.match(track: line(from: 0, to: 4_000), trails: [second, first])
        #expect(TrailMatcher.description(matches) == "Tumalo Falls Trail and North Fork Trail")
    }

    @Test func crossingATrailIsntFollowingIt() {
        // The trail runs east–west across the track.
        let across = MappedTrail(name: "Crossing Trail", lines: [stride(from: -2_000.0, through: 2_000, by: 50).map { at(2_000, $0) }])
        #expect(TrailMatcher.match(track: line(from: 0, to: 4_000), trails: [across]).isEmpty)
        #expect(TrailMatcher.description([]) == nil)
    }

    @Test func distanceIsToTheLineNotItsPoints() {
        // Two points 1 km apart; the track point is beside the middle of the line between.
        let d = TrailMatcher.distance(from: at(500, 30), toLine: [at(0, 0), at(1_000, 0)])
        #expect(abs(d - 30) < 1)
        #expect(TrailMatcher.distance(from: at(1_200, 0), toLine: [at(0, 0), at(1_000, 0)]) > 195)
    }

    @Test func overpassTrailsAreReadFromWaysAndRoutes() throws {
        let json = """
        {"elements":[
          {"type":"way","id":1,"tags":{"name":"Deschutes River Trail","highway":"path"},
           "geometry":[{"lat":43.99,"lon":-121.41},{"lat":43.995,"lon":-121.41}]},
          {"type":"relation","id":2,"tags":{"name":"Oregon Timber Trail","route":"mtb"},
           "members":[{"type":"way","ref":3,"role":"","geometry":[null,{"lat":43.99,"lon":-121.42},{"lat":43.991,"lon":-121.42}]},
                      {"type":"node","ref":4,"role":""}]},
          {"type":"way","id":5,"tags":{"highway":"path"},"geometry":[{"lat":1,"lon":1}]}
        ]}
        """
        let trails = try OverpassProvider.trails(from: Data(json.utf8))
        #expect(trails.map(\.name) == ["Deschutes River Trail", "Oregon Timber Trail"])
        #expect(trails[1].lines == [[Coordinate(latitude: 43.99, longitude: -121.42), Coordinate(latitude: 43.991, longitude: -121.42)]])
    }

    @Test func theQueryFollowsTheTrackAndClipsToIt() {
        let query = OverpassProvider.trailQuery(along: line(from: 0, to: 4_000))
        #expect(query.contains("around:60,43.99000,-121.41000,"))
        #expect(query.contains("out tags geom(43.98000,-121.42000,"))
    }
}
