import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct DiscordGatewayConnectionTests {
    @Test func handshakeHeartbeatAndGracefulShutdown() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let socket = try await f.handshake()

        #expect(f.discovery.calls == 1)
        #expect(f.discovery.validRequest)
        #expect(f.sockets.paths == ["wss://gateway.discord.gg/?v=10&encoding=json"])
        #expect(socket.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        try await f.waitForTimer(.seconds(2))
        f.time.advance(by: .milliseconds(1999))
        #expect(socket.writes.count == 1)
        f.time.advance(by: .milliseconds(1))
        try await socket.waitForWrites(2)
        #expect(socket.writes.last == GatewayOutput(opcode: 1))
        try await socket.process(gatewayACK)

        try await socket.process(gatewayReady)
        try await socket.process(dispatch(42))
        try await socket.process(#"{"op":1,"d":null}"#)
        try await socket.waitForWrites(3)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 42))
        try await socket.process(gatewayACK)

        var iterator = events.makeAsyncIterator()
        let ready = try #require(await iterator.next())
        let unknown = try #require(await iterator.next())
        #expect(ready.name == "READY" && ready.sequence == 41)
        #expect(unknown.name == "FUTURE_EVENT" && unknown.sequence == 42)
        #expect(ready.droppedEvents(since: nil) == 0)
        #expect(unknown.droppedEvents(since: ready) == 0)

        try await f.advance(.seconds(8))
        try await socket.waitForWrites(4)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 42))
        try await socket.process(gatewayACK)

        async let first: Void = f.connection.shutdown()
        async let second: Void = f.connection.shutdown()
        _ = await (first, second)
        #expect(socket.closedWith == .shutdown)
        #expect(!socket.hasPendingWork)
        #expect(f.time.nextSleepDelay == nil)
        #expect(try await iterator.next() == nil)
        await #expect(throws: DiscordGatewayError.alreadyUsed) { try await f.connection.start() }
    }

    @Test func missingACKReconnectsAndResumesWithoutIdentifyBudget() async throws {
        let f = try GatewayFixture(remaining: 1)
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        try await f.advance(.seconds(2))
        try await first.waitForWrites(2)
        try await f.advance(.seconds(8))

        try await f.advance(firstBackoff)
        let resumed = try await f.handshake(socket: 1)
        #expect(first.closedWith == .retry)
        #expect(resumed.writes == [GatewayOutput(opcode: 6, sequence: 41, resumeIsValid: true)])
        #expect(f.discovery.calls == 1)
        #expect(f.sockets.paths.last == "wss://gateway-us-east1-b.discord.gg/?v=10&encoding=json")
        try await resumed.process(dispatch(42))
        try await resumed.process(dispatch(43, name: "RESUMED"))
        try await f.advance(.seconds(2))
        try await resumed.waitForWrites(2)
        #expect(resumed.writes.last == GatewayOutput(opcode: 1, sequence: 43))
        try await resumed.process(gatewayACK)

        await f.connection.shutdown()
        var iterator = events.makeAsyncIterator()
        #expect(try await iterator.next()?.name == "READY")
        #expect(try await iterator.next()?.name == "FUTURE_EVENT")
        #expect(try await iterator.next()?.name == "RESUMED")
        #expect(try await iterator.next() == nil)
        #expect(!f.sockets.overlap)
    }

    @Test func ACKsDoNotHideAnUnacknowledgedPeriodicHeartbeat() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(#"{"op":1}"#)
        try await socket.waitForWrites(2) // Urgent heartbeat before the first periodic one.
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(3)
        try await socket.process(gatewayACK) // Only the urgent request was acknowledged.
        try await f.advance(.seconds(8))
        try await f.waitForTimer(firstBackoff)
        #expect(socket.closedWith == .retry)
        await f.connection.shutdown()
    }

    @Test(arguments: [nil, 4000, 4001, 4002, 4005, 4008] as [Int?])
    func resumableClose(_ code: Int?) async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        try await first.process(dispatch(55))
        first.disconnect(code)

        try await f.advance(code == 4008 ? .seconds(60) : firstBackoff)
        let second = try await f.handshake(socket: 1)
        #expect(second.writes == [GatewayOutput(opcode: 6, sequence: 55, resumeIsValid: true)])
        #expect(f.discovery.calls == 1)
        await f.connection.shutdown()
    }

    @Test func reconnectBeforeHelloAndInterruptedReplay() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        first.inject(gatewayReconnect)

        // A server-directed reconnect resumes without waiting for a backoff timer.
        let second = try await f.sockets.socket(1)
        second.inject(gatewayReconnect) // Valid even before Hello.
        try await f.advance(.milliseconds(1250))
        let third = try await f.handshake(socket: 2)
        #expect(second.writes.isEmpty)
        #expect(third.writes == [GatewayOutput(opcode: 6, sequence: 41, resumeIsValid: true)])
        try await third.process(dispatch(44))
        third.inject(gatewayReconnect)

        try await f.advance(.milliseconds(2500))
        let fourth = try await f.handshake(socket: 3)
        #expect(fourth.writes == [GatewayOutput(opcode: 6, sequence: 44, resumeIsValid: true)])
        #expect(!f.sockets.overlap)
        await f.connection.shutdown()
    }

    @Test(arguments: [1000, 1001, 4003, 4007, 4009])
    func nonResumableClose(_ code: Int) async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        first.disconnect(code)

        try await f.advance(firstBackoff)
        try await f.advance(.milliseconds(4375)) // The Identify bucket has not reopened yet.
        let next = try await f.handshake(socket: 1)
        #expect(f.sockets.paths.first == f.sockets.paths.last)
        #expect(f.discovery.calls == 1)
        #expect(next.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        try await f.advance(.seconds(2))
        try await next.waitForWrites(2)
        #expect(next.writes.last == GatewayOutput(opcode: 1)) // No stale heartbeat sequence.
        await f.connection.shutdown()
    }

    @Test(arguments: [4004, 4010, 4011, 4012, 4013, 4014])
    func terminalClose(_ code: Int) async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let first = try await f.handshake()
        first.disconnect(code)

        var iterator = events.makeAsyncIterator()
        await #expect(throws: DiscordGatewayError.terminalClose(code: code)) {
            _ = try await iterator.next()
        }
        #expect(f.sockets.count == 1)
        #expect(f.time.nextSleepDelay == nil)
        await f.connection.shutdown()
    }

    @Test(arguments: [false, true])
    func invalidSession(_ resumable: Bool) async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake(heartbeatIntervalMilliseconds: 12_000)
        try await first.process(gatewayReady)
        first.inject(#"{"op":9,"d":\#(resumable)}"#)

        try await f.advance(.seconds(2))
        if !resumable { try await f.advance(.seconds(3)) }
        let next = try await f.handshake(socket: 1)
        let authentication = resumable
            ? GatewayOutput(opcode: 6, sequence: 41, resumeIsValid: true)
            : GatewayOutput(opcode: 2, identifyIsValid: true)
        #expect(next.writes == [authentication])
        #expect(f.discovery.calls == 1)
        await f.connection.shutdown()
    }

    @Test func invalidSessionTrueWithoutSessionCannotResume() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake(heartbeatIntervalMilliseconds: 12_000)
        first.inject(#"{"op":9,"d":true}"#)
        try await f.advance(.seconds(2))
        try await f.advance(.seconds(3))
        let next = try await f.handshake(socket: 1)
        #expect(next.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        await f.connection.shutdown()
    }

    @Test func duplicateStartsAndShutdownBeforeHello() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        await #expect(throws: DiscordGatewayError.alreadyUsed) { try await f.connection.start() }
        let other = f.client.makeGatewayConnection(intents: [.guilds, .guildMessages], environment: f.environment)
        await #expect(throws: DiscordGatewayError.connectionInUse) { try await other.start() }
        let first = try await f.sockets.socket(0)
        await f.connection.shutdown()
        #expect(first.writes.isEmpty)
        #expect(first.closedWith == .shutdown)
        #expect(f.time.nextSleepDelay == nil)

        _ = try await other.start()
        _ = try await f.handshake(socket: 1)
        await other.shutdown()
        #expect(!f.sockets.overlap)

        let unused = f.client.makeGatewayConnection(intents: [.guilds, .guildMessages], environment: f.environment)
        await unused.shutdown()
        await #expect(throws: DiscordGatewayError.alreadyUsed) { try await unused.start() }
    }

    @Test func cancellationDuringDiscovery() async throws {
        let f = try RESTFixture()
        let sockets = GatewaySocketFactory()
        let env = GatewayEnvironment(now: f.time.clock.now, sleep: f.time.clock.sleep, random: { 0.25 }, open: sockets.open)
        let connection = f.client.makeGatewayConnection(intents: [.guilds, .guildMessages], environment: env)
        let events = try await connection.start()
        try await f.waitForRequests(1)
        await connection.shutdown()
        var iterator = events.makeAsyncIterator()
        #expect(try await iterator.next() == nil)
        #expect(sockets.count == 0)
    }

    @Test func cancellationDuringStalledHeartbeatWrite() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        first.stallWrites()
        try await f.advance(.seconds(2))
        try await first.waitForWrites(2)
        await f.connection.shutdown()
        #expect(first.closedWith == .shutdown)
        #expect(!first.hasPendingWork)
        #expect(f.time.nextSleepDelay == nil)
        var iterator = events.makeAsyncIterator()
        #expect(try await iterator.next()?.name == "READY")
        #expect(try await iterator.next() == nil)
    }

    @Test func cancelDuringReconnectDelay() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let first = try await f.handshake()
        first.inject(gatewayReconnect)
        try await f.waitForTimer(firstBackoff)

        await f.connection.shutdown()
        #expect(first.closedWith == .retry)
        #expect(f.time.nextSleepDelay == nil)
        f.time.advance(by: .seconds(60))
        #expect(f.sockets.count == 1)
    }

    @Test func slowConsumerKeepsOnlyNewestWhileHeartbeatContinues() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        for sequence in 42...1041 { first.inject(dispatch(sequence)) }
        try await eventually { first.reads >= 1003 }
        try await f.advance(.seconds(2))
        try await first.waitForWrites(2)
        #expect(first.writes.last == GatewayOutput(opcode: 1, sequence: 1041))
        try await first.process(gatewayACK)
        await f.connection.shutdown()

        var retained: [Int64] = []
        var previous: DiscordGatewayEvent?
        var lost: UInt64 = 0
        for try await event in events {
            lost += event.droppedEvents(since: previous)
            previous = event
            retained.append(event.sequence)
            #expect(event.sessionIndex == 1)
        }
        #expect(retained == Array(786...1041))
        #expect(lost == 745)
    }
}
