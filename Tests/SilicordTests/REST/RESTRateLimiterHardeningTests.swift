import Foundation
import Testing
@testable import Silicord

@Suite struct RESTRateLimiterHardeningTests {
    @Test func discoveryWithoutRemainingDoesNotLeaveAnExtraCredit() async throws {
        let fixture = try RESTFixture()
        let channel = try channelRoute("1")
        let message = try channelRoute("1", message: "11")
        try await fixture.reply(.get, to: channel, headers: [
            "X-RateLimit-Bucket": "shared", "X-RateLimit-Remaining": "2", "X-RateLimit-Reset-After": "2",
        ])
        let active = Task { try await fixture.client.send(.get, to: channel) }
        defer { active.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.reply(.delete, to: message, headers: ["X-RateLimit-Bucket": "shared"])

        let waiting = Task { try await fixture.client.send(.get, to: channel) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.seconds(2))
        #expect(await fixture.transport.count == 3)
        try await fixture.transport.respond(1)
        _ = try await active.value
        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3)
        _ = try await waiting.value
    }

    @Test func metadataPressurePreservesSharedBucketForQueuedAliases() async throws {
        let fixture = try RESTFixture(policy: .init(maximumTracked: 3))
        let channel = try channelRoute("1")
        let message = try channelRoute("1", message: "11")
        let headers = [
            "X-RateLimit-Bucket": "shared", "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "1",
        ]
        try await fixture.reply(.get, to: channel, headers: headers)
        try await fixture.reply(.delete, to: message, headers: headers)

        let first = Task { try await fixture.client.send(.get, to: channel) }
        defer { first.cancel() }
        try await fixture.waitForQueue(1)
        let alias = Task { try await fixture.client.send(.delete, to: message) }
        defer { alias.cancel() }
        try await fixture.waitForQueue(2)

        let unrelated = Task { try await fixture.client.send(.get, to: channelRoute("2")) }
        defer { unrelated.cancel() }
        try await fixture.waitForRequests(3)
        let global = Task { try await fixture.client.send(.get, to: channelRoute("3")) }
        defer { global.cancel() }
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3, status: 429, headers: [
            "X-RateLimit-Scope": "global", "Retry-After": "61",
        ])
        await #expect(throws: DiscordAPIError.self) { try await global.value }
        try await fixture.transport.respond(2, headers: ["X-RateLimit-Bucket": "evictable"])
        _ = try await unrelated.value

        fixture.time.advance(by: .seconds(2))
        let pressure = Task { try await fixture.client.send(.get, to: channelRoute("4")) }
        defer { pressure.cancel() }
        try await fixture.waitForQueue(3)
        pressure.cancel()
        await #expect(throws: CancellationError.self) { try await pressure.value }

