import SwiftUI
import SwiftData
import JournalStore
import JournalPlatform

@main
struct WaypointJournalApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        #if DEBUG
        if CommandLine.arguments.contains("-initCloudKitSchema") {
            do {
                try JournalStore.initializeCloudKitSchema()
                print("CloudKit schema initialized in Development")
                exit(0)
            } catch {
                print("CloudKit schema init failed: \(error)")
                exit(1)
            }
        }
        #endif
        let container: ModelContainer
        var syncEnabled = true
        #if DEBUG
        let suffix = "-Debug"      // development builds keep their own journal (and CloudKit's Development database)
        #else
        let suffix = ""
        #endif
        do {
            container = try JournalStore.makeContainer(suffix: suffix)
        } catch {
            // No iCloud account (fresh simulator): keep working locally and say so in the sidebar.
            syncEnabled = false
            if let local = try? JournalStore.makeContainer(cloudSync: false, suffix: suffix) {
                container = local
            } else {
                // The store can't be opened at all (the phone restarted and hasn't been
                // unlocked, or the disk is full). Run from memory rather than crash; a
                // background launch does nothing useful and the next launch tries again.
                container = try! JournalStore.makeContainer(inMemory: true)
            }
        }
        // Model choices and the other AI settings follow the user between devices.
        SettingsSync.start()
        let model = AppModel(container: container, syncEnabled: syncEnabled)
        model.registerBackgroundTasks()
        _model = State(initialValue: model)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(model)
                .environment(model.recorder)
        }
        .modelContainer(model.container)
        .onChange(of: scenePhase, initial: true) {
            if scenePhase == .active { model.activate() }
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Day") { NotificationCenter.default.post(name: .newDay, object: nil) }
                    .keyboardShortcut("n")
                Button("New Trip") { NotificationCenter.default.post(name: .newTrip, object: nil) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                Divider()
                Button("Update All Days with AI") { Task { await model.updateAllDays() } }
                    .disabled(model.updatingAll != nil)
            }
        }
        #if os(macOS)
        // The Mac's own Settings window (⌘,).
        Settings {
            NavigationStack { SettingsView() }
                .environment(model)
                .frame(minWidth: 520, minHeight: 600)
        }
        #endif
    }
}

extension Notification.Name {
    /// Menu commands for the window's content.
    static let newDay = Notification.Name("WaypointNewDay")
    static let newTrip = Notification.Name("WaypointNewTrip")
}
