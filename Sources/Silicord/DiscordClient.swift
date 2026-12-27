/// A bot client that combines one REST client with one Gateway connection.
///
/// The Gateway uses the same credentials and REST rate-limit state as ``rest``.
/// The connection is single-use; create another client with the same REST client
/// to open a new connection after shutdown.
public struct DiscordClient: Sendable {
    /// The authenticated client for HTTP operations.
    public let rest: DiscordRESTClient
    /// The underlying connection, including its low-level lifecycle API.
    public let gateway: DiscordGatewayConnection

    /// Creates a bot client. No network activity starts until an operation is invoked.
    public init(botToken: String, intents: DiscordGatewayIntents) throws {
        self.init(rest: try DiscordRESTClient(botToken: botToken), intents: intents)
    }

    /// Reuses an existing REST client without creating new transport state.
    public init(rest: DiscordRESTClient, intents: DiscordGatewayIntents) {
        self.init(rest: rest, gateway: rest.makeGatewayConnection(intents: intents))
    }

    init(rest: DiscordRESTClient, gateway: DiscordGatewayConnection) {
        self.rest = rest
        self.gateway = gateway
    }

    /// Starts the Gateway and returns its single-consumer stream without waiting for READY.
    ///
    /// Events pass through unchanged, including ordering, session indices, malformed
    /// payloads, and overflow information. After starting, call ``shutdown()`` even
    /// if iteration fails or ends. Cancelling an iterator alone does not stop the Gateway.
    public func start() async throws -> AsyncThrowingStream<DiscordGatewayEvent, any Error> {
        try await gateway.start()
    }

    /// Runs a single event consumer and shuts down the Gateway before returning or throwing.
    ///
    /// The body runs in the caller's task and must cooperate with cancellation. Errors
    /// from start or the body propagate unchanged. If a cancelled body returns normally,
    /// this method throws CancellationError. REST remains usable after shutdown.
    public func withEvents<Value: Sendable>(
        _ consume: @Sendable (AsyncThrowingStream<DiscordGatewayEvent, any Error>) async throws -> Value
    ) async throws -> Value {
        let events = try await start()
        let value: Value
        do {
            value = try await consume(events)
        } catch {
            await shutdown()
            throw error
        }
        await shutdown()
        try Task.checkCancellation()
        return value
    }

    /// Stops the Gateway and waits for socket and retry work to finish. Safe to repeat.
    public func shutdown() async {
        await gateway.shutdown()
    }
}
