import Foundation
import Synchronization

/// A Gateway failure that does not contain credentials, response bodies, or close reasons.
public enum DiscordGatewayError: Error, Equatable, Sendable {
    /// This connection was already started or shut down.
    case alreadyUsed
    /// Another Gateway connection made with this REST client is running or shutting down.
    case connectionInUse
    /// Discord rejected Gateway discovery with a non-retryable HTTP status.
    case discoveryRejected(statusCode: Int)
    /// The discovery response did not contain a usable Gateway URL and session-start limit.
    case invalidDiscovery
    /// The encoded Identify or Resume exceeds Discord’s payload limit or cannot be encoded.
    case invalidAuthenticationPayload
    /// No Identify starts remain. Obtain a new connection after the indicated delay.
    case sessionStartLimit(retryAfter: Duration)
    /// The WebSocket closed with a code that should not be retried.
    case terminalClose(code: Int)
    /// The connection failed too many times without a sustained healthy session.
    case retryLimitReached
}

/// A single-use, unsharded Discord v10 Gateway connection with automatic recovery.
///
/// Create one with `DiscordRESTClient.makeGatewayConnection(intents:)`. Retain
/// the connection while using it and call ``shutdown()`` to end its session.
public actor DiscordGatewayConnection: CustomReflectable {
    private let lifecycle: GatewayLifecycle
    private var used = false
    private var task: Task<DiscordGatewayError?, Never>?
    private var interactionIngress: GatewayInteractionIngress?

    init(lifecycle: GatewayLifecycle) {
        self.lifecycle = lifecycle
    }

    deinit { task?.cancel() }

    /// Starts the connection in the background and returns its single-consumer event stream.
    ///
    /// Returning does not imply authentication succeeded. Wait for a `READY` event.
    /// The stream delivers dispatches in receive order and retains the newest 256
    /// when the consumer falls behind. Use ``DiscordGatewayEvent/droppedEvents(since:)``
    /// to detect discarded events, including loss before the first delivery.
    /// A slow, absent, or cancelled consumer does not stop the connection or affect Resume.
    /// Events already buffered may still be read after shutdown or before a terminal error.
    /// A second start throws, even after the first run has finished.
    public func start() throws -> AsyncThrowingStream<DiscordGatewayEvent, any Error> {
        try start(probe: nil)
    }

    // The opt-in smoke test observes only matched ACKs on the first socket.
    package func startProbe() throws -> (
        events: AsyncThrowingStream<DiscordGatewayEvent, any Error>, heartbeatAcknowledgments: AsyncStream<Void>
    ) {
        let (acks, probe) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(2))
        return (try start(probe: probe), acks)
    }

    func startInteractions(ingress: GatewayInteractionIngress) throws -> (
        events: AsyncThrowingStream<DiscordGatewayEvent, any Error>, terminal: AsyncThrowingStream<Void, any Error>
    ) {
        let (terminal, completion) = AsyncThrowingStream<Void, any Error>.makeStream()
        let events = try start(probe: nil, ingress: ingress, completion: completion)
        return (events, terminal)
    }

    private func start(
        probe: AsyncStream<Void>.Continuation?, ingress: GatewayInteractionIngress? = nil,
        completion: AsyncThrowingStream<Void, any Error>.Continuation? = nil
    ) throws -> AsyncThrowingStream<DiscordGatewayEvent, any Error> {
        guard !used else { throw DiscordGatewayError.alreadyUsed }
        try Task.checkCancellation()
        try lifecycle.admission.acquire()
        used = true
        interactionIngress = ingress

        let (stream, continuation) = AsyncThrowingStream<DiscordGatewayEvent, any Error>.makeStream(
            bufferingPolicy: .bufferingNewest(256)
        )
        task = Task { [lifecycle] in
            let failure = await lifecycle.run(events: continuation, probe: probe, ingress: ingress)
            lifecycle.admission.release()
            continuation.finish(throwing: failure)
            probe?.finish()
            completion?.finish(throwing: failure)
            return failure
        }
        return stream
    }

    /// Permanently stops this connection and waits for its network work to finish.
    ///
    /// Closes an open socket normally (1000), invalidating its session. If recovery
    /// has already closed the socket, the old session may remain until Discord expires it.
    /// Safe to call before start or concurrently with another shutdown.
    public func shutdown() async {
        _ = await stop()
    }

    func stop() async -> DiscordGatewayError? {
        used = true
        interactionIngress?.finish()
        interactionIngress = nil
        guard let task else { return nil }
        task.cancel()
        let failure = await task.value
        self.task = nil
        return failure
    }

    /// Reflection omits connection internals, including credentials.
    public nonisolated var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .class) }
}

/// Shared by connections from the same REST client, including replacements after shutdown.
final class GatewayAdmission: Sendable {
    private struct Budget {
        var remaining: Int
        let resetAt: ContinuousClock.Instant
    }

    private struct State {
        var inUse = false
        var nextIdentify: ContinuousClock.Instant?
        var budget: Budget?
    }

    private let state = Mutex(State())

    func acquire() throws {
        try state.withLock {
            guard !$0.inUse else { throw DiscordGatewayError.connectionInUse }
            $0.inUse = true
        }
    }

    func release() { state.withLock { $0.inUse = false } }

    var nextIdentify: ContinuousClock.Instant? { state.withLock { $0.nextIdentify } }

    func updateBudget(remaining: Int, resetAt: ContinuousClock.Instant, now: ContinuousClock.Instant) {
        state.withLock {
            // A refresh in the current window cannot restore locally charged starts.
            if let previous = $0.budget, now < previous.resetAt {
                $0.budget = Budget(remaining: min(previous.remaining, remaining), resetAt: resetAt)
            } else {
                $0.budget = Budget(remaining: remaining, resetAt: resetAt)
            }
        }
    }

    func exhausted(at now: ContinuousClock.Instant) -> Duration? {
        state.withLock {
            guard let budget = $0.budget, budget.remaining == 0 else { return nil }
            return max(.zero, now.duration(to: budget.resetAt))
        }
    }

    func recordIdentify(at instant: ContinuousClock.Instant) {
        state.withLock {
            $0.nextIdentify = instant.advanced(by: .seconds(5))
            $0.budget?.remaining -= 1
        }
    }
}
