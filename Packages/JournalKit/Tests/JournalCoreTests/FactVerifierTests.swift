import Foundation
import Testing
@testable import JournalCore

struct FactVerifierTests {
    let page = SourceDocument(url: URL(string: "https://example.org/kiritimati")!, title: "Kiritimati fishing",
                              text: "The lagoon flats hold bonefish year round.\nWater temperature at the flats was 28°C on 20 November 2026 — warm.")
    let day = DateInterval(start: ISO8601DateFormatter().date(from: "2026-11-20T00:00:00Z")!, duration: 86400)
    let utc = TimeZone(identifier: "UTC")!

    func fact(_ quote: String, number: Double? = nil, unit: UnitKind? = nil, scope: FactScope = .place, date: String? = nil) -> CandidateFact {
        CandidateFact(label: "Water temperature", value: "28°C", number: number, unit: unit, scope: scope, quote: quote,
                      appliesTo: date.flatMap { ISO8601DateFormatter().date(from: $0) })
    }

    @Test func keepsQuoteFoundWithDifferentSpacingAndDashes() throws {
        let r = FactVerifier.verify(fact("water  temperature at the flats was 28°C on 20 November 2026 - warm", number: 28, unit: .temperature,
                                         scope: .day, date: "2026-11-20T09:00:00Z"), page: page, day: day, timeZone: utc)
        let kept = try r.get()
        #expect(kept.sourceTitle == "Kiritimati fishing")
    }

    @Test func dropsInventedQuote() {
        #expect(FactVerifier.verify(fact("Water temperature was 31°C all week"), page: page, day: day) == .failure(.quoteNotOnPage))
    }

    @Test func dropsImplausibleNumber() {
        #expect(FactVerifier.verify(fact("The lagoon flats hold bonefish year round.", number: 280, unit: .temperature), page: page, day: day)
                == .failure(.implausibleNumber))
    }

    @Test func dropsDayFactForAnotherDate() {
        #expect(FactVerifier.verify(fact("Water temperature at the flats was 28°C", scope: .day, date: "2026-11-25T09:00:00Z"),
                                    page: page, day: day, timeZone: utc) == .failure(.wrongDate))
    }

    @Test func dropsTooShortQuote() {
        #expect(FactVerifier.verify(fact("28°C"), page: page, day: day) == .failure(.empty))
    }
}
