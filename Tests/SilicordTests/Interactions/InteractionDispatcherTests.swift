import Foundation
import Synchronization
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct InteractionDispatcherTests {
    @Test func typedHandlersRespondWithoutAPublicEventConsumer() async throws {
        let fixture = try DispatcherFixture([interactionCallbackReply(), interactionReply(), interactionReply(), interactionReply()])
        let calls = Mutex<[String]>([])
        let handlers = DiscordInteractionHandlers(
            slash: { invocation, responder in
                calls.withLock { $0.append(invocation.command.name) }
                _ = try await responder.reply("Hello", visibility: .ephemeral)
            },
            user: { invocation, responder in
                calls.withLock { $0.append(invocation.targetID.description) }
                try await responder.deferReply()
            },
            message: { invocation, responder in
                calls.withLock { $0.append(invocation.targetID.description) }
                try await responder.deferReply(visibility: .ephemeral)
            },
            autocomplete: { invocation, responder in
                #expect(invocation.focusedOption.name == "query")
                try await responder.respond(with: .strings([.init(name: .init("Apple"), value: "apple")]))
            }
        )
        let run = fixture.start(plan: handlers.plan, observeDiagnostics: false)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        let requests = [
            defaultInteractionCommand,
            #"{"id":"401","name":"User","type":2,"target_id":"901"}"#,
            #"{"id":"402","name":"Message","type":3,"target_id":"902"}"#,
            DispatcherFixture.autocomplete,
        ]
        for (index, data) in requests.enumerated() {
            try await socket.process(fixture.frame(index + 42, type: index == 3 ? 4 : 2, data: data))
            try await fixture.waitForRequests(index + 1)
        }
        #expect(calls.withLock { $0 } == ["inspect", "901", "902"])
        try await fixture.checkCallback(0, sequence: 42, type: 4, flags: 64)
        try await fixture.checkCallback(1, sequence: 43, type: 5)
        try await fixture.checkCallback(2, sequence: 44, type: 5, flags: 64)
        try await fixture.checkCallback(3, sequence: 45, type: 8)
        await fixture.client.shutdown()
        try await run.value
        _ = try await fixture.client.rest.send(.get, to: DiscordRoute([.literal("gateway"), .literal("bot")]))
        await #expect(throws: DiscordGatewayError.alreadyUsed) { try await fixture.client.start() }
    }

    @Test func pendingWorkAndHandlersAreBoundedAndAutocompleteAndHeartbeatStillProgress() async throws {
        let fixture = try DispatcherFixture()
        let (gate, release) = AsyncStream<Void>.makeStream()
        let handled = Mutex<[InteractionID]>([])
        let handlers = DiscordInteractionHandlers(
            slash: { invocation, _ in
                handled.withLock { $0.append(invocation.interaction.id) }
                for await _ in gate {}
            },
            autocomplete: { _, responder in try await responder.respond(with: .empty) }
        )
        let run = fixture.start(
            configuration: .init(pendingCommands: 1, pendingAutocomplete: 1, pendingRejections: 1, commandWorkers: 1, autocompleteWorkers: 1),
            plan: handlers.plan
        )
        defer { run.cancel(); release.finish() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await eventually { handled.withLock { $0 } == [fixture.id(42)] }
        try await socket.process(fixture.frame(43)) // One pending command.
        try await socket.process(fixture.frame(44)) // Rejection worker.
        try await fixture.waitForRequests(1)
        try await socket.process(fixture.frame(45)) // One pending rejection.
        try await socket.process(fixture.frame(46)) // No space anywhere.
        try await fixture.waitFor(.missed, sequence: 46)
        try await socket.process(fixture.frame(47, type: 4, data: DispatcherFixture.autocomplete))
        try await fixture.waitForRequests(2)
        try await fixture.checkCallback(0, sequence: 44, type: 4, flags: 64, content: "This command is temporarily busy. Try again.")
        try await fixture.checkCallback(1, sequence: 47, type: 8)
        #expect(handled.withLock { $0 } == [fixture.id(42)])

        // Overflow the public Gateway buffer while nobody consumes it.
        for sequence in 48...350 { socket.inject(dispatch(sequence)) }
        try await eventually { socket.reads >= 312 }
        fixture.gateway.time.advance(by: .seconds(2))
        try await socket.waitForWrites(2)
        #expect(socket.writes.last == GatewayOutput(opcode: 1, sequence: 350))
        try await socket.process(gatewayACK)
        try await fixture.wire.release(0, with: interactionCallbackReply())
        try await fixture.wire.release(1, with: interactionReply())
        try await fixture.waitForRequests(3)
        try await fixture.checkCallback(2, sequence: 45, type: 4, flags: 64)
        await fixture.client.shutdown()
        try await run.value
        #expect(handled.withLock { $0 } == [fixture.id(42)])
        #expect(await fixture.wire.pendingCount == 0)
        #expect(!socket.hasPendingWork)
    }

    @Test func acknowledgmentHeadroomUsesFrameReceiptInsteadOfWorkerStart() async throws {
        let fixture = try DispatcherFixture([interactionReply(), interactionCallbackReply()])
        let (gate, release) = AsyncStream<Void>.makeStream()
        let handled = Mutex<[InteractionID]>([])
        let handlers = DiscordInteractionHandlers(acknowledgment: .deferReply(visibility: .ephemeral), slash: { invocation, _ in
            handled.withLock { $0.append(invocation.interaction.id) }
            for await _ in gate {}
        })
        let run = fixture.start(configuration: .init(commandWorkers: 1), plan: handlers.plan)
        defer { run.cancel(); release.finish() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await eventually { handled.withLock { $0 } == [fixture.id(42)] }
        try await socket.process(fixture.frame(43))
        fixture.gateway.time.advance(by: .milliseconds(1_600))
        release.finish()
        try await fixture.waitForRequests(2)
        try await fixture.waitFor(.expired, sequence: 43)
        let late = try await fixture.wire.request(1)
        #expect(late.urlRequest.timeoutInterval == 0.65)
        try await fixture.checkCallback(1, sequence: 43, type: 4, flags: 64)

        // A freshly received replay can already be too old by its Snowflake.
        try await socket.process(fixture.frame(44, createdAgo: 4))
        try await fixture.waitFor(.missed, sequence: 44)
        #expect(await fixture.wire.count == 2)
        #expect(handled.withLock { $0 } == [fixture.id(42)])
        run.cancel()
        await #expect(throws: CancellationError.self) { try await run.value }
    }

    @Test func replayAcrossResumeDoesNotRunAgainOrRegisterCommands() async throws {
        let fixture = try DispatcherFixture([interactionReply()])
        let (gate, release) = AsyncStream<Void>.makeStream()
        let handled = Mutex(0)
        let definition = DiscordApplicationCommandDefinition(.chatInput(description: .init("Inspect")), name: .init("inspect"))
        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [
            .slash(definition, handlers: [.init(acknowledgment: .deferReply(visibility: .channel)) { _, _, _ in
                handled.withLock { $0 += 1 }
                for await _ in gate {}
            }]),
        ])
        let prepared = try router.prepare(registrations: [.init(
            applicationID: DispatcherFixture.application, commandID: .init(rawValue: 400), scope: .global, name: "inspect", kind: .chatInput
        )])
        let run = fixture.start(applicationID: prepared.applicationID, plan: prepared.plan)
        defer { run.cancel(); release.finish() }
        let first = try await fixture.ready()
        try await first.process(fixture.frame(42))
        try await eventually { handled.withLock { $0 } == 1 }
        first.inject(gatewayReconnect)
        let second = try await fixture.gateway.handshake(socket: 1)
        #expect(second.writes.first == GatewayOutput(opcode: 6, sequence: 42, resumeIsValid: true))
        try await second.process(fixture.frame(43, identity: 42, token: secondaryResponseToken))
        try await second.process(dispatch(44, name: "RESUMED"))
        try await fixture.waitFor(.duplicate, sequence: 43)
        #expect(handled.withLock { $0 } == 1)
        #expect(await fixture.wire.count == 1)
        #expect(fixture.gateway.discovery.calls == 1)
        #expect(fixture.gateway.discovery.validRequest)
        release.finish()
        second.disconnect(4014)
        await #expect(throws: DiscordGatewayError.terminalClose(code: 4014)) { try await run.value }
        #expect(!second.hasPendingWork)
    }

    @Test func deduplicationIsBoundedExpiresAndIncludesApplicationIdentity() async throws {
        let fixture = try DispatcherFixture()
        let (diagnostics, reports) = AsyncStream<DiscordInteractionDiagnostic>.makeStream()
        let clock = fixture.gateway.time.clock
        let inbox = InteractionInbox(
            config: .init(deduplicationCapacity: 2, deduplicationWindow: .seconds(3)), clock: clock, diagnostics: reports
        )
        func receipt(_ sequence: Int, identity: Int, application: ApplicationID = DispatcherFixture.application) throws -> GatewayInteractionReceipt {
            try #require(decodedInteraction(
                fixture.frame(sequence, identity: identity, application: application), receivedAt: clock.now()
            ).interactionReceipt)
        }
        #expect(inbox.offer(try receipt(42, identity: 42)))
        #expect(!inbox.offer(try receipt(43, identity: 42)))
        #expect(inbox.offer(try receipt(44, identity: 42, application: .init(rawValue: 999))))
        #expect(!inbox.offer(try receipt(45, identity: 45)))
        fixture.gateway.time.advance(by: .milliseconds(2_999))
        #expect(!inbox.offer(try receipt(46, identity: 42)))
        fixture.gateway.time.advance(by: .milliseconds(1))
        #expect(inbox.offer(try receipt(47, identity: 42)))
        inbox.close()
        #expect(await inbox.next(in: .commands) == nil)
        #expect(!inbox.offer(try receipt(48, identity: 48)))

        reports.finish()
        var results: [DiscordInteractionDiagnostic.Kind] = []
        for await diagnostic in diagnostics { results.append(diagnostic.kind) }
        #expect(results == [.duplicate, .deduplicationFull, .missed, .duplicate])
    }

    @Test func retainedResponseLimitDoesNotConsumeReservedRejectionOrAutocompleteCapacity() async throws {
        let fixture = try DispatcherFixture([interactionCallbackReply(), interactionCallbackReply(), interactionReply()])
        let handled = Mutex<[InteractionID]>([])
        let handlers = DiscordInteractionHandlers(
            slash: { invocation, responder in
                handled.withLock { $0.append(invocation.interaction.id) }
                _ = try await responder.reply("OK")
            }, autocomplete: { _, responder in try await responder.respond(with: .empty) }
        )
        let run = fixture.start(configuration: .init(retainedCommands: 1, deduplicationWindow: .seconds(3)), plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await fixture.waitForRequests(1)
        try await socket.process(fixture.frame(43))
        try await fixture.waitFor(.overloaded, sequence: 43)
        try await fixture.waitForRequests(2)
        try await fixture.checkCallback(1, sequence: 43, type: 4, flags: 64)
        try await socket.process(fixture.frame(44, type: 4, data: DispatcherFixture.autocomplete))
        try await fixture.waitForRequests(3)
        try await fixture.checkCallback(2, sequence: 44, type: 8)
        #expect(handled.withLock { $0 } == [fixture.id(42)])

        // The response state protects the identity even after ingress deduplication expires.
        fixture.gateway.time.advance(by: .seconds(3))
        // Use the same ID and a newly received frame; this test clock deliberately freezes wall time.
        try await socket.process(fixture.frame(45, identity: 42, token: secondaryResponseToken))
        try await fixture.waitFor(.duplicate, sequence: 45)
        #expect(await fixture.wire.count == 3)
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func stalledWebhooksCannotOccupyCallbackSlots() async throws {
        let fixture = try DispatcherFixture([interactionCallbackReply()])
        let responder = Mutex<DiscordCommandResponder?>(nil)
        let handlers = DiscordInteractionHandlers(slash: { invocation, reply in
            if invocation.command.name == "inspect" {
                _ = try await reply.reply("Ready")
                responder.withLock { $0 = reply }
            } else {
                try await reply.deferReply()
            }
        })
        let run = fixture.start(configuration: .init(webhookOperations: 1), plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await eventually { responder.withLock { $0 } != nil }
        let capability = try #require(responder.withLock { $0 })
        let pending = Task { try await capability.original() }
        defer { pending.cancel() }
        try await fixture.waitForRequests(2)
        await #expect(throws: DiscordInteractionResponseError.overloaded) { try await capability.original() }
        try await socket.process(fixture.frame(43, data: #"{"id":"410","name":"second","type":1}"#))
        try await fixture.waitForRequests(3)
        try await fixture.checkCallback(2, sequence: 43, type: 5)
        await fixture.client.shutdown()
        try await run.value
        _ = await pending.result
        #expect(await fixture.wire.pendingCount == 0)
    }

    @Test func concurrentInitialResponsesShareOneSlotWhileAnotherCommandExecutes() async throws {
        let fixture = try DispatcherFixture()
        let (inspect, startInspection) = AsyncStream<Void>.makeStream()
        let sawInFlight = Mutex(false)
        let handlers = DiscordInteractionHandlers(slash: { invocation, responder in
            guard invocation.command.name == "inspect" else {
                try await responder.deferReply()
                return
            }
            async let initial: Void = responder.deferReply(visibility: .ephemeral)
            var iterator = inspect.makeAsyncIterator()
            _ = await iterator.next()
            await #expect(throws: DiscordInteractionResponseError.acknowledgmentInFlight) {
                try await responder.reply("Must not be sent")
            }
            sawInFlight.withLock { $0 = true }
            try await initial
        })
        let run = fixture.start(configuration: .init(commandWorkers: 2), plan: handlers.plan)
        defer { run.cancel(); startInspection.finish() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await fixture.waitForRequests(1)
        startInspection.yield(())
        try await eventually { sawInFlight.withLock { $0 } }
        try await socket.process(fixture.frame(43, data: #"{"id":"401","name":"other","type":1}"#))
        try await fixture.waitForRequests(2)
        try await fixture.checkCallback(0, sequence: 42, type: 5, flags: 64)
        try await fixture.checkCallback(1, sequence: 43, type: 5)
        try await fixture.wire.release(0, with: interactionReply())
        try await fixture.wire.release(1, with: interactionReply())
        await fixture.client.shutdown()
        try await run.value
        #expect(await fixture.wire.count == 2)
    }

    @Test(arguments: [false, true])
    func failedAutomaticDeferralNeverStartsTheHandlerAndNeverRepeatsAnAmbiguousCallback(ambiguous: Bool) async throws {
        let failed = try interactionReply(ambiguous ? 503 : 400, #"{"code":50035,"message":"\#(responseToken)"}"#)
        let fixture = try DispatcherFixture([failed, interactionCallbackReply()])
        let called = Mutex(false)
        let handlers = DiscordInteractionHandlers(acknowledgment: .deferReply(visibility: .ephemeral), slash: { _, _ in
            called.withLock { $0 = true }
        })
        let run = fixture.start(plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await fixture.waitFor(.deferralFailed, sequence: 42)
        if ambiguous {
            try await fixture.waitFor(.missed, sequence: 42)
        } else {
            try await fixture.waitForRequests(2)
            try await fixture.checkCallback(1, sequence: 42, type: 4, flags: 64)
        }
        #expect(await fixture.wire.count == (ambiguous ? 1 : 2))
        #expect(!called.withLock { $0 })
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func automaticDeferralSharesACKStateAndHandlerErrorCompletesTheLoadingResponse() async throws {
        let fixture = try DispatcherFixture([interactionReply(), interactionReply(200, interactionMessage())])
        let handlers = DiscordInteractionHandlers(acknowledgment: .deferReply(visibility: .ephemeral), slash: { _, responder in
            await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
                try await responder.reply("Not a second callback")
            }
            throw PrivateHandlerError(secret: responseToken)
        })
        let run = fixture.start(plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await fixture.waitForRequests(2)
        try await fixture.waitFor(.handlerFailed, sequence: 42)
        try await fixture.checkCallback(0, sequence: 42, type: 5, flags: 64)
        let edit = try await fixture.wire.request(1)
        try expectInteractionRequest(edit, method: "PATCH", path: "/webhooks/102/\(responseToken)/messages/@original",
            json: #"{"content":"This command failed.","allowed_mentions":{"parse":[]}}"#)
        expectRedacted(fixture.diagnostics.withLock { $0 }, markers: [responseToken])
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func handlerThrowAfterAnAmbiguousManualReplyCannotSendFallback() async throws {
        let fixture = try DispatcherFixture([interactionReply(502)])
        let handlers = DiscordInteractionHandlers(slash: { _, responder in
            _ = try await responder.reply("Only once")
        })
        let run = fixture.start(plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await fixture.waitFor(.handlerFailed, sequence: 42)
        try await fixture.waitFor(.missed, sequence: 42)
        #expect(await fixture.wire.count == 1)
        await fixture.client.shutdown()
        try await run.value
    }

    @Test(arguments: [false, true])
    func shutdownCancelsWorkersAndRevokesEscapedCapabilities(terminal: Bool) async throws {
        let fixture = try DispatcherFixture([interactionReply()])
        let responder = Mutex<DiscordCommandResponder?>(nil)
        let finished = Mutex(false)
        let handlers = DiscordInteractionHandlers(acknowledgment: .deferReply(visibility: .channel), slash: { _, reply in
            responder.withLock { $0 = reply }
            defer { finished.withLock { $0 = true } }
            try await Task.sleep(for: .seconds(300))
        })
        let run = fixture.start(plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42))
        try await eventually { responder.withLock { $0 } != nil }
        let escaped = try #require(responder.withLock { $0 })
        let pending = Task { try await escaped.original() }
        defer { pending.cancel() }
        try await fixture.waitForRequests(2)

        if terminal {
            socket.disconnect(4014)
            await #expect(throws: DiscordGatewayError.terminalClose(code: 4014)) { try await run.value }
        } else {
            run.cancel()
            await #expect(throws: CancellationError.self) { try await run.value }
        }
        #expect(finished.withLock { $0 })
        await #expect(throws: DiscordInteractionResponseError.unavailable) { try await escaped.original() }
        _ = await pending.result
        #expect(await fixture.wire.pendingCount == 0)
        #expect(fixture.gateway.time.nextSleepDelay == nil)
        #expect(!socket.hasPendingWork)
    }

    @Test func liveProbeIgnoresUnknownCommandsAndOtherChannelsBeforeAcknowledgment() async throws {
        let fixture = try DispatcherFixture([interactionReply()])
        let guild = GuildID(rawValue: 300)
        let channel = ChannelID(rawValue: 200)
        let command = ApplicationCommandID(rawValue: 400)
        let clock = fixture.gateway.time.clock
        let transport = InteractionHTTPTransport(clock: clock, exchange: fixture.wire.exchange)
        let handlers = DiscordInteractionHandlers(slash: { _, responder in try await responder.deferReply() })
        let run = Task {
            try await fixture.client.runInteractions(
                configuration: .init(), applicationID: DispatcherFixture.application, clock: clock, transport: transport,
                probe: (guild, channel, [command]), plan: handlers.plan
            )
        }
        defer { run.cancel() }
        let socket = try await fixture.ready()
        let guildCommand = #"{"id":"400","name":"inspect","type":1,"guild_id":"300"}"#
        let unknown = #"{"id":"401","name":"inspect","type":1,"guild_id":"300"}"#
        let otherChannel = guildInteractionSource.replacingOccurrences(of: "200", with: "201")
        try await socket.process(fixture.frame(42, data: guildCommand, source: otherChannel))
        try await socket.process(fixture.frame(43, data: unknown, source: guildInteractionSource))
        try await socket.process(fixture.frame(44, source: guildInteractionSource)) // The global ID has no guild registration.
        try await socket.process(fixture.frame(45, data: guildCommand, source: guildInteractionSource))
        try await fixture.waitForRequests(1)
        try await fixture.checkCallback(0, sequence: 45, type: 5)
        await fixture.client.shutdown()
        try await run.value
        #expect(await fixture.wire.count == 1)
    }

    @Test func publicObserverReturnShutsTheScopeDownWithoutConsumingEvents() async throws {
        let fixture = try GatewayFixture()
        let client = DiscordClient(rest: fixture.client, gateway: fixture.connection)
        await #expect(throws: DiscordInteractionExecutionError.invalidConfiguration) {
            try await client.withInteractions(.init(), configuration: .init(commandWorkers: Int.max))
        }
        try await client.withInteractions(.init()) { _ in }
        await #expect(throws: DiscordGatewayError.alreadyUsed) { try await client.start() }
        #expect(!fixture.sockets.overlap)
    }
}

private struct PrivateHandlerError: Error {
    let secret: String
}

final class DispatcherFixture: Sendable {
    static let application = ApplicationID(rawValue: 102)
    static let autocomplete = #"{"id":"400","name":"inspect","type":1,"options":[{"name":"query","type":3,"value":"a","focused":true}]}"#

    let gateway: GatewayFixture
    let client: DiscordClient
    let wire: InteractionWireFixture
    let diagnostics = Mutex<[DiscordInteractionDiagnostic]>([])

    init(_ responses: [InteractionHTTPExchange] = []) throws {
        gateway = try GatewayFixture()
        client = DiscordClient(rest: gateway.client, gateway: gateway.connection)
        wire = InteractionWireFixture(responses)
    }

    func start(
        configuration: DiscordInteractionConfiguration = .init(), applicationID: ApplicationID? = nil,
        plan: @escaping InteractionDispatcher.Planner, observeDiagnostics: Bool = true
    ) -> Task<Void, any Error> {
        let clock = gateway.time.clock
        let transport = InteractionHTTPTransport(clock: clock, exchange: wire.exchange)
        let observer: (@Sendable (DiscordInteractionSession) async throws -> Void)?
        if observeDiagnostics {
            observer = { [self] session in
                for await report in session.diagnostics { diagnostics.withLock { $0.append(report) } }
            }
        } else {
            observer = nil
        }
        return Task { [client] in
            try await client.runInteractions(
                configuration: configuration, applicationID: applicationID, clock: clock, transport: transport,
                observe: observer, plan: plan
            )
        }
    }

    func ready() async throws -> FixtureGatewaySocket {
        let socket = try await gateway.handshake()
        try await socket.process(gatewayReady)
        return socket
    }

    func id(_ index: Int, createdAgo: TimeInterval = 0) -> InteractionID {
        let ms = UInt64((gateway.time.clock.wallNow().timeIntervalSince1970 - createdAgo) * 1_000)
        return .init(rawValue: ((ms - 1_420_070_400_000) << 22) | UInt64(index))
    }

    func frame(
        _ sequence: Int, identity: Int? = nil, type: Int = 2, data: String = defaultInteractionCommand,
        source: String = dmInteractionSource, createdAgo: TimeInterval = 0,
        application: ApplicationID = DispatcherFixture.application, token: String = responseToken
    ) -> String {
        interactionDispatch(sequence: sequence, type: type, data: data, source: source, token: #""\#(token)""#)
            .replacingOccurrences(of: #""id":"101","application_id":"102""#,
                with: #""id":"\#(id(identity ?? sequence, createdAgo: createdAgo))","application_id":"\#(application)""#)
    }

    func waitForRequests(_ count: Int) async throws {
        try await eventually { await wire.count >= count }
    }

    func waitFor(_ kind: DiscordInteractionDiagnostic.Kind, sequence: Int64) async throws {
        try await eventually { diagnostics.withLock { $0.contains { $0.kind == kind && $0.sequence == sequence } } }
    }

    func checkCallback(
        _ index: Int, sequence: Int, type: Int, flags: Int? = nil, content: String? = nil
    ) async throws {
        let request = try await wire.request(index).urlRequest
        let expected = "/api/v10/interactions/\(id(sequence))/\(responseToken)/callback"
        let correctPath = request.url?.path == expected
        #expect(correctPath)
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)
        let object = try JSONDecoder().decode(DiscordGatewayObject.self, from: #require(request.httpBody))
        #expect(object.fields["type"] == .integer(Int64(type)))
        if flags != nil || content != nil {
            guard case .object(let data) = object.fields["data"] else { throw FixtureError.missingRequest }
            if let flags { #expect(data.fields["flags"] == .integer(Int64(flags))) }
            if let content { #expect(data.fields["content"] == .string(content)) }
        }
    }
}
