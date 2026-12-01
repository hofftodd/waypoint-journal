import Foundation

/// One segment between consecutive kept points.
private struct TrackSegment {
    let distance: Double
    let duration: Double

    var speed: Double { duration > 0 ? distance / duration : 0 }
    /// Faster than 70 m/s is a GPS fix jump, not travel; zero-length gaps are unusable.
    var isJump: Bool { duration <= 0 || speed > 70 }
}

/// One alternating ascent or descent leg of the smoothed altitude profile.
private struct VerticalLeg {
    enum Direction { case ascent, descent }
    let direction: Direction
    let startAltitude: Double
    let endAltitude: Double
    let start: Date
    let end: Date

    var vertical: Double { abs(endAltitude - startAltitude) }
    var duration: Double { end.timeIntervalSince(start) }
}

/// Reduces a day's raw track to the numbers fields need. SI throughout: metres, seconds, m/s.
public enum TrackAnalysis {
    public static func summarize(_ points: [TrackPoint]) -> TrackSummary {
        // Chronological, then drop fixes we don't trust.
        let kept = points
            .sorted { $0.time < $1.time }
            .filter { $0.horizontalAccuracy <= 50 }

        var summary = TrackSummary()
        guard !kept.isEmpty else { return summary }
        summary.start = kept.first?.time
        summary.end = kept.last?.time
        (summary.simplifiedPath, summary.pathBreaks) = simplifiedPath(kept)

        var segments: [TrackSegment] = []
        for i in 1..<kept.count {
            segments.append(TrackSegment(
                distance: kept[i - 1].coordinate.distance(to: kept[i].coordinate),
                duration: kept[i].time.timeIntervalSince(kept[i - 1].time)))
        }

        // Distance over the good segments; after a jump we continue from the next point.
        summary.distanceMetres = segments.reduce(0) { $0 + ($1.isJump ? 0 : $1.distance) }

        // Moving time: real movement across short gaps only.
        summary.movingTimeSeconds = segments.reduce(0) {
            $0 + ($1.isJump || $1.duration > 300 || $1.speed < 0.5 ? 0 : $1.duration)
        }
        summary.averageMovingSpeedMPS = summary.movingTimeSeconds > 0
            ? summary.distanceMetres / summary.movingTimeSeconds
            : 0
        summary.maxSpeedMPS = maxSpeed(segments)

        // Elevation from a 5-point centred moving average over points that have altitude.
        var altTimes: [Date] = []
        var altValues: [Double] = []
        for point in kept {
            guard let altitude = point.altitude else { continue }
            altTimes.append(point.time)
            altValues.append(altitude)
        }
        let smoothed = movingAverage(altValues)
        if !smoothed.isEmpty {
            summary.highPointMetres = smoothed.max()
            summary.lowPointMetres = smoothed.min()
            let (gain, loss) = gainAndLoss(smoothed)
            summary.elevationGainMetres = gain
            summary.elevationLossMetres = loss
            let (runs, vertical) = skiRuns(verticalLegs(smoothed: smoothed, times: altTimes))
            summary.skiRuns = runs
            summary.skiVerticalMetres = vertical
        }
        return summary
    }

    /// Centred moving average, window of 5 (fewer neighbours at the edges).
    private static func movingAverage(_ values: [Double]) -> [Double] {
        guard !values.isEmpty else { return [] }
        return (0..<values.count).map { i in
            let lo = max(0, i - 2), hi = min(values.count - 1, i + 2)
            let window = values[lo...hi]
            return window.reduce(0, +) / Double(window.count)
        }
    }

    /// Total gain and loss: a change counts only once it exceeds 3 m from the last turning point.
    private static func gainAndLoss(_ smoothed: [Double]) -> (gain: Double, loss: Double) {
        guard !smoothed.isEmpty else { return (0, 0) }
        var gain = 0.0, loss = 0.0
        var turning = smoothed[0]
        for value in smoothed.dropFirst() {
            if value - turning > 3 {
                gain += value - turning
                turning = value
            } else if turning - value > 3 {
                loss += turning - value
                turning = value
            }
        }
        return (gain, loss)
    }

