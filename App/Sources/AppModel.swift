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
        queueRecentDays()
        Task {
            await HealthWorkouts.requestAuthorization()   // asks once; silent after that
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

    /// Draft today and yesterday (yesterday's night is only known this morning).
    private func buildRecentDrafts() async {
        let builder = DraftBuilder(container: container, enrichment: enrichment)
        for offset in [-1, 0] {
            let date = Calendar.current.date(byAdding: .day, value: offset, to: .now)!
            if let day = await DayGate.day(for: date, full: true, in: container.mainContext) { await builder.build(day) }
        }
    }

    // MARK: Morning prompt (docs/plan.md, Nights → Ask)

    func scheduleNightPrompts() async {
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        center.removePendingNotificationRequests(withIdentifiers: ["night-prompt"])
        let since = Calendar.current.date(byAdding: .day, value: -14, to: .now)!
        let days = (try? container.mainContext.fetch(FetchDescriptor<JournalDay>(predicate: #Predicate { $0.date >= since }))) ?? []
        let pending = days.filter { ($0.overnight?.needsUser ?? false) || ($0.overnight?.needsConfirmation ?? false) }
        guard !pending.isEmpty else { return }
        let content = UNMutableNotificationContent()
        content.title = pending.count == 1 ? "Where did you camp last night?" : "\(pending.count) nights need a name"
        content.body = pending.first?.overnight?.needsConfirmation == true
            ? "Did you camp at \(pending.first!.overnight!.waypoint.name)?"
            : "Tap to name the spot while you remember it."
        content.badge = NSNumber(value: pending.count)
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
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskID)
        request.earliestBeginDate = .now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)   // a refused request just means no early wake-up
        #endif
    }
}
