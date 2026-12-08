import Foundation

/// Regression checks on what a research and writing run produced for a day: faults found
/// in model comparisons (docs/models.md) that the app has since fixed. `journal-eval
/// --check` runs them on live runs; the tests run them on fixtures, with no model.
public enum EvalChecks {
    /// A fault, worded for the report: "research: read no page about Grave Creek".
    public struct Failure: Hashable, Sendable, CustomStringConvertible {
        public var check: String
        public var detail: String
        public init(check: String, detail: String) { self.check = check; self.detail = detail }
        public var description: String { "\(check): \(detail)" }
    }

    /// Pages a day's research must read: at least `count` whose title contains `name`.
    /// Rafting the Rogue from Grave Creek once read only the creek and the ranger station.
    public struct PageRequirement: Codable, Hashable, Sendable {
        public var name: String
        public var count: Int
        public init(_ name: String, count: Int = 1) { self.name = name; self.count = count }
    }

    /// What a day's run must get right, beyond what every day must (quotes, no addresses).
    public struct Expectations: Codable, Hashable, Sendable {
        public var pages: [PageRequirement]
        /// Names the summary must use: the Rogue day once came back "on Grave Creek".
        public var summaryNames: [String]
        public init(pages: [PageRequirement] = [], summaryNames: [String] = []) {
            self.pages = pages; self.summaryNames = summaryNames
        }
    }

    /// A kept fact, as the report has it.
    public struct KeptFact: Codable, Hashable, Sendable {
        public var label: String
        public var value: String
        public var quote: String
        public var source: String
        public init(label: String, value: String, quote: String, source: String) {
            self.label = label; self.value = value; self.quote = quote; self.source = source
        }
    }

    /// What one model's run produced for one day, as far as the checks need it.
    public struct Run: Codable, Hashable, Sendable {
        /// Searches research made, and titles of the pages it read.
        public var queries: [String]
        public var pages: [String]
        /// Text of the pages the kept facts cite, by title.
        public var pageTexts: [String: String]
        public var facts: [KeptFact]
        /// The places line the writer was given (`DayFacts.places`).
        public var places: [String]
        /// Nil when the step didn't run.
        public var title: String?
        public var summary: String?
        public var prompts: [String]

        public init(queries: [String] = [], pages: [String] = [], pageTexts: [String: String] = [:], facts: [KeptFact] = [],
                    places: [String] = [], title: String? = nil, summary: String? = nil, prompts: [String] = []) {
            self.queries = queries; self.pages = pages; self.pageTexts = pageTexts; self.facts = facts
            self.places = places; self.title = title; self.summary = summary; self.prompts = prompts
        }
    }

    /// Every check that applies. `researched` and `wrote` say which steps ran: a run of
    /// only the writer isn't faulted for reading nothing.
    public static func check(_ run: Run, stops: [String], expecting: Expectations,
                             researched: Bool = true, wrote: Bool = true) -> [Failure] {
        var failures: [Failure] = []
        if researched {
            failures += pages(run.pages, meet: expecting.pages)
            failures += quotes(of: run.facts, pageTexts: run.pageTexts)
        }
        if wrote { failures += summary(run.summary, names: expecting.summaryNames) }
        let texts = run.queries + run.places + run.facts.map { "\($0.label): \($0.value)" }
            + [run.title, run.summary].compactMap { $0 } + run.prompts
        failures += noAddresses(in: texts, stops: stops)
        return failures
    }

    // MARK: Research

    public static func pages(_ read: [String], meet requirements: [PageRequirement]) -> [Failure] {
        requirements.compactMap { requirement in
            let found = read.filter { $0.localizedCaseInsensitiveContains(requirement.name) }.count
            guard found < requirement.count else { return nil }
            let wanted = requirement.count == 1 ? "a page" : "\(requirement.count) pages"
            return Failure(check: "research", detail: "expected \(wanted) about \(requirement.name), found \(found == 0 ? "none" : "\(found)")"
                           + (read.isEmpty ? "" : " (read: \(read.joined(separator: "; ")))"))
        }
    }

