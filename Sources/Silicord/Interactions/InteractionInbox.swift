import Synchronization

/// Bounded handoff from the synchronous Gateway driver to fixed async workers.
final class InteractionInbox: Sendable, CustomReflectable {
    enum Lane: Int, CaseIterable {
        case commands, autocomplete, rejections
    }

    private struct Queue {
        var pending: [GatewayInteractionReceipt] = []
        var workers: [CheckedContinuation<GatewayInteractionReceipt?, Never>] = []

        mutating func offer(_ receipt: GatewayInteractionReceipt, capacity: Int) -> Bool {
            if let worker = workers.popLast() {
                worker.resume(returning: receipt)
            } else {
                guard pending.count < capacity else { return false }
                pending.append(receipt)
            }
            return true
        }

        mutating func close() {
            pending.removeAll()
            for worker in workers { worker.resume(returning: nil) }
            workers.removeAll()
        }
    }

    private struct State {
        var queues = Lane.allCases.map { _ in Queue() }
        var closed = false
        var seen = Set<InteractionResponseKey>()
        var expiry: [(key: InteractionResponseKey, at: RESTClock.Instant)?]
        var oldest = 0

        init(capacity: Int) {
            expiry = Array(repeating: nil, count: capacity)
        }

        mutating func record(
            _ key: InteractionResponseKey, now: RESTClock.Instant, window: Duration
        ) -> DiscordInteractionDiagnostic.Kind? {
            while let first = expiry[oldest], first.at <= now {
                seen.remove(first.key)
                expiry[oldest] = nil
                oldest = (oldest + 1) % expiry.count
            }
            guard !seen.contains(key) else { return .duplicate }
            guard seen.count < expiry.count else { return .deduplicationFull }
            expiry[(oldest + seen.count) % expiry.count] = (key, now.advanced(by: window))
            seen.insert(key)
            return nil
        }
    }

    private let config: DiscordInteractionConfiguration
    private let diagnostics: AsyncStream<DiscordInteractionDiagnostic>.Continuation
    private let clock: RESTClock
    private let state: Mutex<State>

    init(
        config: DiscordInteractionConfiguration, clock: RESTClock, diagnostics: AsyncStream<DiscordInteractionDiagnostic>.Continuation
    ) {
        self.config = config
        self.clock = clock
        self.diagnostics = diagnostics
        self.state = Mutex(State(capacity: config.deduplicationCapacity))
    }

    var customMirror: Mirror { Mirror(self, children: [:]) }

    var isClosed: Bool { state.withLock { $0.closed } }

    var ingress: GatewayInteractionIngress {
        GatewayInteractionIngress(offer: offer, finish: close) { [diagnostics] summary, sequence in
            diagnostics.yield(.init(
                kind: .malformed, applicationID: summary.applicationID, interactionID: summary.id,
                commandID: summary.commandID, sequence: sequence
            ))
        }
    }

    @discardableResult
    func offer(_ receipt: GatewayInteractionReceipt) -> Bool {
        guard let identity = receipt.identity else { return false }
        let key = InteractionResponseKey(applicationID: identity.metadata.applicationID, interactionID: identity.metadata.id)
        let lane: Lane = identity.isAutocomplete ? .autocomplete : .commands
        let capacity = identity.isAutocomplete ? config.pendingAutocomplete : config.pendingCommands
        let (queued, diagnostic) = state.withLock { state -> (Bool, DiscordInteractionDiagnostic.Kind?) in
            guard !state.closed else { return (false, nil) }
            if let reason = state.record(key, now: clock.now(), window: config.deduplicationWindow) {
                return (false, reason)
            }
            if state.queues[lane.rawValue].offer(receipt, capacity: capacity) {
                return (true, nil)
            }
            let queued = state.queues[Lane.rejections.rawValue].offer(receipt, capacity: config.pendingRejections)
            return (queued, .overloaded)
        }
        if let diagnostic {
            report(diagnostic, for: receipt)
            if !queued && diagnostic != .duplicate { report(.missed, for: receipt) }
        }
        return queued
    }

    func next(in lane: Lane) async -> GatewayInteractionReceipt? {
        await withCheckedContinuation { continuation in
            state.withLock { state in
                if state.closed || Task.isCancelled {
                    continuation.resume(returning: nil)
                } else if !state.queues[lane.rawValue].pending.isEmpty {
                    continuation.resume(returning: state.queues[lane.rawValue].pending.removeFirst())
                } else {
                    state.queues[lane.rawValue].workers.append(continuation)
                }
            }
        }
    }

    func close() {
        state.withLock { state in
            guard !state.closed else { return }
            state.closed = true
            for lane in Lane.allCases { state.queues[lane.rawValue].close() }
            state.seen.removeAll()
            state.expiry.removeAll()
        }
    }

    func report(_ kind: DiscordInteractionDiagnostic.Kind, for receipt: GatewayInteractionReceipt) {
        let identity = receipt.identity
        diagnostics.yield(.init(
            kind: kind, applicationID: identity?.metadata.applicationID, interactionID: identity?.metadata.id,
            commandID: identity?.command.id, sequence: receipt.sequence
        ))
    }
}
