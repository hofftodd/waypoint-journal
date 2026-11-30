import Foundation

/// A photo that survived the burst collapse, standing in for everything it was taken with.
private struct Contender {
    let photo: PhotoCandidate
    /// Score before the variety penalty.
    let base: Double
    /// What the photo stands for: a visit or a clock hour.
    let moment: String
    /// "stop" or "hour", for the reason.
    let momentWord: String
    /// Photos collapsed into this one; more than 1 means it won a burst.
    let burstSize: Int
}

/// Photo suggestions for a day (docs/plan.md, Intelligence → Photo suggestions): screenshots
/// and utility shots go, bursts collapse to their best frame, and the picks stay spread over
/// the day's stops and hours. Pure and Foundation-only; the Vision scores come from
/// JournalPlatform.
public enum PhotoRanking {
    /// Consecutive photos within this of each other can be the same moment shot twice.
    private static let burstWindow = 20.0
    /// Without feature prints to compare, only shots this close count as the same burst.
    private static let burstWindowWithoutPrint = 3.0
    /// Feature-print distance under which two photos are the same shot.
    private static let burstPrintDistance = 0.5
    /// A photo this close to a visit stands for that stop.
    private static let visitRadius = 500.0
    /// Each further pick from one moment has to beat this much of itself.
    private static let repeatFactor = 0.6

    private static let favouriteBonus = 0.25, peopleBonus = 0.1, crowdPenalty = 0.1
    private static let peopleMaxFaces = 4, crowdFaces = 8
    /// Composition at or above this (on the 0…1 scale) is worth saying out loud.
    private static let composedAt = 0.7

    /// The day's photos ranked for suggestion: highest adjusted score first, at most `limit`,
    /// ties going to the earlier shot and then the id so the same input always gives the
    /// same answer.
    public static func suggest(_ candidates: [PhotoCandidate], visits: [Coordinate] = [], limit: Int = 8)
        -> [PhotoSuggestion] {
        let photos = candidates
            .filter { !$0.isScreenshot && !$0.isUtility }
            .sorted { earlier($0, $1) }

        // One contender per burst, each standing for the moment it was taken in.
        var contenders: [Contender] = []
        var standing: [String: Int] = [:]        // moment -> photos standing for it
        let calendar = Calendar(identifier: .gregorian)
        for burst in burstGroups(photos) {
            guard let best = best(in: burst) else { continue }
            let m = moment(of: best, visits: visits, calendar: calendar)
            standing[m.key, default: 0] += 1
            contenders.append(Contender(photo: best, base: baseScore(best), moment: m.key,
                                        momentWord: m.word, burstSize: burst.count))
        }

        // Greedy on the adjusted score: a moment that already has a pick costs its next one.
        var taken: [String: Int] = [:]           // moment -> picks made from it
        var picks: [PhotoSuggestion] = []
        while picks.count < limit, let i = bestIndex(in: contenders, taken: taken) {
            let pick = contenders.remove(at: i)
            let reason = reasons(for: pick, solo: standing[pick.moment] == 1)
                .prefix(2).joined(separator: "; ")
            picks.append(PhotoSuggestion(id: pick.photo.id, score: adjusted(pick, taken: taken), reason: reason))
            taken[pick.moment, default: 0] += 1
        }
        return picks
    }

    /// Consecutive runs of near-identical shots, oldest run first.
    private static func burstGroups(_ photos: [PhotoCandidate]) -> [[PhotoCandidate]] {
        var groups: [[PhotoCandidate]] = []
        for photo in photos {
            if var last = groups.last, isSameBurst(last[last.count - 1], photo) {
                last.append(photo)
                groups[groups.count - 1] = last
            } else {
                groups.append([photo])
            }
        }
        return groups
    }

    /// Whether `photo` follows `previous` in the same burst: close in time, and either a
    /// matching feature print or too close in time to be anything else.
    private static func isSameBurst(_ previous: PhotoCandidate, _ photo: PhotoCandidate) -> Bool {
        let gap = photo.takenAt.timeIntervalSince(previous.takenAt)
        guard gap <= burstWindow else { return false }
        guard let distance = photo.distanceToPrevious else { return gap <= burstWindowWithoutPrint }
        return distance < burstPrintDistance
    }

    /// The best-scoring photo of a burst, earliest and then by id when two tie.
    private static func best(in burst: [PhotoCandidate]) -> PhotoCandidate? {
        burst.min {
            let (a, b) = (baseScore($0), baseScore($1))
            return a == b ? earlier($0, $1) : a > b
        }
    }

    /// What a photo stands for: the nearest visit when one is close enough, else its clock hour.
    private static func moment(of photo: PhotoCandidate, visits: [Coordinate], calendar: Calendar)
        -> (key: String, word: String) {
        if let coordinate = photo.coordinate, !visits.isEmpty {
            let nearest = visits
                .map { $0.distance(to: coordinate) }
                .enumerated()
                .min { $0.element < $1.element }
            if let near = nearest, near.element <= visitRadius {
                return ("visit:\(near.offset)", "stop")
            }
        }
        let parts = calendar.dateComponents([.year, .dayOfYear, .hour], from: photo.takenAt)
        return ("hour:\(parts.year ?? 0)-\(parts.dayOfYear ?? 0)-\(parts.hour ?? 0)", "hour")
    }

    /// Composition, favourites and the people there; crowds count against a photo.
    private static func baseScore(_ photo: PhotoCandidate) -> Double {
        var score = composition(photo)
        if photo.isFavorite { score += favouriteBonus }
        if (1...peopleMaxFaces).contains(photo.faceCount) { score += peopleBonus }
        if photo.faceCount > crowdFaces { score -= crowdPenalty }
        return score
    }

    /// Vision's aesthetics -1…1 on the 0…1 scale the ranking adds to.
    private static func composition(_ photo: PhotoCandidate) -> Double {
        (min(max(photo.aesthetics, -1), 1) + 1) / 2
    }

    private static func adjusted(_ c: Contender, taken: [String: Int]) -> Double {
        c.base * pow(repeatFactor, Double(taken[c.moment] ?? 0))
    }

    /// The pick with the highest adjusted score, earliest and then by id when two tie.
    private static func bestIndex(in pool: [Contender], taken: [String: Int]) -> Int? {
        var best: Int?
        for i in pool.indices {
            guard let j = best else { best = i; continue }
            let (a, b) = (adjusted(pool[i], taken: taken), adjusted(pool[j], taken: taken))
            if a > b || (a == b && earlier(pool[i].photo, pool[j].photo)) { best = i }
        }
        return best
    }

    /// The reason under the photo, most telling part first; the UI shows the first two.
    private static func reasons(for c: Contender, solo: Bool) -> [String] {
        var parts: [String] = []
        if c.burstSize > 1 { parts.append("Best of a burst of \(c.burstSize)") }
        if c.photo.isFavorite { parts.append("A favourite") }
        if (1...peopleMaxFaces).contains(c.photo.faceCount) { parts.append("People from the day") }
        if composition(c.photo) >= composedAt { parts.append("Well composed") }
        if solo { parts.append("Only photo from this \(c.momentWord)") }
        return parts.isEmpty ? ["From today"] : parts
    }

    private static func earlier(_ a: PhotoCandidate, _ b: PhotoCandidate) -> Bool {
        a.takenAt == b.takenAt ? a.id < b.id : a.takenAt < b.takenAt
    }
}
