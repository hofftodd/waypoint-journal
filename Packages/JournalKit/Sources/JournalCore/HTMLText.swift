import Foundation

/// Pages reduced to the text the extract step reads. HTML arrives from anywhere, so this is
/// forgiving rather than strict: no DOM and no CSS, just the parts that are never prose
/// dropped and the block structure kept as line breaks.
public enum HTMLText {
    /// Elements whose contents is never the text we want.
    private static let dropped = ["script", "style", "nav", "header", "footer", "noscript"]

    /// One page: its `<title>` and its text.
    public static func document(html: String, url: URL) -> SourceDocument {
        SourceDocument(url: url, title: title(in: html) ?? url.host ?? "", text: plainText(html))
    }

    /// Blocks become line breaks, table cells " | ", other tags disappear, entities are
    /// decoded, runs of spaces collapse and blank lines reduce to one.
    static func plainText(_ html: String) -> String {
        var text = replace("<!--.*?-->", in: html, newlines: true)
        for name in dropped {
            text = replace("<\(name)\\b[^>]*>.*?</\\s*\(name)\\s*>", in: text, newlines: true)
        }
        text = replace("<(td|th)\\b[^>]*>", in: text, with: " | ")
        text = replace("</\\s*(td|th)\\s*>", in: text, with: " ")
        text = replace("</?\\s*(p|div|li|tr|br|h[1-6]|table|section|article)\\b[^>]*>", in: text, with: "\n")
        text = replace("<[^>]+>", in: text)
        return tidy(decodeEntities(text))
    }

    /// The `<title>` element with its own markup and entities resolved, nil when absent.
    private static func title(in html: String) -> String? {
        guard let raw = capture("<title\\b[^>]*>(.*?)</\\s*title\\s*>", in: html, newlines: true) else { return nil }
        let text = tidy(decodeEntities(replace("<[^>]+>", in: raw)))
        return text.isEmpty ? nil : text
    }

    // MARK: - Entities

    /// `&amp; &lt; &gt; &quot; &#39; &nbsp;` and numeric `&#NNN;` / `&#xHH;`, in one pass so
    /// the `&amp;lt;` a page shows as literal text becomes `&lt;` and not a tag.
    private static func decodeEntities(_ text: String) -> String {
        let names = ["amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": " "]
        let ns = text as NSString
        guard let regex = regex("&#x([0-9a-fA-F]{1,6});?|&#([0-9]{1,7});?|&([A-Za-z][A-Za-z0-9]{0,9});?") else {
            return text
        }

        var out = "", cursor = 0
        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            out += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            out += entity(match, in: ns, names: names)
            cursor = NSMaxRange(match.range)
        }
        return out + ns.substring(from: cursor)
    }

    /// A decoded entity, or the text as it came when we can't decode it.
    private static func entity(_ match: NSTextCheckingResult, in ns: NSString,
                               names: [String: String]) -> String {
        func group(_ index: Int) -> String? {
            let range = match.range(at: index)
            return range.location == NSNotFound ? nil : ns.substring(with: range)
        }
        if let hex = group(1), let value = Int(hex, radix: 16), let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        if let decimal = group(2), let value = Int(decimal), let scalar = Unicode.Scalar(value) {
            return String(Character(scalar))
        }
        if let name = group(3), let mapped = names[name.lowercased()] { return mapped }
        return ns.substring(with: match.range)
    }

    // MARK: - Whitespace

    /// Lines trimmed, runs of spaces inside a line collapsed, blank lines reduced to one.
    private static func tidy(_ text: String) -> String {
        var lines: [String] = []
        for line in text.components(separatedBy: "\n").map(collapseSpaces) {
            if line.isEmpty, lines.last?.isEmpty != false { continue }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return lines.joined(separator: "\n")
    }

    /// One line with its horizontal whitespace squeezed to single spaces (no leading, no trailing).
    private static func collapseSpaces(_ line: String) -> String {
        var out = "", pendingSpace = false
        for character in line {
            switch character {
            case " ", "\t", "\u{00A0}": pendingSpace = !out.isEmpty   // leading spaces simply drop
            default:
                if pendingSpace { out.append(" ") }
                out.append(character)
                pendingSpace = false
            }
        }
        return out
    }

    // MARK: - Regular expressions

    /// Every match replaced. The patterns are constants, so a compile failure is a bug in
    /// this file rather than something the page can cause; the text is returned unchanged.
    private static func replace(_ pattern: String, in text: String, with template: String = "",
                                newlines: Bool = false) -> String {
        guard let regex = regex(pattern, newlines: newlines) else { return text }
        let ns = text as NSString
        return regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: ns.length),
                                              withTemplate: template)
    }

    /// The first capture group of the first match, nil when there is none.
    private static func capture(_ pattern: String, in text: String, newlines: Bool = false) -> String? {
        guard let regex = regex(pattern, newlines: newlines) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
              match.numberOfRanges > 1 else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    /// Tags are matched without regard to case, as HTML is written any way authors like.
    private static func regex(_ pattern: String, newlines: Bool = false) -> NSRegularExpression? {
        var options: NSRegularExpression.Options = .caseInsensitive
        if newlines { options.insert(.dotMatchesLineSeparators) }
        return try? NSRegularExpression(pattern: pattern, options: options)
    }
}
