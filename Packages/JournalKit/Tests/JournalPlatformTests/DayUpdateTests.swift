import Foundation
import SwiftData
import Testing
import JournalCore
import JournalStore
@testable import JournalPlatform

/// Update with AI shows it's working until the day's lookups finish or fail, not only while
/// the button's own call runs.
@MainActor
struct DayUpdateTests {
    typealias Pending = DayUpdate.Pending

    @Test func queuedOrPutOffLookupsAreStillWorking() {
        // The summary put off until the weather is in has no failures yet: still going.
        let pending = [Pending(kind: .summary, attempts: 0, isExhausted: false)]
        #expect(DayUpdate.state(pending: pending, online: true, modelReason: nil, previous: .working) == .working)
    }

    @Test func noLookupsLeftIsFinished() {
        let now = Date(timeIntervalSince1970: 1_000)
        #expect(DayUpdate.state(pending: [], online: true, modelReason: nil, previous: .working, now: now) == .finished(now))
        // Once finished, the time it finished stays.
        #expect(DayUpdate.state(pending: [], online: true, modelReason: nil, previous: .finished(now), now: now + 60) == .finished(now))
    }

    @Test func onlyFailedLookupsLeftIsFailed() {
        let pending = [Pending(kind: .weather, attempts: 2, isExhausted: false),
                       Pending(kind: .discovery, attempts: 20, isExhausted: true)]
        #expect(DayUpdate.state(pending: pending, online: true, modelReason: nil, previous: .working) == .failed)
        #expect(DayUpdate.state(pending: [pending[1]], online: true, modelReason: nil, previous: .working) == .failed)
    }

    @Test func offlineAndBusyModelSaySo() {
        let queued = [Pending(kind: .weather, attempts: 0, isExhausted: false)]
        #expect(DayUpdate.state(pending: queued, online: false, modelReason: nil, previous: .working) == .offline)
        let busy = [Pending(kind: .summary, attempts: 0, isExhausted: false, waitsOnModel: true)]
        #expect(DayUpdate.state(pending: busy, online: true, modelReason: "Reserved until 4 pm.", previous: .working)
                == .waitingOnModel("Reserved until 4 pm."))
    }

    @Test func draftingIsNotTakenForFinished() throws {
        let container = try JournalStore.makeContainer(inMemory: true)
        let runner = EnrichmentRunner(container: container, registry: ProviderRegistry(water: [], snow: []))
        let day = JournalDay(date: .now)
        container.mainContext.insert(day)
        runner.beginUpdate(for: day, step: "Reading the day")
        // Another run ends while the draft is still being built: no lookups queued yet.
        runner.refreshUpdates()
        #expect(runner.updates[day.id]?.isActive == true)
        runner.endUpdate(for: day)
        #expect(runner.updates[day.id] == nil)
    }
}
