import SwiftUI
import SwiftData
import JournalStore

@main
struct WaypointJournalApp: App {
    @State private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let container: ModelContainer
        do {
            container = try JournalStore.makeContainer()
        } catch {
            // No iCloud account (fresh simulator): keep working locally; sync starts once signed in.
            container = try! JournalStore.makeContainer(cloudSync: false)
        }
        let model = AppModel(container: container)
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
    }
}
