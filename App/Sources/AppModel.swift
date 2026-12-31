import SwiftUI
import SwiftData
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif
import JournalCore
import JournalStore
import JournalPlatform

/// Long-lived services: capture, recording, the enrichment queue and the morning prompt.
@MainActor @Observable
final class AppModel {
    static let refreshTaskID = "com.hoffmannet.WaypointJournal.enrich"

    let container: ModelContainer
    let recorder: ActivityRecorder
    @ObservationIgnored let capture: PlaceCapture
    let enrichment: EnrichmentRunner
    /// False when iCloud wasn't available at launch and the journal is on this device only.
    let syncEnabled: Bool
    let sync = SyncMonitor()
    @ObservationIgnored private var fillingMissedDays = false
    /// Update All Days with AI's progress, while it's queueing.
    private(set) var updatingAll: (done: Int, total: Int)?
    /// Set by the welcome screen; nothing asks for a permission before it.
    var onboarded = UserDefaults.standard.bool(forKey: "onboardingDone") {
        didSet { UserDefaults.standard.set(onboarded, forKey: "onboardingDone") }
    }

    init(container: ModelContainer, syncEnabled: Bool = true) {
        self.container = container
        self.syncEnabled = syncEnabled
        capture = PlaceCapture(container: container)
        recorder = ActivityRecorder(container: container)
        enrichment = EnrichmentRunner(container: container, registry: .standard())
    }

    /// At launch and on return to the foreground.
    func activate() {
        // Permissions are asked on the welcome screen, each with its reason, not all at once here.
        guard onboarded else { return }
        let settings = IntelligenceSettings.load()
        capture.apply(settings.capture)
        recorder.stopAtBattery = settings.stopRecordingAtBattery
        DeviceData.pruneLocationSamples(in: container.mainContext)
        DayDuplicates.merge(in: container.mainContext)
        DayGate.noteTimeZone()
        queueRecentDays()
        queueSummariesForNewWriter()
        Task {
            await HealthWorkouts.requestAuthorization()   // asks once; silent after that
            await repairTimeZones()
            await buildRecentDrafts()
            await enrichment.runDue()
            await scheduleNightPrompts()
        }
        scheduleRefresh()
    }

