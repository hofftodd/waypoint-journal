import Foundation
import Testing
@testable import JournalCore

struct PhotoRankingTests {
    /// Wall-clock times in the current zone, so burst and hour grouping mean the same thing
    /// wherever the tests run: everything sits inside 10:05 plus `seconds`.
    private func shot(_ id: String, seconds: TimeInterval = 0, hour: Int? = nil, coordinate: Coordinate? = nil,
                      aesthetics: Double = 0, isUtility: Bool = false, isScreenshot: Bool = false,
                      isFavorite: Bool = false, faceCount: Int = 0, distanceToPrevious: Double? = nil)
        -> PhotoCandidate {
        var parts = DateComponents(year: 2026, month: 2, day: 14, hour: 10, minute: 5)
        parts.hour = hour ?? parts.hour
        let base = Calendar.current.date(from: parts)!
        return PhotoCandidate(id: id, takenAt: base.addingTimeInterval(seconds), coordinate: coordinate,
                              aesthetics: aesthetics, isUtility: isUtility, isScreenshot: isScreenshot,
                              isFavorite: isFavorite, faceCount: faceCount, distanceToPrevious: distanceToPrevious)
    }

    private let stopA = Coordinate(latitude: 45.0, longitude: 8.0)
    private let stopB = Coordinate(latitude: 46.0, longitude: 9.0)

    @Test func screenshotsAndUtilityShotsNeverAppear() {
        let picks = PhotoRanking.suggest([
            shot("screenshot", aesthetics: 1, isScreenshot: true),
            shot("receipt", aesthetics: 1, isUtility: true),
            shot("photo", aesthetics: 0),
        ])
        #expect(picks.map(\.id) == ["photo"])
    }

    @Test func burstCollapsesToItsBestFrame() {
        let picks = PhotoRanking.suggest([
            shot("b1", seconds: 0, aesthetics: 0.1),
            shot("b2", seconds: 2, aesthetics: 0.2, distanceToPrevious: 0.1),
            shot("b3", seconds: 4, aesthetics: 0.9, distanceToPrevious: 0.2),
            shot("b4", seconds: 6, aesthetics: 0.3, distanceToPrevious: 0.1),
            shot("b5", seconds: 8, aesthetics: 0.15, distanceToPrevious: 0.3),
        ])
        #expect(picks.count == 1)
        #expect(picks[0].id == "b3")
        #expect(picks[0].reason.contains("burst of 5"))
    }

    @Test func shotsFarApartOrFarApartInPrintAreNotOneBurst() {
        let picks = PhotoRanking.suggest([
            shot("a", seconds: 0, aesthetics: 0.5),
            shot("b", seconds: 2, aesthetics: 0.5, distanceToPrevious: 0.9),   // different shot
            shot("c", seconds: 30, aesthetics: 0.5),                           // 28 s later, no print
        ])
        #expect(picks.count == 3)
    }

    @Test func favouritesOutrankSimilarPhotos() {
        let picks = PhotoRanking.suggest([
            shot("plain", hour: 10, aesthetics: 0.4),
            shot("liked", hour: 13, aesthetics: 0.4, isFavorite: true),
        ])
        #expect(picks.map(\.id) == ["liked", "plain"])
        #expect(picks[0].reason.contains("favourite"))
    }

    @Test func peopleHelpAndCrowdsHurt() {
        let picks = PhotoRanking.suggest([
            shot("alone", hour: 10, aesthetics: 0.4),
            shot("two", hour: 11, aesthetics: 0.4, faceCount: 2),
            shot("mob", hour: 12, aesthetics: 0.4, faceCount: 12),
        ])
        #expect(picks.map(\.id) == ["two", "alone", "mob"])
        #expect(picks[0].reason.contains("People from the day"))
    }

    @Test func varietySpreadsPicksAcrossStops() {
        let picks = PhotoRanking.suggest([
            shot("a1", seconds: 0, coordinate: stopA, aesthetics: 0.6),
            shot("a2", seconds: 60, coordinate: stopA, aesthetics: 0.5),
            shot("b1", seconds: 120, coordinate: stopB, aesthetics: 0.45),
        ], visits: [stopA, stopB])
        // The second photo from A has to beat 60% of itself, so B's goes first.
        #expect(picks.map(\.id) == ["a1", "b1", "a2"])
        #expect(abs(picks[2].score - 0.75 * 0.6) < 0.001)
    }

    @Test func aSoloStopSaysSo() {
        let picks = PhotoRanking.suggest([
            shot("a1", seconds: 0, coordinate: stopA, aesthetics: 0.6),
            shot("b1", seconds: 60, coordinate: stopB, aesthetics: 0.5),
        ], visits: [stopA, stopB])
        #expect(picks[1].reason.contains("Only photo from this stop"))
    }

    @Test func withoutVisitsPhotosGroupByHour() {
        let picks = PhotoRanking.suggest([
            shot("h1a", seconds: 0, hour: 10, aesthetics: 0.5),
            shot("h2", seconds: 0, hour: 13, aesthetics: 0.5),
            shot("h1b", seconds: 60, hour: 10, aesthetics: 0.5),
        ])
        #expect(picks.count == 3)
        // The two hours tie; the second photo of the first hour pays the variety penalty.
        #expect(picks[0].id == "h1a")
        #expect(picks[1].id == "h2")
        #expect(picks[2].id == "h1b")
        #expect(abs(picks[0].score - picks[1].score) < 0.001)
        #expect(picks[2].score < picks[1].score)
    }

    @Test func limitIsRespected() {
        let day = (0..<20).map { shot("p\($0)", hour: $0 % 24, aesthetics: Double($0) / 20) }
        #expect(PhotoRanking.suggest(day, limit: 5).count == 5)
        #expect(PhotoRanking.suggest(day).count == 8)
        #expect(PhotoRanking.suggest(day, limit: 0).isEmpty)
    }

    @Test func reasonsStayShort() {
        let picks = PhotoRanking.suggest([
            shot("busy", seconds: 0, aesthetics: 1, isFavorite: true, faceCount: 2, distanceToPrevious: nil),
            shot("busy2", seconds: 2, aesthetics: 0.5, distanceToPrevious: 0.1),
        ])
        #expect(picks.count == 1)
        #expect(picks[0].reason.split(separator: ";").count <= 2)
    }

    @Test func emptyInputGivesEmptyOutput() {
        #expect(PhotoRanking.suggest([]).isEmpty)
        #expect(PhotoRanking.suggest([shot("s", isScreenshot: true)]).isEmpty)
    }

    @Test func sameInputRanksTheSameTwice() {
        let day = [
            shot("x1", seconds: 0, coordinate: stopA, aesthetics: 0.6, isFavorite: true),
            shot("x2", seconds: 3, coordinate: stopA, aesthetics: 0.6, distanceToPrevious: 0.1),
            shot("y1", seconds: 40, coordinate: stopB, aesthetics: 0.62, faceCount: 3),
            shot("z1", seconds: 80, aesthetics: -0.2),
        ]
        let visits = [stopA, stopB]
        #expect(PhotoRanking.suggest(day, visits: visits) == PhotoRanking.suggest(day, visits: visits))
        #expect(PhotoRanking.suggest(day.reversed(), visits: visits) == PhotoRanking.suggest(day, visits: visits))
    }
}
