import Darwin
import Foundation
import Testing
@testable import Silicord

/// Opt-in so correctness tests do not run timed workloads or wall-clock sleeps.
@Suite(.timeLimit(.minutes(3)), .enabled(if: ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"] != nil))
struct ReleaseWorkloads {
    private static let clock = ContinuousClock()

    @Test func run() async throws {
        switch ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"] {
        case "snowflake": try snowflakes()
        case "rest-decode": try restDecode()
        case "rest-scheduler":
            try await scheduleREST(waves: 8, report: false)
            for _ in 0..<5 { try await scheduleREST(waves: 128, report: true) }
        case "gateway":
            try await gateway(bursts: 8, report: false)
            for _ in 0..<5 { try await gateway(bursts: 128, report: true) }
        case "gateway-update":
            try typedGatewayDecode(Self.updateFrames)
        case "gateway-reactions":
            try typedGatewayDecode(Self.reactionFrames)
        case "gateway-soak": try await soakGateway()
        case "resources": try await resources(mixed: false)
        case "resources-mixed": try await resources(mixed: true)
        case "idle": try await idle()
        default: Issue.record("Unknown SILICORD_WORKLOAD")
        }
    }

    private func snowflakes() throws {
        let raw = [UInt64.zero, UInt64.max] + (0..<254).map { 1_170_000_000_000_000_000 + UInt64($0) * 4_194_304 }
        let strings = raw.map(String.init)
        let ids = raw.map(MessageID.init(rawValue:))
        let encoder = JSONEncoder()
        for run in 0...5 {
            let batches = run == 0 ? 64 : 2_048
            try measureBatches("snowflake-parse", batches: batches, size: strings.count, report: run > 0) {
                try strings.reduce(UInt64.zero) { checksum, text in
                    guard let id = MessageID(text) else { throw FixtureError.missingRequest }
                    return checksum &+ id.rawValue
                }
            }
            try measureBatches("snowflake-json-encode", batches: batches, size: ids.count, report: run > 0) {
                try ids.reduce(UInt64.zero) { checksum, id in
                    let bytes = try encoder.encode(id)
                    return checksum &+ UInt64(bytes.count) &+ UInt64(bytes[bytes.count - 2])
                }
            }
        }
    }

    private func restDecode() throws {
        let bytes = Data(Self.message.utf8)
        for run in 0...5 {
            try measureBatches("rest-message-json-\(bytes.count)B", batches: run == 0 ? 16 : 256,
                               size: 256, report: run > 0) {
                var checksum: UInt64 = 0
                for _ in 0..<256 {
                    let message = try JSONDecoder().decode(DiscordMessage.self, from: bytes)
                    checksum &+= message.id.rawValue &+ UInt64(message.content.utf8.count)
                }
                return checksum
            }
        }
    }

    private func measureBatches(
        _ name: String, batches: Int, size: Int, report: Bool, operation: () throws -> UInt64
    ) rethrows {
        var latencies: [Double] = []
        latencies.reserveCapacity(batches)
        var checksum: UInt64 = 0
        let start = Self.clock.now
        for _ in 0..<batches {
            let batch = Self.clock.now
            checksum &+= try operation()
            latencies.append(Self.seconds(batch.duration(to: Self.clock.now)) / Double(size))
        }
        if report {
            Self.report(name, count: batches * size, since: start, latencies: latencies, checksum: checksum)
        }
    }

    private func scheduleREST(waves: Int, report: Bool) async throws {
        let time = ManualRESTClock()
        let limiter = RESTRateLimiter(clock: time.clock)
        let routes = (1...16).map {
            RESTRateLimiter.RouteKey(method: .get, template: [.literal("channels"), .majorParameter], major: [String($0)])
        }
        let url = try #require(URL(string: "https://offline.invalid"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: [
            "X-RateLimit-Bucket": "synthetic", "X-RateLimit-Remaining": "32", "X-RateLimit-Reset-After": "1",
        ]))
        var latencies: [Double] = []
        latencies.reserveCapacity(waves * 64)
        let start = Self.clock.now
        for _ in 0..<waves {
            try await withThrowingTaskGroup(of: Double.self) { group in
                for index in 0..<64 {
                    let route = routes[index % routes.count]
                    group.addTask {
                        let queuedAt = Self.clock.now
                        let flight = try await limiter.acquire(route)
                        _ = await limiter.complete(flight, response: response, payload: nil)
                        return Self.seconds(queuedAt.duration(to: Self.clock.now))
                    }
                }
                for _ in 0..<50 { latencies.append(try #require(await group.next())) }
                try await eventually {
                    guard time.nextSleepDelay == .seconds(1) else { return false }
                    return await limiter.queuedCount == 14
                }
                time.advance(by: .seconds(1))
                for try await latency in group { latencies.append(latency) }
            }
            time.advance(by: .seconds(1))
        }
        try #require(latencies.count == waves * 64)
        try #require(await limiter.queuedCount == 0 && time.nextSleepDelay == nil)
        if report {
            Self.report("rest-scheduler", count: latencies.count, since: start, latencies: latencies)
        }
    }

    private func gateway(bursts: Int, report: Bool) async throws {
        let fixture = try GatewayFixture()
        let frames = (42..<(42 + bursts * 128)).map {
            #"{"op":0,"s":\#($0),"t":"MESSAGE_CREATE","d":\#(Self.message)}"#
        }
        let events = try await fixture.connection.start()
        let socket = try await fixture.handshake()
        try await socket.process(gatewayReady)
        var iterator = events.makeAsyncIterator()
        try #require(try await iterator.next()?.name == "READY")
        var latencies: [Double] = []
        latencies.reserveCapacity(frames.count)
        let start = Self.clock.now
        for offset in stride(from: 0, to: frames.count, by: 128) {
            let burst = Self.clock.now
            for frame in frames[offset..<(offset + 128)] { socket.inject(frame) }
            for index in offset..<(offset + 128) {
                guard let event = try await iterator.next(), event.sequence == Int64(42 + index),
                      case .messageCreate = event.payload else { throw FixtureError.missingRequest }
                latencies.append(Self.seconds(burst.duration(to: Self.clock.now)))
            }
        }
        if report {
            Self.report("gateway-burst-to-delivery", count: frames.count, since: start, latencies: latencies)
        }
        await fixture.connection.shutdown()
        try #require(!socket.hasPendingWork && fixture.time.nextSleepDelay == nil)
    }

    private struct TypedFrame {
        let name: String
        let body: String
        let validate: (DiscordGatewayEvent.Payload) -> UInt64?

        func text(sequence: Int, body: String? = nil) -> String {
            #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":\#(body ?? self.body)}"#
        }
    }

    private func typedGatewayDecode(_ fixtures: [TypedFrame]) throws {
        let frames = fixtures.enumerated().map { index, fixture in
            (fixture.text(sequence: 42 + index), fixture.validate)
        }
        let bytes = frames.map { String($0.0.utf8.count) }.joined(separator: "/")
        let name = "gateway-decode-\(fixtures[0].name)-\(bytes)B"
        for run in 0...5 {
            try measureBatches(name, batches: run == 0 ? 16 : 256, size: 256, report: run > 0) {
                var checksum: UInt64 = 0
                for index in 0..<256 {
                    let (text, validate) = frames[index % frames.count]
                    guard case .dispatch(let dispatch) = try GatewayPayload.decode(text),
                          let value = validate(dispatch.payload) else { throw FixtureError.missingRequest }
                    checksum &+= value
                }
                return checksum
            }
        }
    }

    private func resources(mixed: Bool) async throws {
        try await saturateRESTQueue()
        let time = ManualRESTClock()
        let discovery = GatewayDiscoveryFixture(remaining: 1_000, endpoint: "wss://gateway.discord.gg", status: 200)
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(clock: time.clock),
                                           transport: discovery.send)
        let frames = (42..<1_066).map { dispatch($0) }
        let filler = String(repeating: "x", count: 60 * 1024)
        let mixedFrames = Self.updateFrames + Self.reactionFrames
        let start = Self.clock.now
        for cycle in 1...240 {
            weak var releasedConnection: DiscordGatewayConnection?
            weak var releasedSocket: FixtureGatewaySocket?
            do {
                let socket = FixtureGatewaySocket(expectedIntents: 0)
                let environment = GatewayEnvironment(now: time.clock.now, sleep: time.clock.sleep,
                                                     random: { 0.25 }, open: { _ in socket })
                let connection = client.makeGatewayConnection(intents: [], environment: environment)
                releasedConnection = connection
                releasedSocket = socket
                let events = try await connection.start()
                try await eventually { socket.reads == 1 }
                try await socket.process(gatewayHello)
                try await socket.waitForWrites(1)
                try await socket.process(gatewayReady)

                // Hold the consumer until every frame has been processed. Bound the
                // fixture's input as well, so it cannot hide growth in the event buffer.
                let initialReads = socket.reads
                for offset in stride(from: 0, to: frames.count, by: 128) {
                    for index in offset..<(offset + 128) {
                        if mixed, index % 8 < mixedFrames.count {
                            let fixture = mixedFrames[index % 8]
                            // Periodically put a large, structured update in the retained buffer.
                            let body = cycle.isMultiple(of: 40) && index % 8 == 1
                                ? #"{"id":"1170000000000000000","channel_id":"22","embeds":[{"description":"\#(filler)"}]}"#
                                : nil
                            socket.inject(fixture.text(sequence: 42 + index, body: body))
                        } else if cycle.isMultiple(of: 40) {
                            socket.inject(#"{"op":0,"s":\#(42 + index),"t":"FUTURE_EVENT","d":"\#(filler)"}"#)
                        } else {
                            socket.inject(frames[index])
                        }
                    }
                    try await eventually { socket.reads == initialReads + offset + 128 }
                }
                let drained = try await drainNewest(events, lastSequence: 1_065, typed: mixed ? mixedFrames : [])
                try #require(drained == 769) // 1,025 published minus the newest 256.

                let consumer = Task {
                    var iterator = events.makeAsyncIterator()
                    return try await iterator.next()
                }
                consumer.cancel()
                try #require(try await consumer.value == nil)
                async let first: Void = connection.shutdown()
                async let second: Void = connection.shutdown()
                _ = await (first, second)
                try #require(socket.closedWith == .shutdown && !socket.hasPendingWork && !socket.overlap)
                try #require(time.nextSleepDelay == nil)
            }
            // Give completed tasks' final releases an opportunity to run.
            let deadline = Self.clock.now.advanced(by: .seconds(2))
            while (releasedConnection != nil || releasedSocket != nil) && Self.clock.now < deadline {
                await Task.yield()
            }
            try #require(releasedConnection == nil && releasedSocket == nil)
            time.advance(by: .seconds(5))
            if cycle.isMultiple(of: 40) {
                print("resources mixed=\(mixed) cycle=\(cycle) rssMiB=\(Self.residentMiB()) peakRSSMiB=\(Self.peakMiB())")
            }
        }
        try #require(discovery.calls == 240)
        print("resources mixed=\(mixed) lifecycles=240 dispatches=246000 drops=184560 seconds=\(Self.seconds(start.duration(to: Self.clock.now)))")
    }

    private func soakGateway() async throws {
        let fixture = try GatewayFixture()
        let events = try await fixture.connection.start()
        let socket = try await fixture.handshake()
        try await socket.process(gatewayReady)
        var iterator = events.makeAsyncIterator()
        try #require(try await iterator.next()?.name == "READY")
        let start = Self.clock.now
        var nextSequence = 42
        for checkpoint in 1...6 {
            let deadline = start.advanced(by: .seconds(5 * checkpoint))
            while Self.clock.now < deadline {
                let burst = nextSequence..<(nextSequence + 128)
                for sequence in burst { socket.inject(dispatch(sequence)) }
                for sequence in burst {
                    guard try await iterator.next()?.sequence == Int64(sequence) else {
                        throw FixtureError.missingRequest
                    }
                }
                nextSequence = burst.upperBound
            }
            try await socket.process(#"{"op":1}"#)
            try await socket.waitForWrites(checkpoint + 1)
            try #require(socket.writes.last == GatewayOutput(opcode: 1, sequence: Int64(nextSequence - 1)))
            try await socket.process(gatewayACK)
            print("gateway-soak elapsedSeconds=\(Self.seconds(start.duration(to: Self.clock.now))) " +
                  "delivered=\(nextSequence - 42) rssMiB=\(Self.residentMiB()) peakRSSMiB=\(Self.peakMiB())")
        }
        await fixture.connection.shutdown()
        try #require(socket.closedWith == .shutdown && !socket.hasPendingWork && fixture.time.nextSleepDelay == nil)
    }

    private func drainNewest(
        _ events: AsyncThrowingStream<DiscordGatewayEvent, any Error>, lastSequence: Int64, typed: [TypedFrame]
    ) async throws -> UInt64 {
        var iterator = events.makeAsyncIterator()
        var previous: DiscordGatewayEvent?
        var drops: UInt64 = 0
        for sequence in (lastSequence - 255)...lastSequence {
            let event = try #require(try await iterator.next())
            try #require(event.sequence == sequence && event.sessionIndex == 1)
            let index = Int(sequence - 42) % 8
            if index < typed.count {
                try #require(typed[index].validate(event.payload) != nil)
            } else {
                guard case .unknown(.some) = event.payload else { throw FixtureError.missingRequest }
            }
            drops += event.droppedEvents(since: previous)
            previous = event
        }
        return drops
    }

    private func saturateRESTQueue() async throws {
        let limiter = RESTRateLimiter()
        let route = RESTRateLimiter.RouteKey(method: .get, template: [.parameter], major: [])
        let flight = try await limiter.acquire(route)
        let queued = (0..<256).map { _ in Task { try await limiter.acquire(route) } }
        defer { for request in queued { request.cancel() } }
        try await eventually { await limiter.queuedCount == 256 }
        await #expect(throws: DiscordRESTError.overloaded) { try await limiter.acquire(route) }
        for request in queued { request.cancel() }
        for request in queued {
            await #expect(throws: CancellationError.self) { try await request.value }
        }
        try #require(await limiter.queuedCount == 0)
        await limiter.abandon(flight, sent: false)
        let replacement = try await limiter.acquire(route)
        await limiter.abandon(replacement, sent: false)
        print("resources REST queued=256 rejected=1 cancelled=256 recovered=1")
    }

    private func idle() async throws {
        let live = GatewayEnvironment.live
        let socket = FixtureGatewaySocket(expectedIntents: 0)
        let environment = GatewayEnvironment(now: live.now, sleep: live.sleep, random: { 0.5 }, open: { _ in socket })
        let discovery = GatewayDiscoveryFixture(remaining: 100, endpoint: "wss://gateway.discord.gg", status: 200)
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(), transport: discovery.send)
        let connection = client.makeGatewayConnection(intents: [], environment: environment)
        let events = try await connection.start()
        try await eventually { socket.reads == 1 }
        try await socket.process(hello(intervalMilliseconds: 60_000))
        try await socket.waitForWrites(1)
        try await socket.process(gatewayReady)
        var iterator = events.makeAsyncIterator()
        try #require(try await iterator.next()?.name == "READY")

        let before = Self.usage()
        let start = Self.clock.now
        try await Self.clock.sleep(for: .seconds(10))
        let seconds = Self.seconds(start.duration(to: Self.clock.now))
        let after = Self.usage()
        let cpu = Self.cpuTime(after) - Self.cpuTime(before)
        print("idle wallSeconds=\(seconds) cpuSeconds=\(cpu) cpuPercentOfOneCore=\(100 * cpu / seconds) rssMiB=\(Self.residentMiB())")
        try #require(socket.writes.count == 1 && socket.reads == 3)
        await connection.shutdown()
        try #require(!socket.hasPendingWork)
    }

    private static func report(
        _ name: String, count: Int, since start: ContinuousClock.Instant, latencies: [Double], checksum: UInt64 = 0
    ) {
        let elapsed = seconds(start.duration(to: clock.now))
        let sorted = latencies.sorted()
        let p50 = sorted[(sorted.count - 1) / 2] * 1_000_000
        let p95 = sorted[(sorted.count - 1) * 95 / 100] * 1_000_000
        print("\(name) n=\(count) ops/s=\(Int(Double(count) / elapsed)) p50us=\(p50) p95us=\(p95) " +
              "rssMiB=\(residentMiB()) peakRSSMiB=\(peakMiB()) checksum=\(checksum)")
    }

    private static func seconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) + Double(parts.attoseconds) / 1e18
    }

    private static func usage() -> rusage {
        var result = rusage()
        precondition(getrusage(RUSAGE_SELF, &result) == 0)
        return result
    }

    private static func cpuTime(_ usage: rusage) -> Double {
        Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec)
            + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    private static func peakMiB() -> Double { Double(usage().ru_maxrss) / 1_048_576 }

    private static func residentMiB() -> Double {
        var info = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        precondition(proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &info, size) == size)
        return Double(info.pti_resident_size) / 1_048_576
    }


    private static var updateFrames: [TypedFrame] {
        [
            TypedFrame(name: "MESSAGE_UPDATE", body: """
            {"id":"1170000000000000000","channel_id":"22","guild_id":"33",
             "content":"Edited text","edited_timestamp":"2025-04-12T12:00:00.123456+00:00",
             "flags":4,"mentions":[],"mention_roles":[],"attachments":[]}
            """, validate: {
                guard case .messageUpdate(let event) = $0, case .value = event.editedTimestamp else { return nil }
                return UInt64(event.content?.utf8.count ?? 0)
            }),
            TypedFrame(name: "MESSAGE_UPDATE", body: """
            {"id":"1170000000000000000","channel_id":"22",
             "embeds":[{"type":"rich","description":"New preview","color":12544424,
                        "fields":[{"name":"One","value":"First"},{"name":"Two","value":"Second","inline":true}]}],
             "components":[{"type":1,"components":[{"type":2,"style":1,"label":"Open","custom_id":"open"}]}]}
            """, validate: {
                guard case .messageUpdate(let event) = $0,
                      case .string(let description) = event.embeds?.first?.fields["description"] else { return nil }
                return UInt64(description.utf8.count)
            }),
        ]
    }

    private static var reactionFrames: [TypedFrame] {
        [
            TypedFrame(name: "MESSAGE_REACTION_ADD", body: """
            {"user_id":"44","channel_id":"22","message_id":"1170000000000000000","guild_id":"33",
             "member":{"user":{"id":"44","username":"fixture","discriminator":"0"},
                       "roles":["55","66"],"joined_at":"2025-04-12T12:00:00.123456+00:00","flags":0,"deaf":false,"mute":false},
             "emoji":{"id":"77","name":"burst_emoji","animated":true},"burst":true,"message_author_id":"88",
             "burst_colors":["#112233","#aabbcc"],"type":1}
            """, validate: {
                guard case .messageReactionAdd(let add) = $0, add.burst, add.type == 1 else { return nil }
                return add.member?.user?.id.rawValue
            }),
            TypedFrame(name: "MESSAGE_REACTION_REMOVE", body: """
            {"user_id":"44","channel_id":"22","message_id":"1170000000000000000",
             "emoji":{"id":"77","name":null},"burst":false,"type":0}
            """, validate: {
                guard case .messageReactionRemove(let remove) = $0, remove.emoji.name == nil else { return nil }
                return remove.emoji.id?.rawValue
            }),
            TypedFrame(name: "MESSAGE_REACTION_REMOVE_ALL", body: """
            {"channel_id":"22","message_id":"1170000000000000000","guild_id":"33"}
            """, validate: {
                guard case .messageReactionRemoveAll(let remove) = $0 else { return nil }
                return remove.messageID.rawValue
            }),
            TypedFrame(name: "MESSAGE_REACTION_REMOVE_EMOJI", body: """
            {"channel_id":"22","message_id":"1170000000000000000","guild_id":"33","emoji":{"id":null,"name":"🔥"}}
            """, validate: {
                guard case .messageReactionRemoveEmoji(let remove) = $0, remove.emoji.name == "🔥" else { return nil }
                return remove.messageID.rawValue
            }),
        ]
    }

    private static let message = """
    {"id":"1170000000000000000","channel_id":"22","guild_id":"33","content":"Synthetic message, no mentions.",
    "author":{"id":"44","username":"fixture","avatar":null},"timestamp":"2025-04-12T12:00:00.123456+00:00",
    "edited_timestamp":null,"type":0,"pinned":false,"tts":false,"mention_everyone":false,"mentions":[]}
    """
}
