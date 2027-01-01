import Foundation
import SwiftData
import JournalCore

/// How the day's activity was chosen. A `.user` choice is never replaced automatically.
public enum ActivitySource: String, Codable, Sendable { case ai, rules, user }

public enum DayStatus: String, Codable, Sendable { case draft, reviewed }

/// One journal entry. Synced through CloudKit, so every property is optional or defaulted
/// and every relationship is optional with an inverse (docs/plan.md, Storage).
@Model
public final class JournalDay {
    public var id: UUID = UUID()
    /// Local start of the day in `timeZoneID`.
    public var date: Date = Date.distantPast
    public var timeZoneID: String = TimeZone.current.identifier
    public var title: String = ""
    /// Rich text from builds before the entry became Markdown. No longer written; kept
    /// because removing a synced property would change the CloudKit schema.
    public var entryData: Data?
    /// The user's own writing, as Markdown (see `entryMarkdown`). The name predates the
    /// switch to Markdown; renaming it would change the CloudKit schema. Nothing automatic
    /// ever writes here.
    public var entryPlainText: String = ""
    /// Short summary written by the on-device model (or the template fallback). Separate
    /// from the entry; the user can insert it into the entry if they want it there.
    public var summary: String = ""
    public var titleIsUserEdited: Bool = false
    /// With Settings → Research → Ask first: the user tapped "Look up" for this day.
    public var discoveryApproved: Bool = false
    public var statusRaw: String = DayStatus.draft.rawValue
    public var activityRaw: String?
    public var activitySourceRaw: String?
    public var activityReason: String?
    public var activityGuessesData: Data?
    public var fieldsData: Data?
    /// Fields the research step proposed for this day, beyond the activity's catalog.
    public var extraFieldSpecsData: Data?
    public var discoveredFactsData: Data?
    /// Prompts for the write view, from the on-device model or templates.
    public var writingPromptsData: Data?
    public var conditionsData: Data?
    public var trackSummaryData: Data?
    /// Where the user slept after this day (docs/plan.md, Nights).
    public var overnightData: Data?
    /// Where the day mostly happened; used for lookups that need one point.
    public var latitude: Double?
    public var longitude: Double?
    public var createdAt: Date = Date.now
    public var updatedAt: Date = Date.now

    public var trip: Trip?
    /// Optional hero image for the day (docs/plan.md, Featured photos).
    public var featuredPhoto: JournalPhoto?
    @Relationship(deleteRule: .cascade, inverse: \PlaceVisit.day) public var visits: [PlaceVisit]? = []
    @Relationship(deleteRule: .cascade, inverse: \JournalPhoto.day) public var photos: [JournalPhoto]? = []

    public init(date: Date, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.date = calendar.startOfDay(for: date)
        self.timeZoneID = timeZone.identifier
    }

    // MARK: Typed accessors

    public var timeZone: TimeZone { TimeZone(identifier: timeZoneID) ?? .current }
    /// The day's date where it happened ("2026-11-29"): what makes two entries the same day.
    public var dayKey: String { DayKey.of(date, in: timeZone) }

    /// The whole local day, for lookups.
    public var interval: DateInterval {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let end = calendar.date(byAdding: .day, value: 1, to: date) ?? date.addingTimeInterval(86_400)
        return DateInterval(start: date, end: end)
    }

    public var status: DayStatus {
        get { DayStatus(rawValue: statusRaw) ?? .draft }
        set { statusRaw = newValue.rawValue; touch() }
    }

    /// The day's activity; `.home` until the AI or the user chooses another.
    public var activity: ActivityKind { activityRaw.flatMap(ActivityKind.init(rawValue:)) ?? .defaultKind }
    public var activitySource: ActivitySource? { activitySourceRaw.flatMap(ActivitySource.init(rawValue:)) }

    /// The user's own pick. Sticks for good.
    public func chooseActivity(_ kind: ActivityKind) {
        activityRaw = kind.rawValue
        activitySourceRaw = ActivitySource.user.rawValue
        activityReason = nil
        touch()
    }

    /// Whether the user should be asked if the app's choice is right (docs/plan.md,
    /// Confirming the activity). Not when they picked it, nor when it's the activity of the
    /// trip the day is in, nor when the evidence is plain or it was an ordinary day at home
    /// (`ActivityConfirmation.isSure`).
    public var needsActivityConfirmation: Bool {
        guard let source = activitySource, source != .user else { return false }
        guard trip?.path.reversed().compactMap(\.activity).first != activity else { return false }
        return !ActivityConfirmation.isSure(of: activity, guesses: activityGuesses)
    }

