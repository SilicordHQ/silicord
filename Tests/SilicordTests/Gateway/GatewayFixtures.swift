import Foundation
import Synchronization
import Testing
@testable import Silicord

struct GatewayOutput: Equatable, Sendable {
    let opcode: Int
    var sequence: Int64? = nil
    var identifyIsValid = false
    var resumeIsValid = false

    init(opcode: Int, sequence: Int64? = nil, identifyIsValid: Bool = false, resumeIsValid: Bool = false) {
        self.opcode = opcode
        self.sequence = sequence
        self.identifyIsValid = identifyIsValid
        self.resumeIsValid = resumeIsValid
    }

    init(_ text: String, expectedIntents: UInt64) throws {
        guard let fields = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let opcode = fields["op"] as? Int else { throw FixtureError.missingRequest }
        self.init(opcode: opcode)
        if opcode == 1 {
            guard fields["d"] is NSNull || fields["d"] is Int64 else { throw FixtureError.missingRequest }
            sequence = fields["d"] as? Int64
        } else if let body = fields["d"] as? [String: Any] {
            if opcode == 2 {
                identifyIsValid = (body["token"] as? String == fixtureToken)
                    && (body["intents"] as? UInt64 == expectedIntents)
                    && (body["properties"] as? [String: String] == ["os": "macos", "browser": "Silicord", "device": "Silicord"])
                    && Set(body.keys) == ["token", "intents", "properties"]
            } else if opcode == 6 {
                sequence = body["seq"] as? Int64
                resumeIsValid = (body["token"] as? String == fixtureToken)
                    && (body["session_id"] as? String == "fixture-session-private")
                    && Set(body.keys) == ["token", "session_id", "seq"]
            }
        }
    }
}

final class FixtureGatewaySocket: GatewaySocket {
    private typealias Read = Result<GatewayFrame, GatewaySocketFailure>
    private typealias Write = Result<Void, GatewaySocketFailure>

    private struct State {
        var queued: [Read] = []
        var reader: CheckedContinuation<Read, Never>?
        var writer: CheckedContinuation<Write, Never>?
        var writes: [GatewayOutput] = []
        var reads = 0
        var closedWith: GatewaySocketClose?
        var stallWrites = false
        var overlap = false
    }

    private let state = Mutex(State())
    private let expectedIntents: UInt64

    init(expectedIntents: UInt64) { self.expectedIntents = expectedIntents }

    var writes: [GatewayOutput] { state.withLock { $0.writes } }
    var reads: Int { state.withLock { $0.reads } }
    var closedWith: GatewaySocketClose? { state.withLock { $0.closedWith } }
    var hasPendingWork: Bool { state.withLock { $0.reader != nil || $0.writer != nil } }
    var overlap: Bool { state.withLock { $0.overlap } }

    func stallWrites() { state.withLock { $0.stallWrites = true } }

    func receive() async throws(GatewaySocketFailure) -> GatewayFrame {
        let result: Read = await withCheckedContinuation { continuation in
            state.withLock {
                $0.reads += 1
                if $0.closedWith != nil || $0.reader != nil {
                    $0.overlap = $0.reader != nil
                    continuation.resume(returning: .failure(GatewaySocketFailure()))
                } else if !$0.queued.isEmpty {
                    continuation.resume(returning: $0.queued.removeFirst())
                } else {
                    $0.reader = continuation
                }
            }
        }
        return try result.get()
    }

    func send(_ text: String) async throws(GatewaySocketFailure) {
        guard let output = try? GatewayOutput(text, expectedIntents: expectedIntents) else { throw GatewaySocketFailure() }
        let result: Write = await withCheckedContinuation { continuation in
            state.withLock {
                if $0.closedWith != nil || $0.writer != nil {
                    $0.overlap = $0.writer != nil
                    continuation.resume(returning: .failure(GatewaySocketFailure()))
                } else {
                    $0.writes.append(output)
                    if $0.stallWrites {
                        $0.writer = continuation
                    } else {
                        continuation.resume(returning: .success(()))
                    }
                }
            }
        }
        try result.get()
    }

    func close(_ mode: GatewaySocketClose) {
        state.withLock {
            guard $0.closedWith == nil else { return }
            $0.closedWith = mode
            $0.reader?.resume(returning: .failure(GatewaySocketFailure()))
            $0.writer?.resume(returning: .failure(GatewaySocketFailure()))
            $0.reader = nil
            $0.writer = nil
            $0.queued.removeAll()
        }
    }

    func waitUntilClosed() async {}

    func inject(_ text: String) { deliver(.success(.text(text))) }
    func injectBinary() { deliver(.success(.binary)) }
    func disconnect(_ code: Int?) { deliver(.failure(GatewaySocketFailure(code: code))) }

    private func deliver(_ input: Read) {
        state.withLock {
            guard $0.closedWith == nil else { return }
            if let reader = $0.reader {
                $0.reader = nil
                reader.resume(returning: input)
            } else {
                $0.queued.append(input)
            }
        }
    }

    func process(_ text: String) async throws {
        let reads = reads
        inject(text)
        try await eventually { self.reads > reads }
    }

