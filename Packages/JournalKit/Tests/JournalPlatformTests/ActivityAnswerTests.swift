import Foundation
import SwiftData
import Testing
import JournalCore
import JournalStore
@testable import JournalPlatform

/// Answering the activity question queues the summary and research that waited for it, for
/// every answer, "Somewhere Else" included (docs/plan.md, Confirming the activity).
@MainActor
struct ActivityAnswerTests {
    let container: ModelContainer
    let runner: EnrichmentRunner
    let day: JournalDay

    init() throws {
        container = try JournalStore.makeContainer(inMemory: true)
        runner = EnrichmentRunner(container: container, registry: ProviderRegistry(water: [], snow: []))
        // Yesterday, so the question still holds the writing now.
        day = JournalDay(date: Calendar.current.date(byAdding: .day, value: -1, to: .now)!)
        container.mainContext.insert(day)
        day.coordinate = Coordinate(latitude: 43.98, longitude: -121.39)
        day.activityGuesses = [ActivityGuess(kind: .hiking, confidence: 0.6, reasons: ["2.5 h on foot"]),
                               ActivityGuess(kind: .travel, confidence: 0.4, reasons: ["45 km from home"])]
        day.suggestActivity(.hiking, source: .ai, reason: "2.5 h on foot")
    }

    func queued() throws -> Set<EnrichmentKind> {
        let id = day.id
        return Set(try container.mainContext.fetch(FetchDescriptor<EnrichmentTask>(predicate: #Predicate { $0.dayID == id })).map(\.kind))
    }

    @Test func theWritingWaitsUntilTheQuestionIsAnswered() throws {
        runner.enqueue(for: day)
        #expect(day.awaitsActivityAnswer())
        #expect(try !queued().contains(.summary))
    }

    @Test func confirmingTheGuessQueuesTheSummary() throws {
        runner.enqueue(for: day)
        // "Yes, Hiking" and "Hiking, Somewhere Else" both keep the guess.
        runner.answerActivity(for: day)
        #expect(!day.awaitsActivityAnswer())
        #expect(day.activity == .hiking)
        #expect(try queued().contains(.summary))
    }

    @Test func pickingAnotherActivityQueuesTheSummary() throws {
        runner.answerActivity(.travel, for: day)
        #expect(day.activity == .travel)
        #expect(day.activitySource == .user)
        #expect(try queued().contains(.summary))
    }
}