    /// Whether the day's summary and research should wait for the user's answer about the
    /// activity: while the question is open, for a few days after the day ends.
    public func awaitsActivityAnswer(now: Date = .now) -> Bool {
        needsActivityConfirmation && ActivityConfirmation.holdsWriting(dayEnd: interval.end, now: now)
    }

    /// "Yes, that's what I did": the app's choice becomes the user's.
    public func confirmActivity() { chooseActivity(activity) }

    /// A choice from the model or rules; ignored once the user has picked.
    public func suggestActivity(_ kind: ActivityKind, source: ActivitySource, reason: String?) {
        guard activitySource != .user else { return }
        activityRaw = kind.rawValue
        activitySourceRaw = source.rawValue
        activityReason = reason
        touch()
    }

    public var activityGuesses: [ActivityGuess] {
        get { decode(activityGuessesData) ?? [] }
        set { activityGuessesData = encode(newValue); touch() }
    }

    /// The user's writing, Markdown. Entries written as rich text before read back as
    /// their plain characters, which are valid Markdown.
    public var entryMarkdown: String {
        get { entryPlainText }
        set {
            entryPlainText = newValue
            entryData = nil
            touch()
        }
    }

    /// A title from the model; ignored once the user has typed one.
    public func suggestTitle(_ text: String) {
        guard !titleIsUserEdited else { return }
        title = text
        touch()
    }

    public func setTitleByUser(_ text: String) {
        title = text
        titleIsUserEdited = true
        touch()
    }

    public var fields: FieldValues {
        get { decode(fieldsData) ?? FieldValues() }
        set { fieldsData = encode(newValue); touch() }
    }

    public var extraFieldSpecs: [FieldSpec] {
        get { decode(extraFieldSpecsData) ?? [] }
        set { extraFieldSpecsData = encode(newValue); touch() }
    }

    /// Clears field values that came from dismissed facts, including ones dismissed before
    /// dismissing did this. Run when a day is drafted.
    public func clearDismissedFactValues() {
        clearValues(of: discoveredFacts.filter { $0.status == .dismissed })
    }

    private func clearValues(of facts: [DiscoveredFact]) {
        var values = fields
        for fact in facts {
            guard let id = fact.fieldID, !values.userEdited.contains(id), let current = values[id] else { continue }
            let fromFact: Bool = switch current {
            case .text(let t): t == fact.value || fact.value.hasPrefix(t)
            case .number(let n): n == fact.number
            case .integer(let i): fact.number.map { Int($0.rounded()) == i } ?? false
            default: false
            }
            if fromFact { values.values[id] = nil }
        }
        if values != fields { fields = values }
    }

    public var discoveredFacts: [DiscoveredFact] {
        get { decode(discoveredFactsData) ?? [] }
        set {
            // Dismissing a fact takes back what it put in a field (not what the user typed).
            let wasDismissed = Set(discoveredFacts.filter { $0.status == .dismissed }.map(\.id))
            clearValues(of: newValue.filter { $0.status == .dismissed && !wasDismissed.contains($0.id) })
            discoveredFactsData = encode(newValue)
            touch()
        }
    }

    public var writingPrompts: [String] {
        get { decode(writingPromptsData) ?? [] }
        set { writingPromptsData = encode(newValue); touch() }
    }

    public var conditions: ConditionsSnapshot {
        get { decode(conditionsData) ?? ConditionsSnapshot() }
        set { conditionsData = encode(newValue); touch() }
    }

    public var trackSummary: TrackSummary? {
        get { decode(trackSummaryData) }
        set { trackSummaryData = encode(newValue); touch() }
    }

    public var overnight: OvernightStay? {
        get { decode(overnightData) }
        set { overnightData = encode(newValue); touch() }
    }

    /// The app's guess; ignored once the user has entered or confirmed the night.
    public func suggestOvernight(_ stay: OvernightStay) {
        guard overnight?.confidence != .confirmed, stay.confidence >= (overnight?.confidence ?? .unknown) else { return }
        overnight = stay
    }

    public func setOvernightByUser(_ waypoint: Waypoint) {
        var w = waypoint
        w.isSuggested = false
        overnight = OvernightStay(waypoint: w, confidence: .confirmed, reason: "Entered by you",
                                  hoursAtLocation: overnight?.hoursAtLocation ?? 0)
    }

