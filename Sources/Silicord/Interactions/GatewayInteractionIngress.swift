import Synchronization

/// A supported interaction and its private response credential. No decoded frame is retained.
final class GatewayInteractionReceipt: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let observation: DiscordInteractionObservation
    let receivedAt: ContinuousClock.Instant
    let sequence: Int64
    private let credential: Mutex<String?>
    var token: String? { credential.withLock { $0 } }

    init(observation: DiscordInteractionObservation, receivedAt: ContinuousClock.Instant, sequence: Int64, token: String) {
        self.observation = observation
        self.receivedAt = receivedAt
        self.sequence = sequence
        credential = Mutex(token)
    }

    func takeToken() -> String? {
        credential.withLock { token in
            defer { token = nil }
            return token
        }
    }

    var identity: (metadata: DiscordInteractionMetadata, command: DiscordInvokedCommand, isAutocomplete: Bool)? {
        switch observation {
        case .slashCommand(let invocation): (invocation.interaction, invocation.command, false)
        case .userCommand(let invocation): (invocation.interaction, invocation.command, false)
        case .messageCommand(let invocation): (invocation.interaction, invocation.command, false)
        case .autocomplete(let invocation): (invocation.interaction, invocation.command, true)
        case .malformed, .unsupported: nil
        }
    }

    var description: String { "GatewayInteractionReceipt(sequence: \(sequence))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["sequence": sequence], displayStyle: .class) }
}

/// One optional handoff per Gateway run. Offering never waits for user code.
struct GatewayInteractionIngress: Sendable {
    private let submit: @Sendable (GatewayInteractionReceipt) -> Bool
    private let close: @Sendable () -> Void
    private let reportMalformed: @Sendable (DiscordInteractionSummary, Int64) -> Void

    init(
        offer: @escaping @Sendable (GatewayInteractionReceipt) -> Bool, finish: @escaping @Sendable () -> Void,
        malformed: @escaping @Sendable (DiscordInteractionSummary, Int64) -> Void = { _, _ in }
    ) {
        submit = offer
        close = finish
        reportMalformed = malformed
    }

    static func makeStream(capacity: Int = 32) -> (ingress: Self, receipts: AsyncStream<GatewayInteractionReceipt>) {
        precondition(capacity > 0)
        let (stream, continuation) = AsyncStream<GatewayInteractionReceipt>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
        return (Self(offer: { receipt in
            if case .enqueued = continuation.yield(receipt) { return true }
            return false
        }, finish: { continuation.finish() }), stream)
    }

    @discardableResult
    func offer(_ receipt: GatewayInteractionReceipt) -> Bool { submit(receipt) }

    func malformed(_ summary: DiscordInteractionSummary, sequence: Int64) { reportMalformed(summary, sequence) }

    func finish() { close() }
}
