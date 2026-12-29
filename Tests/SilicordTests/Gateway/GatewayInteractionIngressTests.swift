import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayInteractionIngressTests {
    @Test func stalledConsumersDoNotBlockDispatchesHeartbeatsOrBoundedAdmission() async throws {
        let handoff = GatewayInteractionIngress.makeStream(capacity: 1)
        let f = try GatewayFixture(interactionIngress: handoff.ingress)
        let events = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        var eventsIterator = events.makeAsyncIterator()
        let ready = try #require(await eventsIterator.next())

        let reads = socket.reads
        let receivedAt = f.environment.now()
        for sequence in 42..<312 {
            socket.inject(#"{"op":0,"s":\#(sequence),"t":"GUILD_UPDATE","d":{"id":"456","name":"Fixture"}}"#)
        }
        socket.inject(interactionDispatch(sequence: 312))
        socket.inject(interactionDispatch(sequence: 313, token: #""synthetic-rejected__017_U4LA""#))
        for sequence in 314...593 {
            socket.inject(#"{"op":0,"s":\#(sequence),"t":"CHANNEL_UPDATE","d":{"id":"700","type":0}}"#)
        }
        try await eventually { socket.reads == reads + 552 }

        // Neither stream has a waiting consumer. The public buffer has already lost both observations.
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(2)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 593))
        try await socket.process(gatewayACK)
        try await f.advance(.seconds(8))
        try await socket.waitForWrites(3)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 593))
        try await socket.process(gatewayACK)
        await f.connection.shutdown()

        var receipts = handoff.receipts.makeAsyncIterator()
        let admission = try #require(await receipts.next())
        #expect(admission.sequence == 312)
        #expect(admission.receivedAt == receivedAt)
        #expect(admission.receivedAt < f.environment.now())
        let receivedOriginalCredential = admission.token == interactionTokenMarker
        #expect(receivedOriginalCredential)
        expectRedacted(admission, markers: [interactionTokenMarker])
        #expect(await receipts.next() == nil)
        #expect(!handoff.ingress.offer(admission))

        var previous = ready
        for sequence in 338...593 {
            let event = try #require(await eventsIterator.next())
            #expect(event.sequence == Int64(sequence))
            #expect(event.deliveryIndex == UInt64(sequence - 40))
            #expect(event.sessionIndex == ready.sessionIndex)
            #expect(event.droppedEvents(since: previous) == (sequence == 338 ? 296 : 0))
            guard case .channelUpdate(let channel) = event.payload else {
                Issue.record("Expected a typed channel update in the public buffer.")
                return
            }
            #expect(channel.id == ChannelID(rawValue: 700))
            previous = event
        }
        #expect(try await eventsIterator.next() == nil)
        #expect(f.sockets.count == 1)
        #expect(!f.sockets.overlap)
        #expect(!socket.hasPendingWork)
        #expect(f.time.nextSleepDelay == nil)
    }

    @Test func rejectingAReceiptDoesNotDropItsObservationAndCapacityIsReusable() async throws {
        let handoff = GatewayInteractionIngress.makeStream(capacity: 1)
        let f = try GatewayFixture(interactionIngress: handoff.ingress)
        let events = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        try await socket.process(interactionDispatch(sequence: 42))
        try await socket.process(interactionDispatch(sequence: 43))

        var receipts = handoff.receipts.makeAsyncIterator()
        #expect(await receipts.next()?.sequence == 42)
        try await socket.process(interactionDispatch(sequence: 44))
        await f.connection.shutdown()
        #expect(await receipts.next()?.sequence == 44)
        #expect(await receipts.next() == nil)

        var iterator = events.makeAsyncIterator()
        #expect(try await iterator.next()?.name == "READY")
        for sequence in 42...44 {
            let event = try #require(await iterator.next())
            #expect(event.sequence == Int64(sequence))
            guard case .interactionCreate(.slashCommand) = event.payload else {
                Issue.record("Expected a typed observation regardless of private admission.")
                return
            }
        }
        #expect(try await iterator.next() == nil)
    }

    @Test func anAbandonedPublicStreamDoesNotPreventPrivateAdmission() async throws {
        let handoff = GatewayInteractionIngress.makeStream(capacity: 1)
        let f = try GatewayFixture(interactionIngress: handoff.ingress)
        _ = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        try await f.advance(.seconds(2))
        try await socket.waitForWrites(2)
        try await socket.process(gatewayACK)
        let receivedAt = f.environment.now()
        try await socket.process(interactionDispatch())
        try await f.advance(.seconds(8))
        try await socket.waitForWrites(3)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 42))
        try await socket.process(gatewayACK)
        await f.connection.shutdown()

        var receipts = handoff.receipts.makeAsyncIterator()
        let admission = try #require(await receipts.next())
        #expect(admission.receivedAt == receivedAt)
        #expect(admission.sequence == 42)
        #expect(await receipts.next() == nil)
    }

    @Test func replayAdmitsInteractionsAndAdvancesTheCursorAcrossRedactedVariants() async throws {
        let handoff = GatewayInteractionIngress.makeStream(capacity: 3)
        let f = try GatewayFixture(interactionIngress: handoff.ingress)
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        try await first.process(interactionDispatch(sequence: 42))
        try await first.process(interactionDispatch(sequence: 43, type: 95))
        try await first.process(interactionDispatch(sequence: 44, data: "null"))
        first.inject(gatewayReconnect)

        let resumed = try await f.handshake(socket: 1)
        #expect(resumed.writes == [GatewayOutput(opcode: 6, sequence: 44, resumeIsValid: true)])
        let sample = f.environment.now()
        try await resumed.process(interactionDispatch(sequence: 45, token: #""synthetic-replay__017_P5ZV""#))
        try await resumed.process(#"{"op":0,"s":46,"t":"INTERACTION_CREATE"}"#)
        try await f.advance(.seconds(2))
        try await resumed.waitForWrites(2)
        #expect(resumed.writes.last == GatewayOutput(opcode: 1, sequence: 46))
        try await resumed.process(gatewayACK)
        try await resumed.process(dispatch(47, name: "RESUMED"))
        let replayReads = resumed.reads
        resumed.inject(interactionDispatch(sequence: 44, token: #""synthetic-regressed__017_Y4T8""#))
        try await eventually { resumed.closedWith == .retry }
        #expect(resumed.reads == replayReads)
        #expect(!f.sockets.overlap)
        await f.connection.shutdown()

        var receipts = handoff.receipts.makeAsyncIterator()
        let firstReceipt = try #require(await receipts.next())
        let replayed = try #require(await receipts.next())
        #expect(firstReceipt.sequence == 42)
        #expect(replayed.sequence == 45)
        #expect(replayed.receivedAt == sample)
        #expect(await receipts.next() == nil)

        var iterator = events.makeAsyncIterator()
        let ready = try #require(await iterator.next())
        var received: [DiscordGatewayEvent] = [ready]
        while let event = try await iterator.next() { received.append(event) }
        #expect(received.map(\.sequence) == [41, 42, 43, 44, 45, 46, 47])
        #expect(received.map(\.deliveryIndex) == [1, 2, 3, 4, 5, 6, 7])
        #expect(received.allSatisfy { $0.sessionIndex == ready.sessionIndex })
        guard case .interactionCreate(.slashCommand) = received.first(where: { $0.sequence == 42 })?.payload,
              case .interactionCreate(.unsupported) = received.first(where: { $0.sequence == 43 })?.payload,
              case .interactionCreate(.malformed) = received.first(where: { $0.sequence == 44 })?.payload,
              case .interactionCreate(.slashCommand) = received.first(where: { $0.sequence == 45 })?.payload,
              case .interactionCreate(.malformed) = received.first(where: { $0.sequence == 46 })?.payload,
              case .resumed = received.last?.payload else {
            Issue.record("Expected typed replay in sequence, including unsupported and malformed interactions.")
            return
        }
        for event in received {
            expectRedacted(event, markers: [interactionTokenMarker, "synthetic-replay__017_P5ZV"])
            expectRedacted(event.payload, markers: [interactionTokenMarker, "synthetic-replay__017_P5ZV"])
        }
    }

    @Test func secureDispatchClassificationAndErrorsNeverRetainWireBodies() throws {
        let unknown = "synthetic-future__017_FH3R"
        let malformed = "synthetic-malformed__017_WK8M"
        let frameError = "synthetic-invalid-frame__017_H4VE"
        let markerSet = [interactionTokenMarker, unknown, malformed, frameError]
        let now = ContinuousClock().now
        let futureToken = #""\#(unknown)""#
        let futureCommand = #"{"id":"400","name":"future","type":138,"token":"\#(unknown)"}"#
        let future = [
            interactionDispatch(type: 1, token: futureToken),
            interactionDispatch(type: 3, data: #"{"custom_id":"id","token":"\#(unknown)"}"#, token: futureToken),
            interactionDispatch(type: 5, token: futureToken),
            interactionDispatch(type: 90, data: "null", token: futureToken),
            interactionDispatch(version: 2, token: futureToken),
            interactionDispatch(data: futureCommand, token: futureToken),
            interactionDispatch(data: #"{"id":"400","name":"entry","type":4}"#, token: futureToken),
        ]
        for frame in future {
            let decoded = try decodedInteraction(frame, receivedAt: now)
            guard case .interactionCreate(.unsupported(let header)) = decoded.payload else {
                Issue.record("An unsupported interaction reached the generic dispatch fallback.")
                return
            }
            #expect(header.id == InteractionID("101"))
            #expect(header.applicationID == ApplicationID("102"))
            #expect(header.type != nil)
            #expect(decoded.interactionReceipt == nil)
            expectRedacted(decoded.payload, markers: markerSet)
            expectRedacted(decoded, markers: markerSet)
        }
        let decodedFutureCommand = try decodedInteraction(interactionDispatch(data: futureCommand), receivedAt: now)
        guard case .interactionCreate(.unsupported(let header)) = decodedFutureCommand.payload else {
            Issue.record("Expected an unsupported command type.")
            return
        }
        #expect(header.commandID == ApplicationCommandID("400"))
        #expect(header.commandType == 138)

        let bad = [
            #"{"op":0,"s":42,"t":"\u0049NTERACTION_CREATE","d":{"token":"\#(malformed)","type":"bad"}}"#,
            #"{"op":0,"s":42,"t":"INTERACTION_CREATE","token":"\#(malformed)"}"#,
            #"{"op":0,"s":42,"t":"INTERACTION_CREATE","d":"\#(malformed)"}"#,
            interactionDispatch(data: "null", token: #""\#(malformed)""#),
            interactionDispatch(data: #"{"id":"400","name":"x","type":2}"#, token: #""\#(malformed)""#),
            interactionDispatch(token: #"{"token":"\#(malformed)"}"#),
            interactionDispatch(token: #""""#),
            interactionDispatch().replacingOccurrences(of: #""token":"\#(interactionTokenMarker)","#, with: ""),
        ]
        for frame in bad {
            let decoded = try decodedInteraction(frame, receivedAt: now)
            #expect(decoded.name == "INTERACTION_CREATE")
            guard case .interactionCreate(.malformed) = decoded.payload else {
                Issue.record("A malformed interaction reached the generic dispatch fallback.")
                return
            }
            #expect(decoded.interactionReceipt == nil)
            expectRedacted(decoded.payload, markers: markerSet)
            expectRedacted(decoded, markers: markerSet)
        }

        let invalidFrames = [
            #"{"op":0,"s":"\#(frameError)","t":"INTERACTION_CREATE","d":{"token":"\#(frameError)"}}"#,
            #"{"op":0,"s":42,"t":"INTERACTION_CREATE","d":{"token":"\#(frameError)"},"#,
        ]
        for frame in invalidFrames {
            do {
                _ = try GatewayPayload.decode(frame, interactionReceivedAt: now)
                Issue.record("Expected a malformed Gateway frame.")
            } catch {
                #expect(error == .malformed)
                expectRedacted(error, markers: markerSet)
                let safeLocalization = !error.localizedDescription.contains(frameError)
                #expect(safeLocalization)
            }
        }

        let supportedFrame = interactionDispatch()
        expectRedacted(GatewayFrame.text(supportedFrame), markers: markerSet)
        let valid = try decodedInteraction(supportedFrame, receivedAt: now)
        let receipt = try #require(valid.interactionReceipt)
        #expect(receipt.receivedAt == now)
        #expect(valid.payload == .interactionCreate(receipt.observation))
        expectRedacted(valid.payload, markers: markerSet)
        expectRedacted(valid, markers: markerSet)
        expectRedacted(receipt, markers: markerSet)
    }

    @Test func publicConnectionWithoutAnIngressStillDeliversAQualifiedObservation() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let socket = try await f.handshake()
        try await socket.process(gatewayReady)
        try await socket.process(interactionDispatch())
        await f.connection.shutdown()
        var iterator = events.makeAsyncIterator()
        let ready = try #require(await iterator.next())
        let interaction = try #require(await iterator.next())
        guard case .interactionCreate(.slashCommand(let invocation)) = interaction.payload else {
            Issue.record("Expected a public slash command observation.")
            return
        }
        #expect(invocation.interaction.caller.id == UserID("111"))
        #expect(interaction.deliveryIndex == 2)
        #expect(interaction.sequence == 42)
        #expect(interaction.sessionIndex == ready.sessionIndex)
        expectRedacted(interaction, markers: [interactionTokenMarker])
        expectRedacted(interaction.payload, markers: [interactionTokenMarker])
        expectRedacted(invocation, markers: [interactionTokenMarker])
        #expect(try await iterator.next() == nil)
    }
}