    public var coordinate: Coordinate? {
        get { latitude.flatMap { lat in longitude.map { Coordinate(latitude: lat, longitude: $0) } } }
        set { latitude = newValue?.latitude; longitude = newValue?.longitude; touch() }
    }

    /// Sets where the day happened by hand (docs/plan.md, Capture → Manual location): the
    /// day's coordinate, and a named stop for it. A stop with no arrival or departure is the
    /// user's; setting the location again moves that stop. Recorded visits are left alone.
    /// Moved, not deleted and made again: a deleted stop can linger in `visits` until the
    /// store catches up, and the day's screen reading it crashed build 70.
    public func setLocationByUser(_ coordinate: Coordinate, name: String?) {
        self.coordinate = coordinate
        let name = name?.isEmpty == false ? name : nil
        if let visit = userLocation {
            visit.latitude = coordinate.latitude
            visit.longitude = coordinate.longitude
            visit.name = name
            visit.locality = nil
            visit.poiCategory = nil
            return
        }
        let visit = PlaceVisit(coordinate: coordinate, arrival: nil, departure: nil)
        visit.name = name
        if visits == nil { visits = [] }
        visits?.append(visit)
    }

    /// The stop the user entered with `setLocationByUser`, if any.
    public var userLocation: PlaceVisit? { liveVisits.first(where: \.isEnteredByUser) }

    public var sortedVisits: [PlaceVisit] { liveVisits.sorted { ($0.arrival ?? .distantPast) < ($1.arrival ?? .distantPast) } }

    /// The stops the entry is about: on a day that keeps to its activity (a ski day), only
    /// those during the activity or within 20 minutes of it, and any the user entered; otherwise
    /// all of them. The rest stay on the day (search still finds them), just out of the entry.
    public var activityVisits: [PlaceVisit] {
        guard let spans = ActivitySpan.saved(kind: activity, track: trackSummary) else { return sortedVisits }
        return sortedVisits.filter { visit in
            guard let arrival = visit.arrival else { return true }
            return ActivitySpan.isNear(arrival, visit.departure ?? arrival, spans: spans)
        }
    }

    /// The trip that ended the day after its activity ("Drove about 3.5 h to Jed's House,
    /// 147 km away"), or nil (`DayTravel`). Synced data only, so every device agrees.
    public func travelAfter(system: MeasurementSystemChoice = .metric) -> String? {
        let stops = sortedVisits.compactMap { v in
            v.arrival.map { DayTravel.Stop(coordinate: v.coordinate, arrival: $0, departure: v.departure,
                                           place: v.locality.flatMap { $0.isEmpty ? nil : $0 } ?? v.name) }
        }
        let night = overnight.flatMap { stay -> (name: String, coordinate: Coordinate)? in
            guard stay.confidence >= .described, !stay.waypoint.name.isEmpty,
                  let c = stay.waypoint.coordinate else { return nil }
            return (stay.waypoint.name, c)
        }
        // Only ski days save their spans; for the rest the track's own time is the activity's
        // (the Hump Ridge's last track ends at the car park, before the drive).
        let spans = ActivitySpan.saved(kind: activity, track: trackSummary)
            ?? trackSummary.flatMap { t in
                t.start.flatMap { start in t.end.flatMap { end in end > start ? [DateInterval(start: start, end: end)] : nil } }
            }
        return DayTravel.after(spans: spans, stops: stops, night: night, system: system)
    }

    /// The activity's Indoor field is on (the app found only indoor workouts, or the user said so).
    public var isIndoor: Bool {
        ActivityCatalog.fields(for: activity).contains { spec in
            spec.source == .indoorWorkout && fields[spec.id] == .bool(true)
        }
    }

    /// Whether a photo taken at `time` belongs in the entry (see `activityVisits`).
    public func keepsPhoto(takenAt time: Date?) -> Bool {
        guard let spans = ActivitySpan.saved(kind: activity, track: trackSummary), let time else { return true }
        return ActivitySpan.isNear(time, time, spans: spans)
    }
    public var sortedPhotos: [JournalPhoto] { livePhotos.sorted { $0.order < $1.order } }

    func touch() { updatedAt = .now }
}

private func decode<T: Decodable>(_ data: Data?) -> T? {
    guard let data else { return nil }
    return try? JSONDecoder().decode(T.self, from: data)
}

private func encode<T: Encodable>(_ value: T?) -> Data? {
    guard let value else { return nil }
    return try? JSONEncoder().encode(value)
}
