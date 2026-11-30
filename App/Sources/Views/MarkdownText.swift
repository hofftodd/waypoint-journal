import SwiftUI
import JournalCore

/// Renders the journal's Markdown: blocks from `Markdown.blocks`, inline marks (bold,
/// italic, links, code) through Foundation. Serif body for reading; the caller sets size.
struct MarkdownText: View {
    let source: String
    var lineLimit: Int? = nil

    init(_ source: String, lineLimit: Int? = nil) {
        self.source = source
        self.lineLimit = lineLimit
    }

    var body: some View {
        let blocks = Markdown.blocks(source)
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array((lineLimit == nil ? blocks : Array(blocks.prefix(4))).enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .fontDesign(.serif)
        .lineLimit(lineLimit)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let text):
            Text(Self.inline(text))
                .font(level == 1 ? .title2.weight(.semibold) : level == 2 ? .title3.weight(.semibold) : .headline)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            Text(Self.inline(text)).lineSpacing(5)
        case .listItem(let number, let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(number.map { "\($0)." } ?? "•")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Text(Self.inline(text)).lineSpacing(5)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote(let text):
            Text(Self.inline(text))
                .italic()
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    Rectangle().fill(.tertiary).frame(width: 3)
                }
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    /// Inline Markdown; a single newline stays a line break, as written.
    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}
