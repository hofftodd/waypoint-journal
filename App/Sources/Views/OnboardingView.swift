import SwiftUI
import SwiftData
import Photos
import UserNotifications
import JournalCore
import JournalStore
import JournalPlatform

/// First run (docs/plan.md, UI conventions → First run): what Waypoint does on its own, and
/// each permission with its reason, asked one at a time when the user taps it. Everything
/// can be skipped; the journal works with none of them.
struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var asked: Set<Step> = []

    enum Step: CaseIterable, Hashable {
        case location, photos, health, notifications

        var title: String {
            switch self {
            case .location: "Where you go"
            case .photos: "Your photos"
            case .health: "Workouts"
            case .notifications: "A morning nudge"
            }
        }
        var symbol: String {
            switch self {
            case .location: "location.fill"
            case .photos: "photo.on.rectangle"
            case .health: "figure.hiking"
            case .notifications: "bell.badge"
            }
        }
        var reason: String {
            switch self {
            case .location: "Notes the places you stop, so each day starts with where you were, the weather and the conditions. Uses cell and Wi-Fi, not GPS, until you start a recording. Choose “Always” so it works with the app closed."
            case .photos: "Suggests the day's best photos. They stay in your library; only the ones you add are copied into the journal."
            case .health: "Hikes, rides and ski days recorded on Apple Watch fill in the route, distance, climb and the activity. Read only."
            case .notifications: "Asks where you camped the morning after, while you still remember."
            }
        }
        var steps: [Step] {
            #if os(iOS)
            Step.allCases.filter { $0 != .health || HealthWorkouts.isAvailable }
            #else
            [.photos, .notifications]
            #endif
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "mappin.and.ellipse")
                        .font(.system(size: 44)).foregroundStyle(.orange)
                    Text("Waypoint Journal").font(.largeTitle.bold()).fontDesign(.serif)
                    Text("It drafts each day for you: places, weather, rivers and snow, photos and the activity. You add the words.")
                        .font(.title3).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(Step.location.steps, id: \.self) { step in row(step) }
                }
                Text("Everything stays in your iCloud. Research sends only place names, coordinates, the activity and the date. You can change all of this in Settings.")
                    .font(.footnote).foregroundStyle(.secondary)
                Button {
                    model.onboarded = true
                    model.activate()
                } label: {
                    Text("Start journaling").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
            .padding(28)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .interactiveDismissDisabled()
    }

    private func row(_ step: Step) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: step.symbol)
                .font(.title2).foregroundStyle(.tint)
                .frame(width: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(step.title).font(.headline)
                Text(step.reason).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if asked.contains(step) {
                    Label("Asked", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.green)
                } else {
                    Button("Allow…") { Task { await ask(step) } }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Allow \(step.title.lowercased())")
                }
            }
        }
    }

    private func ask(_ step: Step) async {
        switch step {
        case .location:
            model.capture.apply(IntelligenceSettings.load().capture)
        case .photos:
            _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        case .health:
            await HealthWorkouts.requestAuthorization()
        case .notifications:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        }
        asked.insert(step)
    }
}

/// One quiet line at the foot of the sidebar when something is off or in progress:
/// offline, lookups waiting, sync off. Nothing when all is well.
struct SyncStatusLine: View {
    @Environment(AppModel.self) private var model
    @Query(filter: #Predicate<EnrichmentTask> { $0.attempts < 20 }) private var pending: [EnrichmentTask]

    var body: some View {
        if let (text, symbol) = status {
            Label(text, systemImage: symbol)
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
    }

    private var status: (String, String)? {
        if !model.syncEnabled { return ("On this device only. Sign in to iCloud to sync.", "icloud.slash") }
        if let problem = model.sync.problem { return (problem, "exclamationmark.icloud") }
        let days = Set(pending.map(\.dayID)).count
        if !model.enrichment.isOnline {
            return days > 0 ? ("Offline. \(days) \(days == 1 ? "day waits" : "days wait") for lookups.", "wifi.slash")
                            : ("Offline. Everything you write is saved.", "wifi.slash")
        }
        if model.enrichment.running, days > 0 { return ("Filling in \(days) \(days == 1 ? "day" : "days")…", "arrow.triangle.2.circlepath") }
        // The chosen model is turning work away for now; the app tries again every ten minutes.
        if model.enrichment.waitingOnModel != nil, days > 0 {
            return ("Your model is busy. \(days) \(days == 1 ? "day waits" : "days wait") for it.", "hourglass")
        }
        return nil
    }
}
