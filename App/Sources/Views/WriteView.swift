import SwiftUI
import JournalCore
import JournalStore

/// Distraction-free writing (docs/plan.md, Writing). The editor owns the screen; the day's
/// facts, pins and prompts sit in an inspector the user can open to insert from.
struct WriteView: View {
    @Bindable var day: JournalDay
    @Environment(\.dismiss) private var dismiss
    @State private var text = AttributedString()
    @State private var selection = AttributedTextSelection()
    @State private var showingFacts = false
    @State private var saveTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            TextEditor(text: $text, selection: $selection)
                .font(.body)
                .fontDesign(.serif)
                .lineSpacing(6)
                .scrollContentBackground(.hidden)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
                .overlay(alignment: .topLeading) {
                    if text.characters.isEmpty {
                        Text(day.writingPrompts.first ?? "How was today?")
                            .font(.body).fontDesign(.serif)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 22).padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                }
                .onChange(of: text) { scheduleSave() }
                .inspector(isPresented: $showingFacts) {
                    DayFactsPanel(day: day) { insert($0) }
                        .inspectorColumnWidth(min: 260, ideal: 320)
                }
                .navigationTitle(day.date.formatted(.dateTime.weekday(.wide).month().day()))
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { save(); dismiss() }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("Day", systemImage: "sidebar.right") { showingFacts.toggle() }
                    }
                }
        }
        .onAppear { text = day.entry }
        .onDisappear { save() }
    }

    private func insert(_ snippet: String) {
        var addition = AttributedString(snippet)
        addition.inlinePresentationIntent = nil
        text.replaceSelection(&selection, withCharacters: addition.characters)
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
        if day.entry != text { day.entry = text }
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
            if !day.sortedVisits.isEmpty {
                Section("Places") {
                    ForEach(day.sortedVisits) { visit in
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
