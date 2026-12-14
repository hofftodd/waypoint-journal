import SwiftUI
import JournalCore
import JournalStore

/// Distraction-free writing in Markdown (docs/plan.md, Writing). The editor owns the
/// screen; a bar of formatting buttons inserts the marks; Preview shows it as it will read.
/// The day's facts, pins and prompts sit in a side panel to insert from.
struct WriteView: View {
    @Bindable var day: JournalDay
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var selection: TextSelection?
    @State private var previewing = false
    @State private var showingFacts = false
    @State private var saveTask: Task<Void, Never>?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// On a phone the day panel is a sheet; beside the editor it would leave no room to write.
    private var panelBesideEditor: Bool { sizeClass == .regular }
    #else
    private let panelBesideEditor = true
    #endif

    var body: some View {
        // A plain layout on purpose: a NavigationStack with an inspector inside a sheet drew
        // an empty editor on macOS.
        VStack(spacing: 0) {
            header
            Divider()
            HStack(spacing: 0) {
                if previewing {
                    ScrollView {
                        MarkdownText(text.isEmpty ? "_Nothing written yet._" : text)
                            .font(.body)
                            .padding()
                            .frame(maxWidth: 720)
                            .frame(maxWidth: .infinity)
                    }
                } else {
                    VStack(spacing: 0) {
                        formatBar
                        editor
                    }
                }
                if showingFacts && panelBesideEditor {
                    Divider()
                    DayFactsPanel(day: day) { insert($0) }
                        .frame(width: 300)
                }
            }
        }
        .background(.background)
        .sheet(isPresented: Binding { showingFacts && !panelBesideEditor } set: { showingFacts = $0 }) {
            NavigationStack {
                DayFactsPanel(day: day) { insert($0); showingFacts = false }
                    .navigationTitle("The day")
                    .toolbar { Button("Close") { showingFacts = false } }
            }
            .presentationDetents([.medium, .large])
        }
        .onAppear { text = day.entryMarkdown }
        .onDisappear { save() }
    }

    private var header: some View {
        HStack {
            Text(day.date.formatted(.dateTime.weekday(.wide).month().day()))
                .font(.headline)
            Spacer()
            Picker("Mode", selection: $previewing) {
                Text("Write").tag(false)
                Text("Preview").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Button(showingFacts ? "Hide day" : "Day", systemImage: "sidebar.right") {
                withAnimation { showingFacts.toggle() }
            }
            Button("Done") { save(); dismiss() }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)   // plain Return must stay a new line
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    private var formatBar: some View {
        HStack(spacing: 4) {
            Button("Bold", systemImage: "bold") { wrap("**") }.keyboardShortcut("b")
            Button("Italic", systemImage: "italic") { wrap("*") }.keyboardShortcut("i")
            Button("Heading", systemImage: "number") { toggleLinePrefix("## ") }
            Button("List", systemImage: "list.bullet") { toggleLinePrefix("- ") }
            Button("Quote", systemImage: "text.quote") { toggleLinePrefix("> ") }
            Spacer()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .font(.body)
        .padding(.horizontal)
        .padding(.vertical, 6)
    }

    private var editor: some View {
        TextEditor(text: $text, selection: $selection)
            .font(.body)
            .fontDesign(.monospaced)
            .lineSpacing(5)
            .scrollContentBackground(.hidden)
            .padding(.horizontal)
            .frame(maxWidth: 720, maxHeight: .infinity)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text(day.writingPrompts.first ?? "How was today?")
                        .font(.body).fontDesign(.serif)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 22).padding(.top, 8)
                        .allowsHitTesting(false)
                }
            }
            .onChange(of: text) { scheduleSave() }
    }

    // MARK: - Editing at the selection

    /// The selection as character offsets (end of text when there is none).
    private var selectedOffsets: Range<Int> {
        if case .selection(let range)? = selection?.indices,
           range.lowerBound >= text.startIndex, range.upperBound <= text.endIndex {
            return text.distance(from: text.startIndex, to: range.lowerBound)
                ..< text.distance(from: text.startIndex, to: range.upperBound)
        }
        return text.count ..< text.count
    }

    private func index(_ offset: Int) -> String.Index { text.index(text.startIndex, offsetBy: offset) }

    private func select(_ offsets: Range<Int>) {
        selection = offsets.isEmpty ? TextSelection(insertionPoint: index(offsets.lowerBound))
                                    : TextSelection(range: index(offsets.lowerBound) ..< index(offsets.upperBound))
    }

    /// `**word**` around the selection, or an empty pair with the cursor inside.
    private func wrap(_ mark: String) {
        let r = selectedOffsets
        let inner = String(text[index(r.lowerBound) ..< index(r.upperBound)])
        text.replaceSubrange(index(r.lowerBound) ..< index(r.upperBound), with: mark + inner + mark)
        select(r.lowerBound + mark.count ..< r.upperBound + mark.count)
    }

    /// Adds `prefix` at the start of the selected line, or removes it when it is there.
    private func toggleLinePrefix(_ prefix: String) {
        let r = selectedOffsets
        let lineStart = text[..<index(r.lowerBound)].lastIndex(of: "\n").map { text.index(after: $0) } ?? text.startIndex
        let startOffset = text.distance(from: text.startIndex, to: lineStart)
        if text[lineStart...].hasPrefix(prefix) {
            text.removeSubrange(lineStart ..< text.index(lineStart, offsetBy: prefix.count))
            let shift = { (o: Int) in max(startOffset, o - prefix.count) }
            select(shift(r.lowerBound) ..< shift(r.upperBound))
        } else {
            text.insert(contentsOf: prefix, at: lineStart)
            select(r.lowerBound + prefix.count ..< r.upperBound + prefix.count)
        }
    }

    /// Replaces the selection with `snippet` and puts the cursor after it.
    private func insert(_ snippet: String) {
        let r = selectedOffsets
        text.replaceSubrange(index(r.lowerBound) ..< index(r.upperBound), with: snippet)
        select(r.lowerBound + snippet.count ..< r.lowerBound + snippet.count)
    }

    /// Autosave 1 s after the last change.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            save()
        }
    }

    private func save() {
        if day.entryMarkdown != text { day.entryMarkdown = text }
    }
}

/// The day at a glance while writing; tapping a row inserts it at the cursor.
private struct DayFactsPanel: View {
    let day: JournalDay
    let insert: (String) -> Void

    var body: some View {
        List {
            if !day.writingPrompts.isEmpty {
                Section("Prompts") {
                    ForEach(day.writingPrompts, id: \.self) { prompt in
                        Button(prompt) { insert(prompt + "\n") }
                    }
                }
            }
            if !day.summary.isEmpty {
                Section("Summary") {
                    Text(day.summary).font(.callout)
                    Button("Insert summary", systemImage: "text.insert") { insert(day.summary + "\n\n") }
                }
            }
            if !day.activityVisits.isEmpty {
                Section("Places") {
                    ForEach(day.activityVisits) { visit in
                        Button(visit.displayName) { insert(visit.displayName) }
                    }
                }
            }
            let facts = day.discoveredFacts.filter { $0.status != .dismissed }
            if !facts.isEmpty {
                Section("Facts") {
                    ForEach(facts) { fact in
                        Button { insert("\(fact.label): \(fact.value)") } label: {
                            LabeledContent(fact.label, value: fact.value)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }
}
