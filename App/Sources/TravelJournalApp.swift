import SwiftUI
import SwiftData
import JournalStore

@main
struct TravelJournalApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try JournalStore.makeContainer()
        } catch {
            // No iCloud account (fresh simulator): keep working locally; sync starts once signed in.
            container = try! JournalStore.makeContainer(cloudSync: false)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .modelContainer(container)
    }
}