    /// Kept facts whose quote isn't on the page they cite. `pageTexts` is keyed by page
    /// title; a fact whose page wasn't fetched can't be checked and fails too.
    public static func quotes(of facts: [KeptFact], pageTexts: [String: String]) -> [Failure] {
        facts.compactMap { fact in
            guard let text = pageTexts[fact.source] else {
                return Failure(check: "quote", detail: "\(fact.label): its page \"\(fact.source)\" wasn't read")
            }
            let quote = fact.quote.trimmingCharacters(in: .whitespacesAndNewlines)
            guard quote.count < 8 || !FactVerifier.normalize(text).contains(FactVerifier.normalize(quote)) else { return nil }
            return Failure(check: "quote", detail: "\(fact.label): \"\(quote)\" isn't on \"\(fact.source)\"")
        }
    }

    // MARK: Writing

    public static func summary(_ summary: String?, names: [String]) -> [Failure] {
        guard let summary else { return names.isEmpty ? [] : [Failure(check: "summary", detail: "none was written")] }
        return names.filter { !summary.localizedCaseInsensitiveContains($0) }
            .map { Failure(check: "summary", detail: "doesn't name \($0)") }
    }

    // MARK: Addresses

    /// Postcodes and street addresses in `text`: the day's stops that are only an address
    /// (`PlaceNames.isAddress`) wherever they appear, and anything shaped like a street
    /// address ("61065 Minaret Cir") or a postcode after a state ("OR 97760", "97760-1234").
    /// A bare five-digit number in prose is only caught when it was a stop's name: on its
    /// own it's as likely a flow or an elevation.
    public static func addresses(in text: String, stops: [String] = []) -> [String] {
        var found: [String] = []
        func add(_ s: String) {
            if !found.contains(where: { $0.caseInsensitiveCompare(s) == .orderedSame }) { found.append(s) }
        }
        for stop in stops where PlaceNames.isAddress(stop) && contains(text, word: stop) { add(stop) }

        // House number and street: up to five words from a number, all capitalized after it
        // and ending in a street word ("8 km along the trail" is prose, not an address).
        let words = text.split(whereSeparator: { $0.isWhitespace })
        for (i, word) in words.enumerated() where word.first?.isNumber == true {
            for length in stride(from: min(5, words.count - i), through: 2, by: -1) {
                guard words[(i + 1)..<(i + length)].allSatisfy({ $0.first?.isUppercase == true }) else { continue }
                var candidate = words[i..<(i + length)].joined(separator: " ")
                candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)\"'"))
                if PlaceNames.isAddress(candidate), let last = candidate.split(separator: " ").last,
                   PlaceNames.streetWords.contains(last.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))) {
                    add(candidate)
                    break
                }
            }
        }
        // "97760-1234" anywhere; "OR 97760" or "Oregon 97760".
        let patterns = [#"\b\d{5}-\d{4}\b"#, #"\b(?:[A-Z]{2}|Oregon|Washington|Idaho|California|Montana|Colorado),? \d{5}\b"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let range = Range(match.range, in: text) { add(String(text[range])) }
            }
        }
        return found
    }

    /// Failures for each address in any of the report's texts: title, summary, prompts,
    /// places line, facts.
    public static func noAddresses(in texts: [String], stops: [String]) -> [Failure] {
        var seen = Set<String>()
        return texts.flatMap { addresses(in: $0, stops: stops) }
            .filter { seen.insert($0.lowercased()).inserted }
            .map { Failure(check: "address", detail: "\"\($0)\" appears in the report") }
    }

    /// `word` in `text` as a whole word or phrase, case ignored: "9810" not inside "19810".
    static func contains(_ text: String, word: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: word)
        return text.range(of: #"(?<![\p{L}\p{N}])"# + escaped + #"(?![\p{L}\p{N}])"#,
                          options: [.regularExpression, .caseInsensitive]) != nil
    }
}