    /// Queue lookups for the last week of days (cheap: tasks already queued are skipped).
    private func queueRecentDays() {
        let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        let days = (try? container.mainContext.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.date >= since }))) ?? []
        for day in days { enrichment.enqueue(for: day) }
    }

    /// Once, on the iPhone: entries build 118 made on the wrong time zone are put back where
    /// they happened (`TimeZoneRepair`), copies folded into the originals, and each moved day
    /// drafted again from its real hours (Apple Health and the phone's fixes, so the rides
    /// that came out empty get their workouts) before its lookups and summary are redone. The
    /// Mac has neither, and gets the corrected days through iCloud.
    private func repairTimeZones() async {
        #if os(iOS)
        let key = "timeZoneRepair1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let context = container.mainContext
        let moved = TimeZoneRepair.run(in: context)
        guard !moved.isEmpty else { return }
        DayDuplicates.merge(in: context)
        let builder = DraftBuilder(container: container, enrichment: enrichment)
        for day in moved where !day.isDeleted && day.modelContext != nil {
            await builder.build(day)
            enrichment.requeue(for: day)
        }
        #endif
    }

    /// Once per writer version (`DayWriter.basisVersion`): queue every day, so summaries written
    /// by an older writer are written again. Only the summaries run: everything else already
    /// ran on what the day has.
    private func queueSummariesForNewWriter() {
        let key = "summaryWriterVersion"
        guard UserDefaults.standard.integer(forKey: key) < DayWriter.basisVersion else { return }
        let days = (try? container.mainContext.fetch(FetchDescriptor<JournalDay>())) ?? []
        for day in days where day.activity != .home { enrichment.enqueue(for: day) }
        UserDefaults.standard.set(DayWriter.basisVersion, forKey: key)
    }

    /// Draft today and yesterday (yesterday's night is only known this morning).
    private func buildRecentDrafts() async {
        let builder = DraftBuilder(container: container, enrichment: enrichment)
        for offset in [-1, 0] {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
            if let day = await DayGate.day(for: date, full: true, in: container.mainContext) { await builder.build(day) }
        }
        await fillMissedDays()
    }

    /// Entries for days that were missed (the app closed for a week on a river) and for past
    /// dates inside a trip (one set up afterwards), each drafted (docs/plan.md, Which days
    /// get an entry). Called at launch and when a trip's dates change.
    func fillMissedDays() async {
        guard !fillingMissedDays else { return }
        fillingMissedDays = true
        defer { fillingMissedDays = false }
        let builder = DraftBuilder(container: container, enrichment: enrichment)
        for day in await DayGate.backfill(in: container.mainContext) { await builder.build(day) }
        await DayQuestions.shared.namePlaces()
    }

    /// Update All Days with AI: every day with an activity gets its night found again (from
    /// fixes on the phone, from stops anywhere) and its lookups, research and summary redone,
    /// as Update with AI does after its draft. The activity and the track's and workouts'
    /// numbers are kept: the Mac has no workouts or fixes to redo them from. The lookups run
    /// through the queue afterwards, so they carry on after this returns.
    func updateAllDays() async {
        guard updatingAll == nil else { return }
        let context = container.mainContext
        let days = ((try? context.fetch(FetchDescriptor<JournalDay>(sortBy: [SortDescriptor(\.date)]))) ?? [])
            .filter { $0.activity != .home }
        updatingAll = (0, days.count)
        defer { updatingAll = nil }
        let builder = DraftBuilder(container: container, enrichment: enrichment)
        for (index, day) in days.enumerated() {
            await builder.refreshNight(day)
            day.discoveryApproved = true
            enrichment.requeue(for: day)
            updatingAll = (index + 1, days.count)
        }
        try? context.save()
        await enrichment.runDue()
    }

    /// Drafts a day the user just said yes to.
    func draft(_ day: JournalDay) async {
        await DraftBuilder(container: container, enrichment: enrichment).build(day, force: true)
        await enrichment.runDue()
    }

    // MARK: Morning prompt (docs/plan.md, Nights → Ask)

    func scheduleNightPrompts() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        center.removePendingNotificationRequests(withIdentifiers: ["night-prompt"])
        let since = Calendar.current.date(byAdding: .day, value: -14, to: .now)!
        let days = (try? container.mainContext.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.date >= since },
                                                                                  sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? []
        let nights = days.filter(NeedsYouView.needsNight)
        let activities = days.filter(NeedsYouView.needsActivity)
        let candidates = DayQuestions.shared.candidates
        let count = nights.count + activities.count + candidates.count
        guard count > 0 else { return }
        let content = UNMutableNotificationContent()
        // The most useful single question first; the rest are waiting in the app.
        if let candidate = candidates.first {
            content.title = "A day out on \(candidate.date.formatted(.dateTime.weekday(.wide)))?"
            content.body = candidate.sentence + " Tap to add it to your journal."
        } else if let day = activities.first {
            // Worded for when it arrives: at 8 am the day before is "yesterday".
            let arrives = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 8), matchingPolicy: .nextTime) ?? .now
            content.title = ActivityQuestion.question(day, now: arrives)
            content.body = ActivityQuestion.detail(day) ?? "Tap to confirm, or say what you did."
        } else if let stay = nights.first?.overnight {
            content.title = nights.count == 1 ? "Where did you camp last night?" : "\(nights.count) nights need a name"
            content.body = stay.needsConfirmation ? "Did you camp at \(stay.waypoint.name)?" : "Tap to name the spot while you remember it."
        }
        content.badge = NSNumber(value: count)
        var next = DateComponents()
        next.hour = 8
        let trigger = UNCalendarNotificationTrigger(dateMatching: next, repeats: false)
        try? await center.add(UNNotificationRequest(identifier: "night-prompt", content: content, trigger: trigger))
    }

    // MARK: Background refresh (iOS)

    func registerBackgroundTasks() {
        #if os(iOS)
        // On the main queue: this model is main-actor code, and Swift 6 stops the app when
        // it's called from BackgroundTasks' own queue (build 68 crashed in a 4:54 am refresh).
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskID, using: .main) { task in
            MainActor.assumeIsolated { self.startRefresh(task) }
        }
        #endif
    }

    #if os(iOS)
    @ObservationIgnored private var refresh: (task: BGTask, work: Task<Void, Never>)?

    private func startRefresh(_ task: BGTask) {
        scheduleRefresh()
        let work = Task { @MainActor in
            await self.enrichment.runDue()
            self.finishRefresh(success: true)
        }
        refresh = (task, work)
        // iOS calls this on a queue of its own: a @Sendable closure, so Swift doesn't treat
        // it as main-actor code (that check is what crashed build 68), hopping to main.
        task.expirationHandler = { @Sendable [weak self] in
            Task { @MainActor in
                self?.refresh?.work.cancel()
                self?.finishRefresh(success: false)
            }
        }
    }

    /// Completes the refresh once; the later of finishing and running out of time does nothing.
    private func finishRefresh(success: Bool) {
        guard let current = refresh else { return }
        refresh = nil
        current.task.setTaskCompleted(success: success)
    }
    #endif

    private func scheduleRefresh() {
        #if os(iOS)
        // iOS 27 deprecates submit(_:) for submitTaskRequest, which Apple says not to call on
        // the main thread, so it runs detached. A refused request just means no early wake-up.
        let id = Self.refreshTaskID
        Task.detached(priority: .utility) {
            let request = BGAppRefreshTaskRequest(identifier: id)
            request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
            try? await BGTaskScheduler.shared.submitTaskRequest(request)
        }
        #endif
    }
}