        try await fixture.waitForTimer(.seconds(59))
        fixture.time.advance(by: .seconds(59))
        try await fixture.waitForRequests(5)
        #expect(await fixture.limiter.queuedCount == 1)
        try await fixture.transport.respond(4, headers: headers)
        try await fixture.waitForTimer(.seconds(1))
        #expect(await fixture.transport.count == 5)

        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(6)
        try await fixture.transport.respond(5)
        _ = try await first.value
        _ = try await alias.value
    }

    @Test func aTrackedRouteCanUseItsCreditAtTheMetadataThreshold() async throws {
        let fixture = try RESTFixture(policy: .init(maximumTracked: 1))
        let route = try channelRoute("1")
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Bucket": "known", "X-RateLimit-Remaining": "1", "X-RateLimit-Reset-After": "2",
        ])

        await #expect(throws: DiscordRESTError.overloaded) {
            try await fixture.client.send(.get, to: channelRoute("2"))
        }
        try await fixture.reply(.get, to: route)
    }

    @Test(arguments: [false, true])
    func anOldFlightCannotExtendAnExpiredWindowOrCarryItsExhaustionForward(newWindow: Bool) async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Bucket": "known", "X-RateLimit-Remaining": "1",
            "X-RateLimit-Reset": "1700000001", "X-RateLimit-Reset-After": "1",
        ])

        let oldFlight = Task { try await fixture.client.send(.get, to: route) }
        defer { oldFlight.cancel() }
        try await fixture.waitForRequests(2)
        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.seconds(1))
        fixture.time.advance(by: .milliseconds(1_500))
        try await eventually { fixture.time.nextSleepDelay == nil }
        #expect(await fixture.limiter.queuedCount == 1)
        #expect(await fixture.transport.count == 2)

        try await fixture.transport.respond(1, headers: [
            "X-RateLimit-Remaining": newWindow ? "1" : "0",
            "X-RateLimit-Reset": newWindow ? "1700000003" : "1700000001",
            "X-RateLimit-Reset-After": newWindow ? "1.5" : "0.75",
        ])
        _ = try await oldFlight.value
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await waiting.value
    }

    @Test func anEarlierFlightCannotRebindARouteAwayFromALearnedCooldown() async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        let oldHeaders = [
            "X-RateLimit-Bucket": "old", "X-RateLimit-Remaining": "3", "X-RateLimit-Reset-After": "10",
        ]
        try await fixture.reply(.get, to: route, headers: oldHeaders)
        let oldFlight = Task { try await fixture.client.send(.get, to: route) }
        defer { oldFlight.cancel() }
        try await fixture.waitForRequests(2)
        let newFlight = Task { try await fixture.client.send(.get, to: route) }
        defer { newFlight.cancel() }
        try await fixture.waitForRequests(3)

        try await fixture.transport.respond(2, status: 429, headers: [
            "X-RateLimit-Bucket": "new", "X-RateLimit-Scope": "shared", "Retry-After": "61",
        ])
        await #expect(throws: DiscordAPIError.self) { try await newFlight.value }
        try await fixture.transport.respond(1, headers: oldHeaders)
        _ = try await oldFlight.value

        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.seconds(61))
        #expect(await fixture.transport.count == 3)
        fixture.time.advance(by: .seconds(61))
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3)
        _ = try await waiting.value
    }

    @Test func aLaterResetHeaderDoesNotRestoreCreditsInAnUnexpiredWindow() async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Remaining": "1", "X-RateLimit-Reset": "1700000002", "X-RateLimit-Reset-After": "2",
        ])
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Remaining": "1", "X-RateLimit-Reset": "1700000003", "X-RateLimit-Reset-After": "3",
        ])

        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.seconds(3))
        #expect(await fixture.transport.count == 2)
        fixture.time.advance(by: .seconds(3))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await waiting.value
    }

    @Test func aLate429WithoutBucketHeaderStillBlocksAliasesOfTheOriginalBucket() async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        let alias = try channelRoute("1", message: "11")
        let headers = [
            "X-RateLimit-Bucket": "old", "X-RateLimit-Remaining": "8", "X-RateLimit-Reset-After": "10",
        ]
        try await fixture.reply(.get, to: route, headers: headers)
        try await fixture.reply(.delete, to: alias, headers: headers)
        let old = Task { try await fixture.client.send(.get, to: route) }
        defer { old.cancel() }
        try await fixture.waitForRequests(3)
        try await fixture.reply(.get, to: route, headers: ["X-RateLimit-Bucket": "new"])
        try await fixture.transport.respond(2, status: 429, headers: [
            "X-RateLimit-Scope": "shared", "Retry-After": "61",
        ])
        await #expect(throws: DiscordAPIError.self) { try await old.value }

        let waiting = Task { try await fixture.client.send(.delete, to: alias) }
        defer { waiting.cancel() }
        // Also detect a wrongly admitted alias promptly and release the fixture transport.
        try await eventually {
            if await fixture.limiter.queuedCount == 1 { return true }
            return await fixture.transport.count > 4
        }
        let count = await fixture.transport.count
        try #require(count == 4)
        try await fixture.reply(.get, to: route)
        fixture.time.advance(by: .seconds(61))
        try await fixture.waitForRequests(6)
        try await fixture.transport.respond(5)
        _ = try await waiting.value
    }

    @Test func relativeTimingCanCorrectAnExpiredWallClockEstimate() async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Remaining": "1", "X-RateLimit-Reset": "1700000001",
        ])

        let old = Task { try await fixture.client.send(.get, to: route) }
        defer { old.cancel() }
        try await fixture.waitForRequests(2)
        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.seconds(1))
        fixture.time.advance(by: .seconds(2))
        try await fixture.transport.respond(1, headers: [
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset": "1700000001", "X-RateLimit-Reset-After": "2",
        ])
        _ = try await old.value
        try await fixture.waitForTimer(.seconds(2))
        #expect(await fixture.transport.count == 2)
        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await waiting.value
    }

    @Test(arguments: [[:], ["X-RateLimit-Reset-After": "NaN", "X-RateLimit-Reset": "-1"]])
    func exhaustedQuotaWithoutUsableTimingOnlyAllowsOneProbe(timing: [String: String]) async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        var headers = timing
        headers["X-RateLimit-Remaining"] = "0"
        try await fixture.reply(.get, to: route, headers: headers)

        let first = Task { try await fixture.client.send(.get, to: route) }
        defer { first.cancel() }
        try await fixture.waitForQueue(1)
        let second = Task { try await fixture.client.send(.get, to: route) }
        defer { second.cancel() }
        try await fixture.waitForQueue(2)
        try await fixture.waitForTimer(.seconds(1))
        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(2)
        #expect(await fixture.limiter.queuedCount == 1)
        try await fixture.transport.respond(1, headers: headers)
        try await fixture.waitForTimer(.seconds(1))
        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await first.value
        _ = try await second.value
    }

    @Test(arguments: [false, true])
    func unsentHandoffRefundsOnlyItsUnchangedWindow(snapshotChanged: Bool) async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        let routeKey = RESTRateLimiter.RouteKey(method: .get, template: route.template, major: route.major)
        try await fixture.reply(.get, to: route, headers: [
            "X-RateLimit-Remaining": snapshotChanged ? "2" : "1", "X-RateLimit-Reset-After": "2",
        ])
        let unsent = try await fixture.limiter.acquire(routeKey)
        if snapshotChanged {
            let peer = try await fixture.limiter.acquire(routeKey)
            let (_, response) = try httpResponse(route.url, headers: [
                "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
            ])
            let http = try #require(response as? HTTPURLResponse)
            _ = await fixture.limiter.complete(peer, response: http, payload: nil)
        }
        await fixture.limiter.abandon(unsent, sent: false)

        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        if snapshotChanged {
            try await fixture.waitForTimer(.seconds(2))
            #expect(await fixture.transport.count == 1)
            fixture.time.advance(by: .seconds(2))
        }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await waiting.value
    }
}

private extension RESTFixture {
    func reply(_ method: DiscordHTTPMethod, to route: DiscordRoute, headers: [String: String] = [:]) async throws {
        let index = await transport.count
        let request = Task { try await client.send(method, to: route) }
        defer { request.cancel() }
        try await waitForRequests(index + 1)
        try await transport.respond(index, headers: headers)
        _ = try await request.value
    }
}
