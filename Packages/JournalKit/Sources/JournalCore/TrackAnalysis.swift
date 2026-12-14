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
        summary.tourLegs = tourLegs(kept)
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

    // MARK: Ski touring

    /// A ski tour's skin climbs and ski descents (docs/plan.md, Backcountry skiing), or nil
    /// unless at least one skin climb is followed by a ski descent. Only the laps are kept:
    /// the drive down to town and the errands after it are not part of the tour.
    ///
    /// 1. The track is cut into pieces at gaps over 5 minutes, at stops of 4 minutes or more
    ///    (standing still, not creeping downhill), and wherever it moves at road speed (12 m/s
    ///    held for a minute at under a 12% grade), so a drive never joins a run.
    /// 2. In each piece the altitude is averaged over 30 s and cut at turning points (10 m
    ///    hysteresis); legs under 50 m are folded into their neighbours, and the stops at each
    ///    end of a leg are trimmed off.
    /// 3. A climb slower than 0.25 m/s vertical (900 m/h) at walking pace (under 2 m/s) is a
    ///    skin; a good skin track is 400–600 m/h, an old fixed-grip chair still 1,000 m/h or
    ///    more. A descent averaging 3 m/s, or holding 5 m/s for 30 s, and no more than 15 times
    ///    as long as it is deep (a long runout is 10, a road down a valley 30) is a ski run.
    /// 4. Skins in a row within 2 hours of each other (lunch on the way up)
    ///    count as one climb; runs within 30 minutes (a regroup) as one descent. A lap is a
    ///    climb, then a run within 30 minutes, or within 2 hours when the run starts where the
    ///    climb topped out (coffee at the summit lodge); walking down between them (to a
    ///    couloir) doesn't break it. A descent holding 10 m/s for a minute at a road's grade
    ///    (under 12%) is a drive, not a run. Legs that aren't part of a lap are dropped.
    static func tourLegs(_ points: [TrackPoint]) -> [TourLeg]? {
        let pts = points.filter { $0.altitude != nil }
        guard pts.count >= 10 else { return nil }
        let moving = movingFlags(pts)
        var legs: [TourLeg] = []
        for piece in tourPieces(pts, moving: moving) where piece.count >= 10 {
            let sub = Array(pts[piece])
            let altitude = timeAveragedAltitude(sub, window: 30)
            let subMoving = Array(moving[piece])
            for cut in foldSmallLegs(turningLegs(altitude), altitude: altitude, minimum: 50) {
                var first = cut.from, last = cut.to
                while first < last, !subMoving[first] { first += 1 }
                while last > first, !subMoving[last] { last -= 1 }
                let duration = sub[last].time.timeIntervalSince(sub[first].time)
                guard duration > 0 else { continue }
                let vertical = abs(altitude[last] - altitude[first])
                let distance = pathLength(sub, from: first, to: last)
                let top = windowMaxSpeed(sub, from: first, to: last)
                let sustained = windowMaxSpeed(sub, from: first, to: last, window: 30)
                // Driving: a minute at 10 m/s or more on a road's grade (under 12%); a skier
                // that fast is dropping far more steeply.
                let driving = isDriving(sub, altitude: altitude, from: first, to: last)
                let kind: TourLeg.Kind = cut.up
                    ? (vertical / duration < 0.25 && distance / duration < 2 ? .skin : .lift)
                    : ((distance / duration >= 3 || sustained >= 5) && distance <= 15 * vertical && !driving ? .ski : .onFoot)
                legs.append(TourLeg(kind: kind, start: sub[first].time, end: sub[last].time,
                                    startAltitude: altitude[first], endAltitude: altitude[last],
                                    distanceMetres: distance, maxSpeedMPS: top))
            }
        }
        // Runs of the same kind, close together, as blocks; a lap is a skin block, then a ski block.
        // Climbs within 2 hours are one climb (lunch on the way up); runs within 30 minutes are
        // one run (a regroup), so a drive later can't join the last run.
        var blocks: [[TourLeg]] = []
        for leg in legs {
            let window: TimeInterval = leg.kind == .skin ? 7200 : 1800
            if let last = blocks.last?.last, last.kind == leg.kind, leg.start.timeIntervalSince(last.end) <= window {
                blocks[blocks.count - 1].append(leg)
            } else {
                blocks.append([leg])
            }
        }
        // A lap: a climb, then the next run, with only walking between (down to a couloir's
        // entrance); the walking isn't kept.
        var kept: [TourLeg] = []
        for (i, climb) in blocks.enumerated() where climb[0].kind == .skin {
            guard let j = blocks[(i + 1)...].firstIndex(where: { $0[0].kind != .onFoot }),
                  blocks[j][0].kind == .ski, isLap(top: climb[climb.count - 1], run: blocks[j][0]) else { continue }
            kept += climb + blocks[j]
        }
        return kept.isEmpty ? nil : kept
    }

    /// Whether any minute between two indexes moves at 10 m/s or more at under a 12% grade.
    private static func isDriving(_ pts: [TrackPoint], altitude: [Double], from: Int, to: Int) -> Bool {
        guard to > from else { return false }
        var cumulative = [0.0]
        for i in (from + 1)...to {
            let segment = TrackSegment(distance: pts[i - 1].coordinate.distance(to: pts[i].coordinate),
                                       duration: pts[i].time.timeIntervalSince(pts[i - 1].time))
            cumulative.append(cumulative.last! + (segment.isJump ? 0 : segment.distance))
        }
        var j = from
        for i in from...to {
            while j < to, pts[j].time.timeIntervalSince(pts[i].time) < 60 { j += 1 }
            let dt = pts[j].time.timeIntervalSince(pts[i].time)
            let distance = cumulative[j - from] - cumulative[i - from]
            guard dt >= 60, distance > 0 else { continue }
            if distance / dt >= 10, abs(altitude[j] - altitude[i]) / distance < 0.12 { return true }
        }
        return false
    }

    /// Whether a run follows a climb as one lap: within 30 minutes, or within 2 hours when it
    /// starts within 30 m of where the climb ended (a long break at the top).
    public static func isLap(top climb: TourLeg, run: TourLeg) -> Bool {
        let gap = run.start.timeIntervalSince(climb.end)
        guard gap >= 0 else { return false }
        return gap <= 1800 || (gap <= 7200 && abs(run.startAltitude - climb.endAltitude) <= 30)
    }

    /// Index ranges of the stretches of track a tour can be in: split at gaps over 5 minutes,
    /// stops of 4 minutes or more, and road speed (12 m/s over a minute), which are left out.
    /// A stop is not moving for 4 minutes, counted to the next fix (the edges of a 5-minute
    /// stop still read as moving), while the altitude stays
    /// within 15 m: creeping down the top of a run is still the run.
    private static func tourPieces(_ pts: [TrackPoint], moving: [Bool]) -> [Range<Int>] {
        // Road speed: the minute centred on each point, at a road's grade (a fast skier is steeper).
        var road = [Bool](repeating: false, count: pts.count)
        var lo = 0, hi = 0
        for i in pts.indices {
            while lo < i, pts[i].time.timeIntervalSince(pts[lo].time) > 30 { lo += 1 }
            while hi < pts.count - 1, pts[hi + 1].time.timeIntervalSince(pts[i].time) <= 30 { hi += 1 }
            let dt = pts[hi].time.timeIntervalSince(pts[lo].time)
            let distance = pathLength(pts, from: lo, to: hi)
            let drop = abs((pts[hi].altitude ?? 0) - (pts[lo].altitude ?? 0))
            road[i] = dt >= 30 && distance / dt >= 12 && drop < 0.12 * distance
        }
        // Long stops: runs of not moving lasting 5 minutes or more.
        var stopped = [Bool](repeating: false, count: pts.count)
        var runStart: Int?
        for i in pts.indices.map({ $0 }) + [pts.count] {
            if i < pts.count, !moving[i] {
                if runStart == nil { runStart = i }
                continue
            }
            if let start = runStart {
                let end = pts[min(i, pts.count - 1)].time
                let heights = pts[start..<i].compactMap(\.altitude)
                let still = (heights.max() ?? 0) - (heights.min() ?? 0) <= 15
                if end.timeIntervalSince(pts[start].time) >= 240, still {
                    for j in start..<i { stopped[j] = true }
                }
            }
            runStart = nil
        }
        var pieces: [Range<Int>] = []
        var start: Int?
        for i in pts.indices {
            let gap = i > 0 && pts[i].time.timeIntervalSince(pts[i - 1].time) > 300
            if let s = start, gap || road[i] || stopped[i] { pieces.append(s..<i); start = nil }
            if start == nil, !road[i], !stopped[i] { start = i }
        }
        if let s = start { pieces.append(s..<pts.count) }
        return pieces
    }

    /// Altitude averaged over a window centred on each point (`window` seconds wide).
    private static func timeAveragedAltitude(_ pts: [TrackPoint], window: Double) -> [Double] {
        var out: [Double] = [], lo = 0, hi = 0, sum = 0.0
        for p in pts {
            while hi < pts.count, pts[hi].time.timeIntervalSince(p.time) <= window / 2 {
                sum += pts[hi].altitude!; hi += 1
            }
            while p.time.timeIntervalSince(pts[lo].time) > window / 2 {
                sum -= pts[lo].altitude!; lo += 1
            }
            out.append(sum / Double(hi - lo))
        }
        return out
    }

    /// Whether each point is on the move: at least 0.3 m/s between the points 15 s either side
    /// of it (or its neighbours, when fixes are further apart).
    private static func movingFlags(_ pts: [TrackPoint]) -> [Bool] {
        var flags: [Bool] = [], lo = 0, hi = 0
        for i in pts.indices {
            while lo < i - 1, pts[i].time.timeIntervalSince(pts[lo + 1].time) >= 15 { lo += 1 }
            hi = max(hi, min(i + 1, pts.count - 1))
            while hi < pts.count - 1, pts[hi + 1].time.timeIntervalSince(pts[i].time) <= 15 { hi += 1 }
            let a = min(lo, i), b = hi
            let dt = pts[b].time.timeIntervalSince(pts[a].time)
            flags.append(dt > 0 && pts[a].coordinate.distance(to: pts[b].coordinate) / dt >= 0.3)
        }
        return flags
    }

    /// Alternating climbs and descents between turning points (10 m hysteresis), as indexes.
    private static func turningLegs(_ altitude: [Double]) -> [(up: Bool, from: Int, to: Int)] {
        var legs: [(up: Bool, from: Int, to: Int)] = []
        var up: Bool?
        var start = 0, turn = 0, low = 0, high = 0
        for i in altitude.indices.dropFirst() {
            let a = altitude[i]
            guard let going = up else {
                if a < altitude[low] { low = i }
                if a > altitude[high] { high = i }
                if a - altitude[low] > 10 { up = true; start = low; turn = i }
                else if altitude[high] - a > 10 { up = false; start = high; turn = i }
                continue
            }
            if going ? a > altitude[turn] : a < altitude[turn] {
                turn = i
            } else if abs(altitude[turn] - a) > 10 {
                legs.append((going, start, turn))
                up = !going; start = turn; turn = i
            }
        }
        if let up { legs.append((up, start, turn)) }
        return legs
    }

    /// Folds each leg of less than `minimum` vertical, with the leg after it, into the leg
    /// before it (a dip on the skin track stays part of the climb); then moves every boundary
    /// to the true high or low point.
    private static func foldSmallLegs(_ raw: [(up: Bool, from: Int, to: Int)], altitude: [Double],
                                      minimum: Double) -> [(up: Bool, from: Int, to: Int)] {
        var legs = raw
        while legs.count > 1, let k = legs.indices.min(by: {
            abs(altitude[legs[$0].to] - altitude[legs[$0].from]) < abs(altitude[legs[$1].to] - altitude[legs[$1].from])
        }), abs(altitude[legs[k].to] - altitude[legs[k].from]) < minimum {
            if k == 0 {
                legs[1].from = legs[0].from; legs.remove(at: 0)
            } else if k == legs.count - 1 {
                legs[k - 1].to = legs[k].to; legs.remove(at: k)
            } else {
                legs[k - 1].to = legs[k + 1].to; legs.removeSubrange(k...(k + 1))
            }
        }
        if legs.count == 1, abs(altitude[legs[0].to] - altitude[legs[0].from]) < minimum { return [] }
        for k in legs.indices {
            if k > 0 { legs[k].from = legs[k - 1].to }
            let range = legs[k].from...legs[k].to
            let end = legs[k].up ? range.max { altitude[$0] < altitude[$1] } : range.min { altitude[$0] < altitude[$1] }
            legs[k].to = end ?? legs[k].to
        }
        return legs
    }

    /// Distance between two indexes, leaving out GPS jumps.
    private static func pathLength(_ pts: [TrackPoint], from: Int, to: Int) -> Double {
        guard to > from else { return 0 }
        var total = 0.0
        for i in (from + 1)...to {
            let segment = TrackSegment(distance: pts[i - 1].coordinate.distance(to: pts[i].coordinate),
                                       duration: pts[i].time.timeIntervalSince(pts[i - 1].time))
            if !segment.isJump { total += segment.distance }
        }
        return total
    }

    /// Fastest average speed over any `window`-second stretch between two indexes.
    private static func windowMaxSpeed(_ pts: [TrackPoint], from: Int, to: Int, window: Double = 10) -> Double {
        guard to > from else { return 0 }
        var cumulative = [0.0]
        for i in (from + 1)...to {
            let segment = TrackSegment(distance: pts[i - 1].coordinate.distance(to: pts[i].coordinate),
                                       duration: pts[i].time.timeIntervalSince(pts[i - 1].time))
            cumulative.append(cumulative.last! + (segment.isJump ? 0 : segment.distance))
        }
        var best = 0.0, j = from
        for i in from...to {
            while j < to, pts[j].time.timeIntervalSince(pts[i].time) < window { j += 1 }
            let dt = pts[j].time.timeIntervalSince(pts[i].time)
            if dt >= window { best = max(best, (cumulative[j - from] - cumulative[i - from]) / dt) }
        }
        return best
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
    public static func simplifiedPath(_ points: [TrackPoint]) -> ([Coordinate], [Int]?) {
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
