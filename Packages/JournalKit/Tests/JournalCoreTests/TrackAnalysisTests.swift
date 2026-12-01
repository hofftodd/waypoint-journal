import Foundation
import Testing
@testable import JournalCore

struct TrackAnalysisTests {
    /// Points every 10 s moving north from `latitude`, `step` metres per point.
    /// 1° latitude ≈ 111,195 m, so a 14 m step at 10 s is exactly 1.4 m/s.
    private func walk(from latitude: Double = 45, count: Int, step: Double = 14) -> [TrackPoint] {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let dLat = step / 111_195
        return (0..<count).map {
            TrackPoint(time: start.addingTimeInterval(Double($0) * 10),
                       coordinate: Coordinate(latitude: latitude + Double($0) * dLat, longitude: 0))
        }
    }

    /// Points every 10 s moving north at 1 m/s, altitude following `legs` of
    /// (vertical metres, duration seconds); `noise` adds up to ±2·noise m of wiggle.
    private func profileWalk(startingAt altitude: Double = 0,
                             legs: [(metres: Double, seconds: Double)],
                             noise: Double = 0) -> [TrackPoint] {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let dLat = 10.0 / 111_195
        var points: [TrackPoint] = [TrackPoint(time: start,
                                               coordinate: Coordinate(latitude: 45, longitude: 0),
                                               altitude: altitude)]
        var lat = 45.0, alt = altitude, t = start, i = 0
        for leg in legs {
            let steps = Int(leg.seconds / 10)
            for _ in 0..<steps {
                i += 1
                alt += leg.metres / Double(steps)
                let noisy = alt + 2 * noise * sin(Double(i) * 1.7)
                lat += dLat
                t += 10
                points.append(TrackPoint(time: t,
                                         coordinate: Coordinate(latitude: lat, longitude: 0),
                                         altitude: noisy))
            }
        }
        return points
    }

    @Test func emptyAndSinglePointAreZero() {
        let empty = TrackAnalysis.summarize([])
        #expect(empty.distanceMetres == 0)
        #expect(empty.elevationGainMetres == 0)
        #expect(empty.movingTimeSeconds == 0)
        #expect(empty.maxSpeedMPS == 0)
        #expect(empty.highPointMetres == nil)
        #expect(empty.lowPointMetres == nil)
        #expect(empty.start == nil)
        #expect(empty.end == nil)
        #expect(empty.skiRuns == 0)
        #expect(empty.simplifiedPath.isEmpty)

        let one = TrackAnalysis.summarize([
            TrackPoint(time: Date(timeIntervalSinceReferenceDate: 0),
                       coordinate: Coordinate(latitude: 45, longitude: 0)),
        ])
        #expect(one.distanceMetres == 0)
        #expect(one.movingTimeSeconds == 0)
        #expect(one.highPointMetres == nil)
        #expect(one.start != nil)
        #expect(one.end != nil)
    }

    @Test func straightWalkAtWalkingPace() {
        // 72 segments × 14 m = 1008 m at 1.4 m/s, one point every 10 s.
        let s = TrackAnalysis.summarize(walk(count: 73))
        #expect(abs(s.distanceMetres - 1000) < 20)            // ≈ 1000 m, ±2%
        #expect(abs(s.movingTimeSeconds - 714) / 714 < 0.03)  // ≈ 714 s, ±3%
        #expect(abs(s.maxSpeedMPS - 1.4) < 0.1)
    }

    @Test func gpsJumpDoesNotAddDistance() {
        var points = walk(count: 73)
        let bad = points[36]
        points[36] = TrackPoint(time: bad.time,
                                coordinate: Coordinate(latitude: bad.coordinate.latitude + 5_000.0 / 111_195,
                                                       longitude: 0))
        let s = TrackAnalysis.summarize(points)
        // The two 5 km segments are jumps and don't count; the walk itself is intact.
        #expect(abs(s.distanceMetres - 1008) < 100)
    }

