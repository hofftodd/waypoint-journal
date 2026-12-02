import Foundation

/// The journal's writing is Markdown (docs/plan.md, Writing). Foundation parses inline
/// Markdown (bold, italic, links, code) but SwiftUI's `Text` draws no block structure, so
/// blocks are split here and each block's text is rendered inline by the app.
public enum MarkdownBlock: Hashable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    /// `ordered` items carry their number; bullets carry nil.
    case listItem(number: Int?, depth: Int, text: String)
    case quote(String)
    case rule
}

public enum Markdown {
    /// Blocks in order. Consecutive plain lines join into one paragraph (a single newline is
    /// a soft break, as in Markdown); a blank line ends it.
    public static func blocks(_ source: String) -> [MarkdownBlock] {
        var blocks: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))); paragraph = [] }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))); quote = [] }
        }

        for raw in source.components(separatedBy: .newlines) {
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }

            if let level = headingLevel(line) {
                flush()
                blocks.append(.heading(level: level, text: String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)))
            } else if isRule(line) {
                flush(); blocks.append(.rule)
            } else if line.hasPrefix(">") {
                if !paragraph.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if let item = listItem(line) {
                flush()
                blocks.append(.listItem(number: item.number, depth: indent / 2, text: item.text))
            } else {
                if !quote.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    /// `#` to `######` followed by a space.
    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    /// `---`, `***` or `___`, three or more, spaces allowed.
    private static func isRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " }
        guard compact.count >= 3, let first = compact.first, "-*_".contains(first) else { return false }
        return compact.allSatisfy { $0 == first }
    }

    /// `- item`, `* item`, `+ item`, `1. item` or `1) item`.
    private static func listItem(_ line: String) -> (number: Int?, text: String)? {
        if let first = line.first, "-*+".contains(first), line.dropFirst().first == " " {
            return (nil, String(line.dropFirst(2)))
        }
        let digits = line.prefix(while: \.isNumber)
        guard !digits.isEmpty, digits.count <= 9, let number = Int(digits) else { return nil }
        let rest = line.dropFirst(digits.count)
        guard let mark = rest.first, mark == "." || mark == ")", rest.dropFirst().first == " " else { return nil }
        return (number, String(rest.dropFirst(2)))
    }

    /// The text without Markdown marks, for search, summaries and the activity guess.
    public static func plainText(_ source: String) -> String {
        blocks(source).compactMap { block -> String? in
            switch block {
            case .heading(_, let text), .paragraph(let text), .quote(let text), .listItem(_, _, let text):
                return inlinePlain(text)
            case .rule: return nil
            }
        }.joined(separator: "\n")
    }

    /// One line's text without inline marks (emphasis, code, links).
    static func inlinePlain(_ text: String) -> String {
        #if canImport(Darwin)
        let inline = try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        return inline.map { String($0.characters) } ?? text
        #else
        // Linux Foundation has no Markdown parser; this covers what the editor writes, so the
        // package's tests run in the ai-delegate Linux sandbox.
        var s = text.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for mark in ["**", "__", "~~", "`", "*", "_"] {
            s = s.replacingOccurrences(of: "(?<![\\w\\\\])" + NSRegularExpression.escapedPattern(for: mark) + "(\\S(?:.*?\\S)?)" + NSRegularExpression.escapedPattern(for: mark) + "(?!\\w)",
                                       with: "$1", options: .regularExpression)
        }
        return s
        #endif
    }
}
