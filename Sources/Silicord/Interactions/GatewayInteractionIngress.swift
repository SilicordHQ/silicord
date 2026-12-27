/// A supported interaction and its private response credential. No decoded frame is retained.
final class GatewayInteractionReceipt: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let observation: DiscordInteractionObservation
    let receivedAt: ContinuousClock.Instant
    let sequence: Int64
    let token: String

    init(observation: DiscordInteractionObservation, receivedAt: ContinuousClock.Instant, sequence: Int64, token: String) {
        self.observation = observation
        self.receivedAt = receivedAt
        self.sequence = sequence
        self.token = token
    }

    var description: String { "GatewayInteractionReceipt(sequence: \(sequence))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["sequence": sequence], displayStyle: .class) }
}

/// One optional handoff per Gateway run. The consumer owns the stream and any subsequent work.
struct GatewayInteractionIngress: Sendable {
    private let continuation: AsyncStream<GatewayInteractionReceipt>.Continuation

    static func makeStream(capacity: Int = 32) -> (ingress: Self, receipts: AsyncStream<GatewayInteractionReceipt>) {
        precondition(capacity > 0)
        let (stream, continuation) = AsyncStream<GatewayInteractionReceipt>.makeStream(bufferingPolicy: .bufferingOldest(capacity))
        return (Self(continuation: continuation), stream)
    }

    /// Rejects new arrivals when full or closed. Never waits for a consumer or replaces earlier receipts.
    @discardableResult
    func offer(_ receipt: GatewayInteractionReceipt) -> Bool {
        if case .enqueued = continuation.yield(receipt) { return true }
        return false
    }

    func finish() { continuation.finish() }
}
