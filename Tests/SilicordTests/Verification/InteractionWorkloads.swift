import Foundation
import Synchronization
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(3)), .enabled(if: ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"]?.hasPrefix("interaction-") == true))
struct InteractionWorkloads {
    private let clock = ContinuousClock()
    private typealias Metrics = ReleaseWorkloads

    @Test func run() async throws {
        switch ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"] {
        case "interaction-decode": try decode()
        case "interaction-encode": try encode()
        case "interaction-route": try route()
        case "interaction-ack":
            for run in 0...5 { try await acknowledge(count: run == 0 ? 32 : 512, report: run > 0) }
        case "interaction-dispatch", "interaction-mixed", "interaction-guild-mixed":
            let mode = ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"]
            for run in 0...5 {
                try await dispatch(waves: run == 0 ? 4 : 64, mixed: mode != "interaction-dispatch",
                                   resourceMixed: mode == "interaction-guild-mixed", report: run > 0)
            }
        case "interaction-idle":
            for _ in 0..<3 { try await idle() }
        case "interaction-resources": try await resources()
        default: Issue.record("Unknown interaction workload")
        }
    }

    private static let slash = """
    {"id":"400","name":"inspect","type":1,"options":[{"name":"tools","type":2,"options":[
      {"name":"search","type":1,"options":[{"name":"count","type":4,"value":3},{"name":"query","type":3,"value":"apple"}]}
    ]}]}
    """
    private static let auto = """
    {"id":"400","name":"inspect","type":1,"options":[{"name":"tools","type":2,"options":[
      {"name":"search","type":1,"options":[{"name":"query","type":3,"value":"ap","focused":true}]}
    ]}]}
    """

    private func definition() -> DiscordApplicationCommandDefinition {
        let search = DiscordSubcommand(name: .init("search"), description: .init("Find results"), arguments: [
            .init(.integer(min: 1, max: 5), name: .init("count"), description: .init("Match count"), isRequired: true),
            .init(.string(maxLength: 20, suggestions: .autocomplete), name: .init("query"), description: .init("Search term")),
        ])
        return .init(.chatInput(description: .init("Inspect records", localizations: ["fr": "Examiner"]), options: .branches([
            .group(name: .init("tools"), description: .init("Tools"), subcommands: [search]),
            .subcommand(.init(name: .init("help"), description: .init("Help"))),
        ])), name: .init("inspect"))
    }

    private func router(_ handlers: DiscordInteractionHandlers = .init()) throws -> DiscordPreparedCommandRouter {
        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [
            .slash(definition(), handlers: [
                .init(path: ["tools", "search"], autocomplete: ["query": { invocation, _, responder in
                    try await handlers.autocomplete?(invocation, responder)
                }]) { invocation, _, responder in
                    try await handlers.slash?(invocation, responder)
                },
                .init(path: ["help"]) { _, _, _ in },
            ]),
        ])
        return try router.prepare(registrations: [
            .init(applicationID: DispatcherFixture.application, commandID: .init(rawValue: 400), scope: .global,
                  name: "inspect", kind: .chatInput),
        ])
    }

    private func decode() throws {
        let frames = [
            interactionDispatch(data: Self.slash, source: guildInteractionSource),
            interactionDispatch(type: 4, data: Self.auto),
            interactionDispatch(data: #"{"id":"401","name":"User","type":2,"target_id":"901","resolved":{"users":{"901":{"id":"901","username":"fixture","discriminator":"0"}}}}"#),
            interactionDispatch(data: #"{"id":"402","name":"Message","type":3,"target_id":"902"}"#),
        ]
        let receivedAt = clock.now
        let sizes = frames.map { String($0.utf8.count) }.joined(separator: "/")
        for run in 0...5 {
            try Metrics().measureBatches("interaction-decode-\(sizes)B", batches: run == 0 ? 8 : 128, size: 128, report: run > 0) {
                var checksum: UInt64 = 0
                for index in 0..<128 {
                    guard case .dispatch(let dispatch) = try GatewayPayload.decode(frames[index % frames.count], interactionReceivedAt: receivedAt),
                          let receipt = dispatch.interactionReceipt, let identity = receipt.identity else { throw FixtureError.missingRequest }
                    checksum &+= identity.command.id.rawValue
                }
                return checksum
            }
        }
    }

    private func encode() throws {
        let definition = definition()
        for run in 0...5 {
            try Metrics().measureBatches("interaction-command-validate-encode", batches: run == 0 ? 4 : 64, size: 128, report: run > 0) {
                var checksum: UInt64 = 0
                for _ in 0..<128 {
                    let request = try DiscordRequestBody.json(CommandWrite(definition, scope: .guild(.init(rawValue: 300))))
                    checksum &+= UInt64(request.data.count)
                }
                return checksum
            }
        }
    }

    private func route() throws {
        let router = try router()
        let observations = try [
            interactionDispatch(data: Self.slash), interactionDispatch(type: 4, data: Self.auto),
        ].map { frame in
            let dispatch = try decodedInteraction(frame)
            guard case .interactionCreate(let observation) = dispatch.payload else { throw FixtureError.missingRequest }
            return observation
        }
        for run in 0...5 {
            try Metrics().measureBatches("interaction-prepared-route", batches: run == 0 ? 8 : 128, size: 256, report: run > 0) {
                var checksum: UInt64 = 0
                for index in 0..<256 {
                    switch try router.plan(for: observations[index % observations.count]) {
                    case .command: checksum &+= 1
                    case .autocomplete: checksum &+= 2
                    }
                }
                return checksum
            }
        }
    }

    private func acknowledge(count: Int, report: Bool) async throws {
        let fixture = InteractionResponseFixture(Array(repeating: try interactionReply(), count: count))
        let receipts = try (1...count).map { try fixture.receipt(index: UInt64($0)) }
        var confirmed: [Double] = []
        var guards: [Double] = []
        let start = clock.now
        for (index, original) in receipts.enumerated() {
            if index.isMultiple(of: 32), index != 0 {
                // Keep a fresh receipt budget and advance the limiter's synthetic start window.
                fixture.time.advance(by: .seconds(1))
            }
            let receipt = GatewayInteractionReceipt(
                observation: original.observation, receivedAt: fixture.time.clock.now(), sequence: original.sequence, token: responseToken
            )
            let begin = clock.now
            guard case .command(let responder) = try await fixture.runtime.capability(for: receipt) else {
                throw FixtureError.missingRequest
            }
            try await responder.deferReply()
            confirmed.append(Metrics.seconds(begin.duration(to: clock.now)))
            let guardStart = clock.now
            do {
                try await responder.deferReply()
                throw FixtureError.missingRequest
            } catch DiscordInteractionResponseError.alreadyAcknowledged {
                guards.append(Metrics.seconds(guardStart.duration(to: clock.now)))
            }
        }
        try #require(await fixture.wire.count == count)
        if report {
            Metrics.report("interaction-ack-fixture-roundtrip", count: count, since: start, latencies: confirmed)
            let sorted = guards.sorted()
            print("interaction-ack-duplicate-guard n=\(count) p50us=\(sorted[(count - 1) / 2] * 1_000_000) "
                  + "p95us=\(sorted[(count - 1) * 95 / 100] * 1_000_000)")
        }
        await fixture.runtime.shutdown()
    }

    private enum Sample: Sendable {
        case handler(start: ContinuousClock.Instant, finish: ContinuousClock.Instant)
        case ordinary(ContinuousClock.Instant)
    }

    private func dispatch(waves: Int, mixed: Bool, resourceMixed: Bool, report: Bool) async throws {
        let interactionsPerWave = 16
        let count = waves * interactionsPerWave
        let fixture = try DispatcherFixture(Array(repeating: try interactionReply(), count: count))
        let time = fixture.gateway.time
        let clock = self.clock
        let (samples, measured) = AsyncStream<Sample>.makeStream(bufferingPolicy: .bufferingOldest(64))
        let router = try router(.init(
            slash: { _, reply in
                let start = clock.now
                try await reply.deferReply()
                measured.yield(.handler(start: start, finish: clock.now))
            },
            autocomplete: { _, reply in
                let start = clock.now
                try await reply.respond(with: .empty)
                measured.yield(.handler(start: start, finish: clock.now))
            }
        ))
        let frames = (0..<waves).map { wave -> [String] in
            var frames: [String] = []
            var sequence = 42 + wave * (mixed ? 48 : 16)
            for index in 0..<interactionsPerWave {
                if mixed {
                    frames.append(#"{"op":0,"s":\#(sequence),"t":"MESSAGE_CREATE","d":\#(Metrics.message)}"#)
                    if resourceMixed {
                        let resource = GuildResourceWorkloads.resourceEvents
                        let (name, body) = resource[(wave * interactionsPerWave + index) % resource.count]
                        frames.append(GuildResourceWorkloads.frame(sequence: sequence + 1, name, body))
                    } else {
                        frames.append(dispatchEvent(sequence + 1))
                    }
                    sequence += 2
                }
                let isAuto = index.isMultiple(of: 4)
                frames.append(fixture.frame(sequence, type: isAuto ? 4 : 2, data: isAuto ? Self.auto : Self.slash))
                sequence += 1
            }
            return frames
        }
        let transport = InteractionHTTPTransport(clock: time.clock, exchange: fixture.wire.exchange)
        let observer: (@Sendable (DiscordInteractionSession) async throws -> Void)?
        if mixed {
            observer = { session in
                for try await event in session.events {
                    if case .messageCreate = event.payload { measured.yield(.ordinary(clock.now)) }
                }
            }
        } else {
            observer = nil
        }
        let run = Task {
            defer { measured.finish() }
            try await fixture.client.runInteractions(configuration: .init(), applicationID: router.applicationID,
                clock: time.clock, transport: transport, observe: observer, plan: router.plan
            )
        }
        defer { run.cancel() }
        let socket = try await fixture.gateway.handshake(heartbeatIntervalMilliseconds: 3_600_000)
        try await socket.process(gatewayReady)
        var iterator = samples.makeAsyncIterator()
        var delivery: [Double] = []
        var http: [Double] = []
        var ordinary: [Double] = []
        let cpuBefore = Metrics.cpuTime(Metrics.usage())
        let begin = clock.now
        for (wave, frames) in frames.enumerated() {
            let sentAt = clock.now
            for frame in frames { socket.inject(frame) }
            for _ in 0..<(mixed ? 32 : 16) {
                switch try #require(await iterator.next()) {
                case .handler(let start, let finish):
                    delivery.append(Metrics.seconds(sentAt.duration(to: start)))
                    http.append(Metrics.seconds(start.duration(to: finish)))
                case .ordinary(let observedAt):
                    ordinary.append(Metrics.seconds(sentAt.duration(to: observedAt)))
                }
            }
            if wave < waves - 1 { time.advance(by: .seconds(1)) }
        }
        let cpu = Metrics.cpuTime(Metrics.usage()) - cpuBefore
        try #require(delivery.count == count && ordinary.count == (mixed ? count : 0))
        try #require(await fixture.wire.count == count)
        if report {
            let name = resourceMixed ? "interaction-guild-mixed" : (mixed ? "interaction-mixed" : "interaction-dispatch")
            Metrics.report("\(name)-handler-entry", count: count, since: begin, latencies: delivery)
            Metrics.report("\(name)-handler-fixture-ack", count: count, since: begin, latencies: http)
            if mixed { Metrics.report("\(name)-message-delivery", count: count, since: begin, latencies: ordinary) }
            print("\(name) frames=\(waves * (mixed ? 48 : 16)) cpuMs=\(cpu * 1_000)")
        }
        await fixture.client.shutdown()
        try await run.value
        try #require(!socket.hasPendingWork)
    }

    private func dispatchEvent(_ sequence: Int) -> String {
        #"{"op":0,"s":\#(sequence),"t":"FUTURE_EVENT","d":{}}"#
    }

    private func idle() async throws {
        let live = GatewayEnvironment.live
        let socket = FixtureGatewaySocket(expectedIntents: 0)
        let environment = GatewayEnvironment(now: live.now, sleep: live.sleep, random: { 0.5 }, open: { _ in socket })
        let discovery = GatewayDiscoveryFixture(remaining: 100, endpoint: "wss://gateway.discord.gg", status: 200)
        let rest = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(), transport: discovery.send)
        let client = DiscordClient(rest: rest, gateway: rest.makeGatewayConnection(intents: [], environment: environment))
        let (ready, opened) = AsyncStream<Void>.makeStream()
        let run = Task {
            defer { opened.finish() }
            try await client.runInteractions(configuration: .init(),
                transport: .init(clock: RESTClock(), exchange: { _ in .notSent }), observe: { session in
                    for try await event in session.events where event.name == "READY" { opened.yield(()) }
                }, plan: DiscordInteractionHandlers().plan
            )
        }
        defer { run.cancel() }
        try await eventually { socket.reads == 1 }
        try await socket.process(hello(intervalMilliseconds: 60_000))
        try await socket.waitForWrites(1)
        try await socket.process(gatewayReady)
        var iterator = ready.makeAsyncIterator()
        guard await iterator.next() != nil else { throw FixtureError.missingRequest }
        let cpuBefore = Metrics.cpuTime(Metrics.usage())
        let begin = clock.now
        try await clock.sleep(for: .seconds(10))
        let elapsed = Metrics.seconds(begin.duration(to: clock.now))
        let cpu = Metrics.cpuTime(Metrics.usage()) - cpuBefore
        print("idle-interactions wallSeconds=\(elapsed) cpuSeconds=\(cpu) cpuPercentOfOneCore=\(100 * cpu / elapsed) rssMiB=\(Metrics.residentMiB())")
        try #require(socket.writes.count == 1 && socket.reads == 3)
        await client.shutdown()
        try await run.value
        try #require(!socket.hasPendingWork)
    }

    private func resources() async throws {
        try await saturateDefaultQueues()
        let start = clock.now
        let workloads = InteractionDispatcherTests()
        for cycle in 1...24 {
            try await saturateAutocompleteAndExpireResponses()
            try await workloads.pendingWorkAndHandlersAreBoundedAndAutocompleteAndHeartbeatStillProgress()
            try await workloads.deduplicationIsBoundedExpiresAndIncludesApplicationIdentity()
            try await workloads.replayAcrossResumeDoesNotRunAgainOrRegisterCommands()
            try await workloads.stalledWebhooksCannotOccupyCallbackSlots()
            try await workloads.shutdownCancelsWorkersAndRevokesEscapedCapabilities(terminal: cycle.isMultiple(of: 2))
            if cycle.isMultiple(of: 6) {
                print("interaction-resources cycles=\(cycle) rssMiB=\(Metrics.residentMiB()) peakRSSMiB=\(Metrics.peakMiB())")
            }
        }
        print("interaction-resources seconds=\(Metrics.seconds(start.duration(to: clock.now)))")
    }

    private func saturateDefaultQueues() async throws {
        let configuration = DiscordInteractionConfiguration()
        let fixture = try DispatcherFixture()
        let commands = Mutex(0)
        let autocomplete = Mutex(0)
        let handlers = DiscordInteractionHandlers(
            slash: { _, _ in
                commands.withLock { $0 += 1 }
                try await Task.sleep(for: .seconds(60))
            },
            autocomplete: { _, _ in
                autocomplete.withLock { $0 += 1 }
                try await Task.sleep(for: .seconds(60))
            }
        )
        let run = fixture.start(configuration: configuration, plan: handlers.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        var sequence = 42
        for _ in 0..<configuration.commandWorkers {
            try await socket.process(fixture.frame(sequence))
            sequence += 1
        }
        for _ in 0..<configuration.autocompleteWorkers {
            try await socket.process(fixture.frame(sequence, type: 4, data: Self.auto))
            sequence += 1
        }
        try await eventually {
            commands.withLock { $0 } == configuration.commandWorkers && autocomplete.withLock { $0 } == configuration.autocompleteWorkers
        }
        for _ in 0..<configuration.pendingCommands {
            try await socket.process(fixture.frame(sequence))
            sequence += 1
        }
        for _ in 0..<configuration.pendingAutocomplete {
            try await socket.process(fixture.frame(sequence, type: 4, data: Self.auto))
            sequence += 1
        }
        try await socket.process(fixture.frame(sequence))
        try await fixture.waitForRequests(1)
        try await fixture.checkCallback(0, sequence: sequence, type: 4, flags: 64)
        sequence += 1
        for _ in 0..<configuration.pendingRejections {
            try await socket.process(fixture.frame(sequence))
            sequence += 1
        }
        try await socket.process(fixture.frame(sequence, type: 4, data: Self.auto))
        try await fixture.waitFor(.missed, sequence: Int64(sequence))
        fixture.gateway.time.advance(by: .seconds(2))
        try await socket.waitForWrites(2)
        try #require(socket.writes.last == GatewayOutput(opcode: 1, sequence: Int64(sequence)))
        try await socket.process(gatewayACK)
        await fixture.client.shutdown()
        try await run.value
        try #require(await fixture.wire.pendingCount == 0)
        try #require(commands.withLock { $0 } == configuration.commandWorkers)
        try #require(autocomplete.withLock { $0 } == configuration.autocompleteWorkers)
        try #require(!socket.hasPendingWork && fixture.gateway.time.nextSleepDelay == nil)
        print("interaction-resources default queues=\(configuration.pendingCommands)/\(configuration.pendingAutocomplete)/\(configuration.pendingRejections) "
              + "workers=\(configuration.commandWorkers)/\(configuration.autocompleteWorkers)/1 heartbeat=verified")
    }

    private func saturateAutocompleteAndExpireResponses() async throws {
        let fixture = try DispatcherFixture([interactionReply(), interactionReply()])
        let (stall, release) = AsyncStream<Void>.makeStream()
        let command = Mutex<DiscordCommandResponder?>(nil)
        let autocompleteStarted = Mutex(false)
        let handlers = DiscordInteractionHandlers(
            slash: { _, reply in
                try await reply.deferReply()
                command.withLock { $0 = reply }
            },
            autocomplete: { _, _ in
                autocompleteStarted.withLock { $0 = true }
                for await _ in stall {}
            }
        )
        let run = fixture.start(configuration: .init(pendingAutocomplete: 1, autocompleteWorkers: 1, retainedCommands: 1), plan: handlers.plan)
        defer { run.cancel(); release.finish() }
        let socket = try await fixture.gateway.handshake(heartbeatIntervalMilliseconds: 3_600_000)
        try await socket.process(gatewayReady)
        try await socket.process(fixture.frame(42))
        try await eventually { command.withLock { $0 } != nil }
        let original = try #require(command.withLock { $0 })
        try await socket.process(fixture.frame(43, type: 4, data: Self.auto))
        try await eventually { autocompleteStarted.withLock { $0 } }
        try await socket.process(fixture.frame(44, type: 4, data: Self.auto))
        try await socket.process(fixture.frame(45, type: 4, data: Self.auto))
        try await fixture.waitFor(.overloaded, sequence: 45)
        try await fixture.waitForRequests(2)
        try await fixture.checkCallback(1, sequence: 45, type: 8)

        fixture.gateway.time.advance(by: .milliseconds(899_500))
        release.finish()
        try await fixture.waitFor(.expired, sequence: 44)
        await #expect(throws: DiscordInteractionResponseError.tokenExpired) { try await original.original() }
        let next = try interactionReply()
        try await socket.process(fixture.frame(46))
        try await fixture.waitForRequests(3)
        try await fixture.checkCallback(2, sequence: 46, type: 5)
        try await fixture.wire.release(2, with: next)
        await fixture.client.shutdown()
        try await run.value
        try #require(fixture.gateway.time.nextSleepDelay == nil && !socket.hasPendingWork)
    }
}
