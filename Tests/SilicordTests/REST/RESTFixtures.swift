import Foundation
import Synchronization
import Testing
@testable import Silicord

let fixtureToken = "fixture-token-not-a-credential"

func httpResponse(
    _ url: URL?, status: Int = 204, headers: [String: String] = [:], body: String = ""
) throws -> (Data, URLResponse) {
    let url = try #require(url)
    let response = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
    return (Data(body.utf8), response)
}

func channelRoute(_ id: String, message: String? = nil) throws -> DiscordRoute {
    var segments: [DiscordRoute.Segment] = [.literal("channels"), .majorParameter(id)]
    if let message { segments += [.literal("messages"), .parameter(message)] }
    return try DiscordRoute(segments)
}

func eventually(_ predicate: () async -> Bool) async throws {
    let deadline = ContinuousClock().now.advanced(by: .seconds(3))
    while !(await predicate()) {
        guard ContinuousClock().now < deadline else { throw FixtureError.timedOut }
        await Task.yield()
    }
}

enum FixtureError: Error {
    case timedOut
    case missingRequest
}

final class ManualRESTClock: Sendable {
    typealias Instant = RESTClock.Instant

    private struct State {
        var now = ContinuousClock().now
        var sleepers: [UUID: (Instant, CheckedContinuation<Void, any Error>)] = [:]
    }

    private let state = Mutex(State())

    var clock: RESTClock {
        RESTClock(
            now: { self.state.withLock { $0.now } },
            wallNow: { Date(timeIntervalSince1970: 1_700_000_000) },
            sleep: { try await self.sleep(until: $0) }
        )
    }

    var nextSleepDelay: Duration? {
        state.withLock { state in
            state.sleepers.values.map(\.0).min().map { state.now.duration(to: $0) }
        }
    }

    func advance(by duration: Duration) {
        let ready = state.withLock { state in
            state.now = state.now.advanced(by: duration)
            let ready = state.sleepers.filter { $0.value.0 <= state.now }
            for id in ready.keys { state.sleepers.removeValue(forKey: id) }
            return ready.values.map { $0.1 }
        }
        for sleeper in ready { sleeper.resume() }
    }

    private func sleep(until deadline: Instant) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                state.withLock { state in
                    if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else if state.now >= deadline {
                        continuation.resume()
                    } else {
                        state.sleepers[id] = (deadline, continuation)
                    }
                }
            }
        } onCancel: {
            let sleeper = state.withLock { $0.sleepers.removeValue(forKey: id) }
            sleeper?.1.resume(throwing: CancellationError())
        }
    }
}

actor GatedRESTTransport {
    private var urls: [URL] = []
    private var active: [Int: CheckedContinuation<(Data, URLResponse), any Error>] = [:]

    var count: Int { urls.count }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let url = request.url else { throw FixtureError.missingRequest }
        let index = urls.count
        urls.append(url)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else {
                    active[index] = continuation
                }
            }
        } onCancel: {
            Task { await self.cancel(index) }
        }
    }

    func respond(
        _ index: Int, status: Int = 204, headers: [String: String] = [:], body: String = ""
    ) throws {
        guard let continuation = active[index] else { throw FixtureError.missingRequest }
        let result = try httpResponse(urls[index], status: status, headers: headers, body: body)
        active.removeValue(forKey: index)
        continuation.resume(returning: result)
    }

    private func cancel(_ index: Int) {
        active.removeValue(forKey: index)?.resume(throwing: CancellationError())
    }
}

struct RESTFixture {
    let time: ManualRESTClock
    let limiter: RESTRateLimiter
    let transport: GatedRESTTransport
    let client: DiscordRESTClient

    init(policy: RESTRateLimiter.Policy = .init()) throws {
        let time = ManualRESTClock()
        let transport = GatedRESTTransport()
        let limiter = RESTRateLimiter(clock: time.clock, policy: policy)
        self.time = time
        self.transport = transport
        self.limiter = limiter
        self.client = try DiscordRESTClient(botToken: fixtureToken, limiter: limiter, transport: transport.send)
    }

    func waitForRequests(_ count: Int) async throws {
        try await eventually { await transport.count >= count }
    }

    func waitForQueue(_ count: Int) async throws {
        try await eventually { await limiter.queuedCount == count }
    }

    func waitForTimer(_ delay: Duration) async throws {
        try await eventually { time.nextSleepDelay == delay }
    }
}
