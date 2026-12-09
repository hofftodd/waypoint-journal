import SwiftUI
import SwiftData
import JournalCore
import JournalStore
import JournalPlatform

/// What the app wants to ask (docs/plan.md, Which days get an entry → Asking), at the top of
/// the sidebar: days it isn't sure were a day out, activities it guessed, and nights it
/// couldn't name. Each is one tap to answer.
struct NeedsYouView: View {
    @Environment(\.modelContext) private var context
    @Environment(AppModel.self) private var model
    @Query(sort: \JournalDay.date, order: .reverse) private var days: [JournalDay]
    @State private var askingAbout: DayCandidate?
    @State private var confirming: JournalDay?
    let select: (SidebarItem) -> Void

    static func needsNight(_ day: JournalDay) -> Bool {
        guard let stay = day.overnight else { return false }
        return stay.needsUser || stay.needsConfirmation
    }

    /// Recent days whose activity the app chose, wasn't sure of, and the user hasn't confirmed.
    static func needsActivity(_ day: JournalDay) -> Bool {
        day.needsActivityConfirmation && day.date >= Date.now.addingTimeInterval(-14 * 86_400)
    }

    var body: some View {
        let candidates = DayQuestions.shared.candidates
        let activities = days.filter(Self.needsActivity)
        let nights = days.filter(Self.needsNight)
        let count = candidates.count + activities.count + nights.count
        if count > 0 {
            Section {
                ForEach(candidates) { candidate in
                    Button { askingAbout = candidate } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(candidate.date.formatted(.dateTime.weekday().month().day())): a day out?")
                                Text(candidate.sentence).font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: { Image(systemName: "questionmark.circle") }
                    }
                }
                ForEach(activities) { day in
                    Button { confirming = day } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ActivityQuestion.question(day))
                                if let detail = ActivityQuestion.detail(day) {
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } icon: { Image(systemName: day.activity.symbol) }
                    }
                }
                ForEach(nights) { day in
                    Button { select(.day(day.id)) } label: {
                        Label("\(day.date.formatted(.dateTime.month().day())): \(day.overnight?.needsConfirmation == true ? "is this where you stayed?" : "where did you stay?")",
                              systemImage: "tent")
                    }
                }
            } header: {
                Label("Needs you · \(count)", systemImage: "exclamationmark.circle")
            }
            .confirmationDialog(askingAbout.map { "\($0.date.formatted(date: .complete, time: .omitted))" } ?? "",
                                isPresented: Binding { askingAbout != nil } set: { if !$0 { askingAbout = nil } },
                                titleVisibility: .visible, presenting: askingAbout) { candidate in
                Button("Add It to the Journal") {
                    let day = DayQuestions.shared.accept(candidate, in: context)
                    select(.day(day.id))
                    Task { await model.draft(day) }
                }
                Button("Not a Trip") { DayQuestions.shared.decline(candidate) }
                Button("Ask Me Later", role: .cancel) {}
            } message: { candidate in
                Text(candidate.sentence + " “Not a Trip” also stops asking about that place.")
            }
            .confirmationDialog(confirming.map { ActivityQuestion.question($0) } ?? "",
                                isPresented: Binding { confirming != nil } set: { if !$0 { confirming = nil } },
                                titleVisibility: .visible, presenting: confirming) { day in
                Button("Yes, \(day.activity.title)") {
                    model.enrichment.answerActivity(for: day)
                }
                // The app's next-best guesses, one tap each.
                ForEach(ActivityQuestion.alternatives(day)) { kind in
                    Button("No, \(kind.title)") {
                        day.chooseActivity(kind)
                        Task { await model.draft(day) }
                    }
                }
                // Right activity, wrong place: open the day to set where it was. Setting the
                // location runs the lookups and research again there.
                if ActivityQuestion.asksAboutPlace(day) {
                    Button("\(day.activity.title), Somewhere Else") {
                        // The summary and research go ahead now; a new location redoes them.
                        model.enrichment.answerActivity(for: day)
                        select(.day(day.id))
                    }
                }
                Button("Something Else…") { select(.day(day.id)) }
                Button("Ask Me Later", role: .cancel) {}
            } message: { day in
                Text(ActivityQuestion.detail(day) ?? day.activityReason ?? "")
            }
        }
    }
}

/// How the app asks about the activity it chose: "Did you go hiking yesterday?", then
/// "Was it on Deschutes River Trail? 8.1 km recorded." The wording is `ActivityPrompt`'s.
enum ActivityQuestion {
    /// `now` is when it's read: the morning notification is worded for 8 am.
    static func question(_ day: JournalDay, now: Date = .now) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = day.timeZone
        return ActivityPrompt.question(day.activity, on: day.date, now: now, calendar: calendar)
    }

    /// The place to confirm and what the app measured, for the line under the question;
    /// nil when it has nothing to show.
    static func detail(_ day: JournalDay) -> String? {
        var parts: [String] = []
        if let ask = ActivityPrompt.placeQuestion(trail: day.trailName, place: mainPlace(day)) { parts.append(ask) }
        if let track = day.trackSummary, track.distanceMetres >= 500 {
            parts.append(Measurement(value: track.distanceMetres, unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .road)) + " recorded.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func asksAboutPlace(_ day: JournalDay) -> Bool {
        ActivityPrompt.placeQuestion(trail: day.trailName, place: mainPlace(day)) != nil
    }

    static func mainPlace(_ day: JournalDay) -> String? {
        day.sortedVisits.max { ($0.duration ?? 0) < ($1.duration ?? 0) }?.name
    }

    /// Up to two other activities the app considered, best first.
    static func alternatives(_ day: JournalDay) -> [ActivityKind] {
        Array(day.activityGuesses.sorted { $0.confidence > $1.confidence }.map(\.kind)
            .filter { $0 != day.activity }.prefix(2))
    }
}
