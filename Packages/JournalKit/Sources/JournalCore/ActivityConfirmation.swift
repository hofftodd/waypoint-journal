import Foundation

/// When the app asks the user about the activity it chose for a day (docs/plan.md,
/// Confirming the activity). Only a doubtful choice is asked about: an ordinary day at home
/// never is, and a day whose evidence is plain (a watch workout, a ski area and its laps) is
/// taken as chosen. While a question is open, the day's summary and research wait for the
/// answer, so they aren't written about the wrong activity and then written again.
public enum ActivityConfirmation {
    /// The chosen activity's share of the rule scores (`ActivityGuess.confidence`) at or
    /// above which the app doesn't ask. A watch workout alone, or a trailhead stop with a
    /// long walk, clears it; a long walk on its own, or a choice the rules didn't favour,
    /// doesn't.
    public static let sureShare = 0.7

    /// How long after a day ends its summary and research wait for an answer before going
    /// ahead with the app's choice, so a question nobody answers doesn't leave a day blank.
    public static let waitForAnswer: TimeInterval = 3 * 86_400

    /// Whether the evidence is plain enough to take `chosen` without asking.
    /// A home day is asked about only when the rules point clearly somewhere else.
    public static func isSure(of chosen: ActivityKind, guesses: [ActivityGuess]) -> Bool {
        if chosen == .home {
            guard let top = guesses.max(by: { $0.confidence < $1.confidence }) else { return true }
            return top.kind == .home || top.confidence < sureShare
        }
        guard let share = guesses.first(where: { $0.kind == chosen })?.confidence else { return false }
        return share >= sureShare
    }

    /// Whether a day with an open question should still hold its summary and research.
    public static func holdsWriting(dayEnd: Date, now: Date) -> Bool {
        now < dayEnd.addingTimeInterval(waitForAnswer)
    }
}

/// How the question reads: "Did you go hiking yesterday?" then "Was it on Deschutes River
/// Trail?" (docs/plan.md, Confirming the activity).
public enum ActivityPrompt {
    /// "did you go hiking", for the start of a question.
    public static func verbPhrase(_ kind: ActivityKind) -> String {
        switch kind {
        case .hiking: "did you go hiking"
        case .fishing: "did you go fishing"
        case .skiing: "did you go skiing"
        case .backcountrySkiing: "did you go ski touring"
        case .biking: "did you go for a ride"
        case .rafting: "were you on the river"
        case .camping: "did you go camping"
        case .roadTrip: "was this a road trip"
        case .travel: "were you travelling"
        case .home: "was this a day at home"
        }
    }

    /// "today", "yesterday", "on Thursday" within the week, otherwise "on Thu, Dec 4".
    /// `calendar` carries the day's time zone.
    public static func when(_ day: Date, now: Date, calendar: Calendar) -> String {
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: day), to: calendar.startOfDay(for: now)).day ?? 0
        switch days {
        case 0: return "today"
        case 1: return "yesterday"
        case 2...6:
            var style = Date.FormatStyle.dateTime.weekday(.wide)
            style.timeZone = calendar.timeZone
            return "on " + day.formatted(style)
        default:
            var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            style.timeZone = calendar.timeZone
            return "on " + day.formatted(style)
        }
    }

    /// "Did you go hiking yesterday?"
    public static func question(_ kind: ActivityKind, on day: Date, now: Date, calendar: Calendar) -> String {
        let phrase = verbPhrase(kind)
        return phrase.prefix(1).uppercased() + phrase.dropFirst() + " " + when(day, now: now, calendar: calendar) + "?"
    }

    /// "Was it on Deschutes River Trail?" for a trail the track followed, or "Was it at Smith
    /// Rock?" for the day's main stop. When the trail field only holds the main stop (no
    /// mapped trail matched yet), it's asked about as a place. Nil when there's neither.
    public static func placeQuestion(trail: String?, place: String?) -> String? {
        let trail = trail?.trimmingCharacters(in: .whitespacesAndNewlines)
        let place = place?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let trail, !trail.isEmpty, trail != place { return "Was it on \(trail)?" }
        if let place, !place.isEmpty { return "Was it at \(place)?" }
        return nil
    }
}