    func waitForWrites(_ count: Int) async throws {
        try await eventually { self.writes.count >= count }
    }
}

final class GatewaySocketFactory: Sendable {
    private struct State {
        var sockets: [FixtureGatewaySocket] = []
        var urls: [URL] = []
        var overlap = false
    }

    private let state = Mutex(State())

    private let expectedIntents: UInt64

    init(expectedIntents: UInt64 = 513) { self.expectedIntents = expectedIntents }

    func open(_ url: URL) -> any GatewaySocket {
        let socket = FixtureGatewaySocket(expectedIntents: expectedIntents)
        state.withLock {
            if let previous = $0.sockets.last, previous.closedWith == nil || previous.hasPendingWork {
                $0.overlap = true
            }
            $0.sockets.append(socket)
            $0.urls.append(url)
        }
        return socket
    }

    var count: Int { state.withLock { $0.sockets.count } }
    var paths: [String] { state.withLock { $0.urls.map(\.absoluteString) } }
    var overlap: Bool { state.withLock { $0.overlap || $0.sockets.contains(where: \.overlap) } }

    func socket(_ index: Int) async throws -> FixtureGatewaySocket {
        try await eventually { self.count > index }
        let socket = state.withLock { $0.sockets[index] }
        try await eventually { socket.reads > 0 }
        return socket
    }
}

final class GatewayDiscoveryFixture: Sendable {
    private struct State {
        var calls = 0
        var validRequest = true
    }

    private let state = Mutex(State())
    let response: String
    let status: Int

    init(remaining: Int, endpoint: String, status: Int) {
        self.status = status
        self.response = """
        {"url":"\(endpoint)","shards":1,"session_start_limit":        {"total":1000,"remaining":\(remaining),"reset_after":120000,"max_concurrency":2}}
        """
    }

    var calls: Int { state.withLock { $0.calls } }
    var validRequest: Bool { state.withLock { $0.validRequest } }

    func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        state.withLock {
            $0.calls += 1
            $0.validRequest = $0.validRequest && request.httpMethod == "GET"
                && request.url?.absoluteString == "https://discord.com/api/v10/gateway/bot"
                && request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)"
        }
        return try httpResponse(request.url, status: status, body: response)
    }
}

struct GatewayFixture {
    let time = ManualRESTClock()
    let sockets: GatewaySocketFactory
    let discovery: GatewayDiscoveryFixture
    let client: DiscordRESTClient
    let environment: GatewayEnvironment
    let connection: DiscordGatewayConnection

    init(
        remaining: Int = 10, endpoint: String = "wss://gateway.discord.gg/", status: Int = 200,
        intents: DiscordGatewayIntents = [.guilds, .guildMessages], interactionIngress: GatewayInteractionIngress? = nil
    ) throws {
        sockets = GatewaySocketFactory(expectedIntents: intents.rawValue)
        let discovery = GatewayDiscoveryFixture(remaining: remaining, endpoint: endpoint, status: status)
        self.discovery = discovery
        client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(clock: time.clock)) {
            try discovery.send($0)
        }
        environment = GatewayEnvironment(now: time.clock.now, sleep: time.clock.sleep, random: { 0.25 }, open: sockets.open)
        connection = client.makeGatewayConnection(
            intents: intents, environment: environment, interactionIngress: interactionIngress
        )
    }

    func waitForTimer(_ delay: Duration) async throws {
        do {
            try await eventually { self.time.nextSleepDelay == delay }
        } catch {
            Issue.record("Expected timer \(delay); next timer: \(String(describing: time.nextSleepDelay))")
            throw error
        }
    }

    func advance(_ delay: Duration) async throws {
        try await waitForTimer(delay)
        time.advance(by: delay)
    }

    func handshake(socket index: Int = 0, heartbeatIntervalMilliseconds: Int = 8_000) async throws
        -> FixtureGatewaySocket {
        let socket = try await sockets.socket(index)
        try await socket.process(hello(intervalMilliseconds: heartbeatIntervalMilliseconds))
        try await socket.waitForWrites(1)
        return socket
    }
}

let gatewayHello = hello(intervalMilliseconds: 8_000)

func hello(intervalMilliseconds: Int) -> String {
    #"{"op":10,"d":{"heartbeat_interval":\#(intervalMilliseconds)}}"#
}
let gatewayReady = readyDispatch(sequence: 41)

func readyDispatch(sequence: Int) -> String {
    """
    {"op":0,"s":\(sequence),"t":"READY","d":{"v":10,"session_id":"fixture-session-private",
    "resume_gateway_url":"wss://gateway-us-east1-b.discord.gg/?v=9&compress=zlib-stream",
    "user":{"id":"123","username":"fixture-bot","discriminator":"0","bot":true},
    "guilds":[{"id":"456","unavailable":true}],"application":{"id":"789"}}}
    """
}
let gatewayACK = #"{"op":11}"#
let gatewayReconnect = #"{"op":7,"d":null}"#
let firstBackoff = Duration.milliseconds(625)

func dispatch(_ sequence: Int, name: String = "FUTURE_EVENT") -> String {
    #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":{}}"#
}
