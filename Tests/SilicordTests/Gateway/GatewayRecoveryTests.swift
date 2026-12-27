import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayRecoveryTests {
    @Test func unavailableDiscoveryEndpointIsRefreshed() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.sockets.socket(0)

        try await f.advance(.seconds(15)) // No Hello after opening.
        try await f.advance(firstBackoff)
        let second = try await f.handshake(socket: 1)
        #expect(first.writes.isEmpty)
        #expect(first.closedWith == .retry)
        #expect(second.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        #expect(f.discovery.calls == 2)
        await f.connection.shutdown()
    }

    @Test func unreachableResumeEndpointEventuallyFallsBackToDiscoveryURL() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        first.inject(gatewayReconnect)

        for (index, delay) in [0, 1250, 2500].enumerated() {
            if delay > 0 { try await f.advance(.milliseconds(delay)) }
            let socket = try await f.sockets.socket(index + 1)
            socket.disconnect(nil)
        }
        try await f.advance(.seconds(5))
        let next = try await f.handshake(socket: 4)
        #expect(next.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        #expect(f.discovery.calls == 1)
        #expect(f.sockets.paths.first == f.sockets.paths.last)
        #expect(!f.sockets.overlap)
        await f.connection.shutdown()
    }

    @Test func backedOffFailuresAreCappedAndEventuallyTerminal() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let delays = [625, 1250, 2500, 5000, 10000, 18750, 18750, 18750, 18750, 18750, 18750]
        for (index, delay) in delays.enumerated() {
            let socket = try await f.sockets.socket(index)
            socket.inject(gatewayReconnect)
            try await f.advance(.milliseconds(delay))
        }
        let final = try await f.sockets.socket(delays.count)
        final.inject(gatewayReconnect)
        var iterator = events.makeAsyncIterator()
        await #expect(throws: DiscordGatewayError.retryLimitReached) { _ = try await iterator.next() }
        #expect(f.sockets.count == 12)
        #expect(!f.sockets.overlap)
        #expect(f.time.nextSleepDelay == nil)
        await f.connection.shutdown()
    }

    @Test func sustainedHealthResetsReconnectBackoff() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.sockets.socket(0)
        first.inject(gatewayReconnect)
        try await f.advance(firstBackoff)
        let second = try await f.handshake(socket: 1)
        try await second.process(gatewayReady)

        try await f.advance(.seconds(2))
        try await second.waitForWrites(2)
        try await second.process(gatewayACK)
        for index in 0..<8 {
            // The unused Hello watchdog expires between the second and third heartbeat.
            if index == 1 {
                try await f.advance(.seconds(5))
                try await f.advance(.seconds(3))
            } else {
                try await f.advance(.seconds(8))
            }
            try await second.waitForWrites(index + 3)
            try await second.process(gatewayACK)
        }

        second.disconnect(nil)
        try await f.advance(firstBackoff)
        let resumed = try await f.handshake(socket: 2)
        #expect(resumed.writes == [GatewayOutput(opcode: 6, sequence: 41, resumeIsValid: true)])
        await f.connection.shutdown()
    }

    @Test func stalledIdentifyWriteTimesOutAndChargesBudget() async throws {
        let f = try GatewayFixture(remaining: 1)
        let events = try await f.connection.start()
        let socket = try await f.sockets.socket(0)
        socket.stallWrites()
        try await socket.process(gatewayHello)
        try await socket.waitForWrites(1)
        try await f.advance(.seconds(2))
        try await f.advance(.seconds(8))
        try await f.advance(firstBackoff)
        try await f.advance(.milliseconds(4375))

        var iterator = events.makeAsyncIterator()
        await #expect(throws: DiscordGatewayError.sessionStartLimit(retryAfter: .seconds(105))) {
            _ = try await iterator.next()
        }
        #expect(socket.closedWith == .retry)
        #expect(f.sockets.count == 1)
        #expect(!socket.hasPendingWork)
        await f.connection.shutdown()
    }

    @Test func exhaustedDiscoveryBudgetNeverOpensASocket() async throws {
        let f = try GatewayFixture(remaining: 0)
        let events = try await f.connection.start()
        var iterator = events.makeAsyncIterator()
        await #expect(throws: DiscordGatewayError.sessionStartLimit(retryAfter: .seconds(120))) {
            _ = try await iterator.next()
        }
        #expect(f.sockets.count == 0)
        await f.connection.shutdown()
    }

    @Test func replacementConnectionCannotReuseLocallyChargedStart() async throws {
        let f = try GatewayFixture(remaining: 1)
        _ = try await f.connection.start()
        _ = try await f.handshake()
        await f.connection.shutdown()

        let replacement = f.client.makeGatewayConnection(intents: [.guilds, .guildMessages], environment: f.environment)
        let events = try await replacement.start()
        try await f.advance(.seconds(5))
        var iterator = events.makeAsyncIterator()
        // The synthetic server returns the same stale snapshot on every discovery.
        await #expect(throws: DiscordGatewayError.sessionStartLimit(retryAfter: .seconds(120))) {
            _ = try await iterator.next()
        }
        #expect(f.discovery.calls == 2)
        #expect(f.sockets.count == 1)
        await replacement.shutdown()
    }

    @Test func rateLimitBoundsSolicitedHeartbeats() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let socket = try await f.handshake()

        for index in 0..<119 {
            try await socket.process(#"{"op":1}"#)
            try await socket.waitForWrites(index + 2)
            try await socket.process(gatewayACK)
        }
        socket.inject(#"{"op":1}"#)
        try await f.waitForTimer(.seconds(60))
        #expect(socket.writes.count == 120)
        #expect(socket.closedWith == .retry)
        await f.connection.shutdown()
    }

    @Test func cancellingEventConsumerDoesNotCancelConnection() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let socket = try await f.handshake()
        let consumer = Task { () throws -> DiscordGatewayEvent? in
            var iterator = events.makeAsyncIterator()
            return try await iterator.next()
        }
        consumer.cancel()
        #expect(try await consumer.value == nil)
        try await socket.process(gatewayReady)
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(2)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 41))
        #expect(socket.closedWith == nil)
        await f.connection.shutdown()
    }

    @Test func releasingTheConnectionCancelsItsOutstandingReadAndTimers() async throws {
        let sockets = GatewaySocketFactory(expectedIntents: 0)
        let time = ManualRESTClock()
        let discovery = GatewayDiscoveryFixture(remaining: 100, endpoint: "wss://gateway.discord.gg", status: 200)
        let rest = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(clock: time.clock),
                                         transport: discovery.send)
        let environment = GatewayEnvironment(now: time.clock.now, sleep: time.clock.sleep,
                                             random: { 0.25 }, open: sockets.open)
        var connection: DiscordGatewayConnection? = rest.makeGatewayConnection(intents: [], environment: environment)
        weak let released = connection
        let events = try await #require(connection).start()
        let socket = try await sockets.socket(0)
        try await eventually { time.nextSleepDelay == .seconds(15) }

        connection = nil
        try await eventually { socket.closedWith == .shutdown && !socket.hasPendingWork && time.nextSleepDelay == nil }
        #expect(released == nil)
        var iterator = events.makeAsyncIterator()
        #expect(try await iterator.next() == nil)
    }
}