    /// Split the smoothed profile into alternating ascent and descent legs at turning points
    /// (3 m hysteresis); each leg runs from one turning point to the next.
    private static func verticalLegs(smoothed: [Double], times: [Date]) -> [VerticalLeg] {
        guard smoothed.count > 1 else { return [] }
        var legs: [VerticalLeg] = []
        var direction: VerticalLeg.Direction?
        var turningAltitude = smoothed[0]
        var turningTime = times[0]
        var legStartAltitude = smoothed[0]
        var legStartTime = times[0]

        for i in 1..<smoothed.count {
            let value = smoothed[i]
            let time = times[i]
            switch direction {
            case .ascent where value > turningAltitude:
                turningAltitude = value
                turningTime = time
            case .ascent where turningAltitude - value > 3:
                legs.append(VerticalLeg(direction: .ascent, startAltitude: legStartAltitude,
                                        endAltitude: turningAltitude, start: legStartTime, end: turningTime))
                direction = .descent
                legStartAltitude = turningAltitude
                legStartTime = turningTime
                turningAltitude = value
                turningTime = time
            case .descent where value < turningAltitude:
                turningAltitude = value
                turningTime = time
            case .descent where value - turningAltitude > 3:
                legs.append(VerticalLeg(direction: .descent, startAltitude: legStartAltitude,
                                        endAltitude: turningAltitude, start: legStartTime, end: turningTime))
                direction = .ascent
                legStartAltitude = turningAltitude
                legStartTime = turningTime
                turningAltitude = value
                turningTime = time
            case nil where value - turningAltitude > 3:
                direction = .ascent
                turningAltitude = value
                turningTime = time
            case nil where turningAltitude - value > 3:
                direction = .descent
                turningAltitude = value
                turningTime = time
            default:
                break
            }
        }
        if let direction {
            legs.append(VerticalLeg(direction: direction, startAltitude: legStartAltitude,
                                    endAltitude: turningAltitude, start: legStartTime, end: turningTime))
        }
        return legs
    }

    /// Descents of at least 50 m vertical that come right after an ascent of at least 50 m
    /// at lift speed (0.5 to 6 m/s vertical).
    private static func skiRuns(_ legs: [VerticalLeg]) -> (runs: Int, verticalMetres: Double) {
        guard legs.count > 1 else { return (0, 0) }
        var runs = 0, vertical = 0.0
        for i in 1..<legs.count {
            let descent = legs[i]
            guard descent.direction == .descent, descent.vertical >= 50 else { continue }
            let ascent = legs[i - 1]
            guard ascent.direction == .ascent, ascent.vertical >= 50 else { continue }
            let rate = ascent.duration > 0 ? ascent.vertical / ascent.duration : 0
            guard rate >= 0.5, rate <= 6 else { continue }
            runs += 1
            vertical += descent.vertical
        }
        return (runs, vertical)
    }

    /// Highest speed over a window of consecutive segments covering at least 10 s;
    /// jump segments break the windows.
    private static func maxSpeed(_ segments: [TrackSegment]) -> Double {
        var best = 0.0
        for i in segments.indices where !segments[i].isJump {
            var distance = 0.0, duration = 0.0
            for j in i..<segments.count {
                let segment = segments[j]
                if segment.isJump { break }
                distance += segment.distance
                duration += segment.duration
                if duration >= 10 {
                    best = max(best, distance / duration)
                }
            }
        }
        return best
    }

    /// About 200 coordinates, evenly sampled by index, always including the first and last
    /// and both ends of every gap; plus where the gaps are, so the map leaves them open.
    /// A gap is 20 minutes and 500 m with nothing recorded in between.
    static func simplifiedPath(_ points: [TrackPoint]) -> ([Coordinate], [Int]?) {
        let count = points.count
        guard count > 0 else { return ([], nil) }
        let gapStarts = (1..<max(count, 1)).filter { i in
            points[i].time.timeIntervalSince(points[i - 1].time) > 20 * 60
                && points[i].coordinate.distance(to: points[i - 1].coordinate) > 500
        }
        var indexes = Set(count > 200 ? (0..<200).map { Int((Double($0) * Double(count - 1) / 199).rounded()) } : Array(0..<count))
        for i in gapStarts { indexes.insert(i - 1); indexes.insert(i) }
        let sorted = indexes.sorted()
        let breaks = gapStarts.compactMap { sorted.firstIndex(of: $0) }
        return (sorted.map { points[$0].coordinate }, breaks.isEmpty ? nil : breaks)
    }
}
