import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct DiscordClientTests {
    @Test func compositionUsesTheExistingRESTClient() throws {
        let f = try GatewayFixture()
        let client = DiscordClient(rest: f.client, intents: [.guildMessages])
        #expect(client.rest === f.client)
    }

    @Test func scopedConsumerReceivesUnchangedEventsAndShutsDown() async throws {
        let f = try GatewayFixture()
        let client = DiscordClient(rest: f.client, gateway: f.connection)
        let consumption = Task {
            try await client.withEvents { events in
                var iterator = events.makeAsyncIterator()
                let ready = try #require(await iterator.next())
                let malformed = try #require(await iterator.next())
                #expect(ready.name == "READY")
                #expect(malformed.sessionIndex == ready.sessionIndex)
                #expect(malformed.droppedEvents(since: ready) == 0)
                #expect(malformed.payload == .malformed)
                return malformed.sequence
            }
        }
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        socket.inject(dispatch(42, name: "MESSAGE_CREATE"))
        #expect(try await consumption.value == 42)
        #expect(socket.closedWith == .shutdown)
        #expect(!socket.hasPendingWork)
        await #expect(throws: DiscordGatewayError.alreadyUsed) { _ = try await client.start() }
    }

    @Test func cancellationClosesTheScopedConnection() async throws {
        let f = try GatewayFixture()
        let client = DiscordClient(rest: f.client, gateway: f.connection)
        let consumption = Task {
            try await client.withEvents { events in
                for try await _ in events {}
            }
        }
        let socket = try await f.handshake()
        consumption.cancel()
        await #expect(throws: CancellationError.self) { try await consumption.value }
        #expect(socket.closedWith == .shutdown)
        #expect(!socket.hasPendingWork)
        #expect(f.time.nextSleepDelay == nil)
    }

    @Test func propagatesGatewayErrorsWithoutWrapping() async throws {
        let f = try GatewayFixture()
        let client = DiscordClient(rest: f.client, gateway: f.connection)
        let consumption = Task {
            try await client.withEvents { events in
                for try await _ in events {}
            }
        }
        let socket = try await f.handshake()
        socket.disconnect(4004)
        await #expect(throws: DiscordGatewayError.terminalClose(code: 4004)) { try await consumption.value }
        #expect(!socket.hasPendingWork)
    }

    @Test func failedScopedStartLeavesExistingRunAlone() async throws {
        let f = try GatewayFixture()
        let client = DiscordClient(rest: f.client, gateway: f.connection)
        _ = try await client.start()
        let socket = try await f.handshake()
        await #expect(throws: DiscordGatewayError.alreadyUsed) {
            try await client.withEvents { _ in Issue.record("Duplicate consumer started.") }
        }
        #expect(socket.closedWith == nil)
        await client.shutdown()
        await client.shutdown()
        #expect(socket.closedWith == .shutdown)
    }
}