    @Test func hikeUpAndDownIsNotSkiing() {
        // 300 m up and 300 m down at 0.1 m/s vertical, ±2 m altitude noise.
        let points = profileWalk(legs: [(300, 3000), (-300, 3000)], noise: 1)
        let s = TrackAnalysis.summarize(points)
        #expect(abs(s.elevationGainMetres - 300) < 30)  // within 10%
        #expect(abs(s.elevationLossMetres - 300) < 30)  // within 10%
        #expect(s.skiRuns == 0)  // 0.1 m/s is far too slow to be a lift
    }

    @Test func liftRidesCountAsSkiRuns() {
        // Three 400 m lifts at 2.5 m/s, each followed by a 400 m run,
        // with 50 s pauses at the top and bottom so the smoothed peaks stay sharp.
        let cycle: [(metres: Double, seconds: Double)] = [(400, 160), (0, 40), (-400, 160), (0, 40)]
        let s = TrackAnalysis.summarize(profileWalk(legs: cycle + cycle + cycle))
        #expect(s.skiRuns == 3)
        #expect(abs(s.skiVerticalMetres - 1200) / 1200 < 0.05)
    }

    @Test func descentBeforeAnyLiftDoesNotCount() {
        // 200 m down first, then one 300 m lift and one 300 m run.
        let points = profileWalk(startingAt: 200,
                                 legs: [(-200, 100), (0, 40), (300, 120), (0, 40), (-300, 120), (0, 40)])
        let s = TrackAnalysis.summarize(points)
        #expect(s.skiRuns == 1)
        #expect(abs(s.skiVerticalMetres - 300) < 15)
    }

    @Test func simplifiedPathKeepsEndsAndCapsAt200() {
        let points = walk(count: 5000)
        let s = TrackAnalysis.summarize(points)
        #expect(s.simplifiedPath.count <= 200)
        #expect(s.simplifiedPath.first == points.first?.coordinate)
        #expect(s.simplifiedPath.last == points.last?.coordinate)
    }

    @Test func inaccuratePointsAreDropped() {
        var points = walk(count: 11)
        let bad = points[5]
        points[5] = TrackPoint(time: bad.time,
                               coordinate: Coordinate(latitude: bad.coordinate.latitude + 5_000.0 / 111_195,
                                                      longitude: 0),
                               horizontalAccuracy: 100)
        let s = TrackAnalysis.summarize(points)
        #expect(abs(s.distanceMetres - 140) < 10)  // the bad fix is out, the walk is intact
        #expect(s.simplifiedPath.count == 10)
    }
}

struct TrackGapTests {
    @Test func aGapInTheRecordingIsNotBridged() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        func p(_ minutes: Double, _ lat: Double) -> TrackPoint {
            TrackPoint(time: t0.addingTimeInterval(minutes * 60), coordinate: Coordinate(latitude: lat, longitude: -121.4))
        }
        // Morning walk, then two hours later another 30 km north.
        let points = (0..<30).map { p(Double($0), 43.97 + Double($0) * 0.0005) }
                   + (0..<30).map { p(150 + Double($0), 44.25 + Double($0) * 0.0005) }
        let s = TrackAnalysis.summarize(points)
        #expect(s.pathBreaks == [30])
        #expect(s.pathPieces.map(\.count) == [30, 30])

        let one = TrackAnalysis.summarize(Array(points.prefix(30)))
        #expect(one.pathBreaks == nil)
        #expect(one.pathPieces.count == 1)
    }

    @Test func oldSummariesStillDecode() throws {
        let old = #"{"distanceMetres":10,"elevationGainMetres":0,"elevationLossMetres":0,"movingTimeSeconds":0,"maxSpeedMPS":0,"averageMovingSpeedMPS":0,"skiRuns":0,"skiVerticalMetres":0,"simplifiedPath":[]}"#
        let s = try JSONDecoder().decode(TrackSummary.self, from: Data(old.utf8))
        #expect(s.pathPieces.isEmpty)
    }
}
