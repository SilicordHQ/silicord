import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayEventTests {
    @Test func typedIntentsPreserveFutureBitsInIdentify() async throws {
        let future = DiscordGatewayIntents(rawValue: 1 << 40)
        var intents: DiscordGatewayIntents = [.guilds, .guildMessages, .directMessages]
        intents.insert(future)
        intents.remove(.directMessages)
        #expect(intents.rawValue == (1 << 40) | (1 << 9) | 1)
        #expect(intents.contains(future))
        #expect(DiscordGatewayIntents.messageContent.rawValue == 1 << 15)
        #expect(DiscordGatewayIntents.guildMessagePolls.rawValue == 1 << 24)

        let f = try GatewayFixture(intents: intents)
        _ = try await f.connection.start()
        let socket = try await f.handshake()
        #expect(socket.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        await f.connection.shutdown()
    }

    @Test(arguments: [false, true])
    func messageCreateReusesCoreMessageAndDecodesGatewayContext(_ webhook: Bool) throws {
        let text = messageCreate(webhook: webhook)
        let payload = try decodePayload(text)
        guard case .messageCreate(let created) = payload else {
            Issue.record("Expected a typed message event.")
            return
        }
        #expect(created.message.id.rawValue == 111)
        #expect(created.message.channelID.rawValue == 222)
        #expect(created.message.content.isEmpty)
        #expect(created.message.timestamp.timeIntervalSince1970 > 0)
        #expect(created.message.editedTimestamp == nil)
        #expect(created.message.type == 955)
        #expect(created.mentionedUserIDs.map(\.rawValue) == [555])
        if webhook {
            #expect(created.message.author.id == .webhook(WebhookID(rawValue: 333)))
            #expect(created.guildID == GuildID(rawValue: 444))
            #expect(created.channelType == 99)
        } else {
            #expect(created.message.author.id == .user(UserID(rawValue: 333)))
            #expect(created.guildID == nil)
            #expect(created.channelType == nil)
        }
    }

    @Test func readyDecodesPublicFieldsAndResumedDiscardsTrace() throws {
        guard case .ready(let ready) = try decodePayload(gatewayReady),
              case .resumed(let resumed) = try decodePayload(dispatch(42, name: "RESUMED")) else {
            Issue.record("Expected typed session events.")
            return
        }
        #expect(ready.version == 10)
        #expect(ready.user.id.rawValue == 123)
        #expect(ready.user.isBot == true)
        #expect(ready.user.avatar == nil)
        #expect(ready.guildIDs.map(\.rawValue) == [456])
        #expect(ready.applicationID.rawValue == 789)
        #expect(resumed == DiscordGatewayResumed())
        #expect(try decodePayload(#"{"op":0,"s":42,"t":"RESUMED","d":null}"#) == .resumed(resumed))
    }

    @Test func unknownPayloadPreservesExactIntegersAndHasASizeLimit() throws {
        struct Future: Decodable { let integer: UInt64 }
        let small = #"{"op":0,"s":44,"t":"FUTURE_EVENT","d":{"integer":18446744073709551615}}"#
        guard case .unknown(let body?) = try decodePayload(small) else {
            Issue.record("Expected a retained unknown event.")
            return
        }
        #expect(try body.decode(Future.self).integer == UInt64.max)
        #expect(throws: DiscordGatewayUnknownPayload.DecodeError.incompatiblePayload) { try body.decode(Bool.self) }

        let null = #"{"op":0,"s":45,"t":"FUTURE_EVENT","d":null}"#
        if case .unknown(let body?) = try decodePayload(null) {
            #expect(try body.decode(Int?.self) == nil)
        } else {
            Issue.record("Expected an explicit JSON null.")
        }

        // The cap covers the full envelope, not only the d field.
        let padding = String(repeating: " ", count: 64 * 1024 - small.utf8.count)
        guard case .unknown(.some) = try decodePayload(small + padding),
              case .dispatch(let oversized) = try GatewayPayload.decode(small + padding + " ") else {
            Issue.record("Expected unknown dispatches at the retention boundary.")
            return
        }
        #expect(oversized.name == "FUTURE_EVENT")
        #expect(oversized.sequence == 44)
        #expect(oversized.payload == .unknown(nil))
    }

    @Test func malformedKnownPayloadsDoNotFallBackToRawBytes() throws {
        #expect(try decodePayload(#"{"op":0,"s":42,"t":"MESSAGE_CREATE","d":{"id":[]}}"#) == .malformed)
        #expect(try decodePayload(#"{"op":0,"s":42,"t":"RESUMED","d":[0]}"#) == .malformed)
        #expect(try decodePayload(gatewayReady.replacingOccurrences(of: #""v":10"#, with: #""v":null"#)) == .malformed)
    }

    @Test func malformedMessageAdvancesTheResumeCursorWithoutRestarting() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        try await socket.process(dispatch(42, name: "MESSAGE_CREATE"))
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(2)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 42))
        try await socket.process(gatewayACK)
        socket.inject(gatewayReconnect)
        let second = try await f.handshake(socket: 1)
        #expect(second.writes == [GatewayOutput(opcode: 6, sequence: 42, resumeIsValid: true)])
        try await second.process(dispatch(43, name: "RESUMED"))

        await f.connection.shutdown()
        var iterator = events.makeAsyncIterator()
        let ready = try #require(await iterator.next())
        let malformed = try #require(await iterator.next())
        let resumed = try #require(await iterator.next())
        #expect(malformed.payload == .malformed)
        #expect(malformed.droppedEvents(since: ready) == 0)
        #expect(resumed.payload == .resumed(DiscordGatewayResumed()))
        #expect(resumed.sessionIndex == ready.sessionIndex)
    }

    @Test func localOverflowAndNewSessionAreObservableEvenWhenTheNewReadyIsDropped() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        var iterator = events.makeAsyncIterator()
        let firstReady = try #require(await iterator.next())
        first.disconnect(4009)

        try await f.advance(firstBackoff)
        try await f.advance(.milliseconds(4375))
        let second = try await f.handshake(socket: 1)
        try await second.process(readyDispatch(sequence: 1))
        for sequence in 2...260 {
            if sequence.isMultiple(of: 2) {
                second.inject(dispatch(sequence))
            } else {
                second.inject(#"{"op":0,"s":\#(sequence),"t":"MESSAGE_DELETE","d":{"id":"111","channel_id":"222"}}"#)
            }
        }
        try await eventually { second.reads == 262 }
        await f.connection.shutdown()

        let surviving = try #require(await iterator.next())
        #expect(firstReady.sessionIndex == 1)
        #expect(surviving.sessionIndex == 2)
        guard case .messageDelete(let deleted) = surviving.payload else {
            Issue.record("Expected a typed event from the fresh session.")
            return
        }
        #expect(deleted.id == MessageID(rawValue: 111))
        #expect(surviving.sequence == 5)
        #expect(surviving.droppedEvents(since: firstReady) == 4)
        let next = try #require(await iterator.next())
        #expect(next.name == "FUTURE_EVENT")
        #expect(next.droppedEvents(since: surviving) == 0)
    }

    @Test func payloadDiagnosticsOmitSecrets() throws {
        let secret = "fixture-session-private"
        let fields = [
            try decodePayload(gatewayReady),
            try decodePayload(gatewayReady.replacingOccurrences(of: #""v":10"#, with: #""v":null"#)),
            try decodePayload(#"{"op":0,"s":90,"t":"FUTURE","d":"\#(secret)"}"#),
            try decodePayload(messageCreate(webhook: false, content: secret)),
        ]
        for payload in fields {
            var reflection = ""
            dump(payload, to: &reflection)
            let safe = !reflection.contains(secret) && !String(describing: payload).contains(secret)
                && !String(reflecting: payload).contains(secret) && !reflection.contains("resume_gateway_url")
            #expect(safe)
        }
    }

    @Test func smokeProbeReportsOnlyMatchedACKsAndNeverReconnects() async throws {
        let f = try GatewayFixture(intents: [])
        let probe = try await f.connection.startProbe()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        try await socket.process(gatewayACK) // No heartbeat was outstanding.
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(2)
        try await socket.process(gatewayACK)
        socket.inject(gatewayReconnect)
        var acks = probe.heartbeatAcknowledgments.makeAsyncIterator()
        #expect(await acks.next() != nil)
        #expect(await acks.next() == nil)
        #expect(f.sockets.count == 1)
        #expect(f.time.nextSleepDelay == nil)
        await f.connection.shutdown()
    }

    private func decodePayload(_ text: String) throws -> DiscordGatewayEvent.Payload {
        guard let decoded = try? GatewayPayload.decode(text), case .dispatch(let dispatch) = decoded else {
            throw FixtureError.missingRequest
        }
        return dispatch.payload
    }

    private func messageCreate(webhook: Bool, content: String = "") -> String {
        let guildFields = webhook ? #""guild_id":"444","channel_type":99,"webhook_id":"333","# : ""
        return """
        {"op":0,"s":42,"t":"MESSAGE_CREATE","d":{\(guildFields)"id":"111","channel_id":"222",
        "author":{"id":"333","username":"fixture-author","avatar":null},"content":"\(content)",
        "timestamp":"2026-12-27T09:30:00.010+00:00","edited_timestamp":null,
        "type":955,"pinned":false,"tts":false,"mention_everyone":false,
        "mentions":[{"id":"555","member":{"roles":[]}}]}}
        """
    }
}
