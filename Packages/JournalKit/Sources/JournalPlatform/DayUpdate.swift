import Foundation
import JournalStore

/// Where a day's Update with AI has got to, shown on the day for as long as it runs: the
/// lookups go on after the button's own work returns (a run already going takes them, the
/// summary waits for the weather), so the day reads this rather than the button's state.
public struct DayUpdate: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Drafting or looking things up; `step` says what.
        case working
        /// Offline: the lookups run when a connection is back.
        case offline
        /// The chosen AI model is busy; the summary and research wait for it.
        case waitingOnModel(String)
        /// Every lookup that's left has failed at least once and waits to try again.
        case failed
        case finished(Date)
    }

    public var state: State
    /// What it's doing now, such as "Checking the weather".
    public var step: String?

    public init(state: State, step: String? = nil) {
        self.state = state
        self.step = step
    }

    public var isActive: Bool { state == .working }

    /// A lookup left for the day, as far as the update's state goes.
    public struct Pending: Equatable, Sendable {
        public var kind: EnrichmentKind
        public var attempts: Int
        public var isExhausted: Bool
        /// Waiting for a busy model rather than for its turn or another lookup.
        public var waitsOnModel: Bool

        public init(kind: EnrichmentKind, attempts: Int, isExhausted: Bool, waitsOnModel: Bool = false) {
            self.kind = kind; self.attempts = attempts; self.isExhausted = isExhausted; self.waitsOnModel = waitsOnModel
        }
    }

    /// The state that the day's remaining lookups give. A lookup that hasn't failed yet
    /// (queued, or deferred until the weather is in) is still work in progress.
    public static func state(pending: [Pending], online: Bool, modelReason: String?,
                             previous: State?, now: Date = .now) -> State {
        let live = pending.filter { !$0.isExhausted }
        if live.isEmpty {
            if pending.isEmpty, case .finished(let at)? = previous { return .finished(at) }
            return pending.isEmpty ? .finished(now) : .failed
        }
        if !online { return .offline }
        if live.contains(where: { $0.attempts == 0 && !$0.waitsOnModel }) { return .working }
        if live.contains(where: \.waitsOnModel) { return .waitingOnModel(modelReason ?? "The AI model is busy.") }
        return .failed
    }

    /// The step's words for a lookup, as the day shows them while it runs.
    public static func step(for kind: EnrichmentKind) -> String {
        switch kind {
        case .weather: "Checking the weather"
        case .water: "Reading the river gauge"
        case .snow: "Checking the snow report"
        case .avalanche: "Reading the avalanche forecast"
        case .trail: "Matching the trail"
        case .placeName: "Naming the places"
        case .summary: "Writing the summary"
        case .discovery: "Researching the place"
        }
    }
}
