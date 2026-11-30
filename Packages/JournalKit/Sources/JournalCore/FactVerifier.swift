import Foundation

/// Step 6 of discovery (docs/plan.md): keep a model's fact only if its quote is on the page,
/// its number is plausible for its unit, and a day fact refers to the day. A quote on the
/// page shows the page says it, not that it's true; the UI always links the source.
public enum FactVerifier {
    public enum Rejection: Error, Equatable, Sendable { case quoteNotOnPage, implausibleNumber, wrongDate, empty }

    public static func verify(_ candidate: CandidateFact, page: SourceDocument, day: DateInterval, timeZone: TimeZone = .current)
        -> Result<DiscoveredFact, Rejection> {
        let quote = candidate.quote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.label.isEmpty, !candidate.value.isEmpty, quote.count >= 8 else { return .failure(.empty) }
        guard normalize(page.text).contains(normalize(quote)) else { return .failure(.quoteNotOnPage) }
        if let n = candidate.number, let unit = candidate.unit, !plausible(n, unit) { return .failure(.implausibleNumber) }
        if candidate.scope == .day, let date = candidate.appliesTo {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = timeZone
            let d = calendar.startOfDay(for: date), start = calendar.startOfDay(for: day.start)
            guard d == start else { return .failure(.wrongDate) }
        }
        return .success(DiscoveredFact(label: candidate.label, value: candidate.value, number: candidate.number,
                                       unit: candidate.unit, scope: candidate.scope, fieldID: candidate.fieldID,
                                       sourceURL: page.url, sourceTitle: page.title, quote: quote))
    }

    /// A camp listing's quote must be on its page too.
    public static func verify(_ listing: CampListing, page: SourceDocument) -> Bool {
        listing.quote.count >= 4 && normalize(page.text).contains(normalize(listing.quote)) && !listing.name.isEmpty
    }

    /// Lowercased, curly quotes and dashes folded, whitespace collapsed.
    static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        for (a, b) in [("\u{2018}", "'"), ("\u{2019}", "'"), ("\u{201C}", "\""), ("\u{201D}", "\""),
                       ("\u{2013}", "-"), ("\u{2014}", "-"), ("\u{00A0}", " ")] {
            t = t.replacingOccurrences(of: a, with: b)
        }
        return t.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    static func plausible(_ n: Double, _ unit: UnitKind) -> Bool {
        guard n.isFinite else { return false }
        return switch unit {
        case .temperature: (-60...60).contains(n)
        case .flow: (0...300_000).contains(n)
        case .stage: (-5...50).contains(n)
        case .snowDepth: (0...3000).contains(n)
        case .distance: (0...50_000_000).contains(n)
        case .elevation: (-500...9000).contains(n)
        case .duration: (0...30 * 86400).contains(n)
        case .length: (0...1000).contains(n)
        case .mass: (0...2000).contains(n)
        case .speed: (0...150).contains(n)
        case .none: true
        }
    }
}
