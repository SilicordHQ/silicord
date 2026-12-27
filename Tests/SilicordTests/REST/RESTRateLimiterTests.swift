import Testing
@testable import Silicord

@Suite struct RESTRateLimiterTests {
    @Test func sharedBucketBlocksKnownAliasesButNotAnotherMajorResource() async throws {
        let fixture = try RESTFixture(policy: .init(invalidBudget: 1))
        let channel = try channelRoute("1")
        let message = try channelRoute("1", message: "11")
        let otherResource = try channelRoute("2", message: "11")

        let burst = [
            "X-RateLimit-Bucket": "shared-bucket", "X-RateLimit-Limit": "5",
            "X-RateLimit-Remaining": "4", "X-RateLimit-Reset-After": "10",
        ]
        let seedChannel = Task { try await fixture.client.send(.get, to: channel) }
        defer { seedChannel.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: burst)
        _ = try await seedChannel.value

        let seedMessage = Task { try await fixture.client.send(.delete, to: message) }
        defer { seedMessage.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1, headers: burst)
        _ = try await seedMessage.value

        let limited = Task { try await fixture.client.send(.get, to: channel) }
        defer { limited.cancel() }
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2, status: 429, headers: [
            "X-RateLimit-Bucket": "shared-bucket", "X-RateLimit-Scope": "shared",
            "X-RateLimit-Remaining": "3", "X-RateLimit-Reset-After": "10", "Retry-After": "2.5",
        ])
        try await fixture.waitForQueue(1)

        let alias = Task { try await fixture.client.send(.delete, to: message) }
        defer { alias.cancel() }
        try await fixture.waitForQueue(2)
        let independent = Task { try await fixture.client.send(.delete, to: otherResource) }
        defer { independent.cancel() }
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3, headers: burst)
        _ = try await independent.value

        try await fixture.waitForTimer(.milliseconds(2_500))
        fixture.time.advance(by: .seconds(2))
        #expect(await fixture.transport.count == 4)
        fixture.time.advance(by: .milliseconds(500))
        try await fixture.waitForRequests(6)
        try await fixture.transport.respond(4)
        try await fixture.transport.respond(5)
        _ = try await limited.value
        _ = try await alias.value
    }

    @Test func coldRoutesDistinguishMethodsAndNormalizeMinorParameters() async throws {
        let fixture = try RESTFixture()
        let routeA = try channelRoute("1", message: "11")
        let routeB = try channelRoute("1", message: "12")
        let first = Task { try await fixture.client.send(.get, to: routeA) }
        defer { first.cancel() }
        try await fixture.waitForRequests(1)
        let sameTemplate = Task { try await fixture.client.send(.get, to: routeB) }
        defer { sameTemplate.cancel() }
        try await fixture.waitForQueue(1)

        let otherMethod = Task { try await fixture.client.send(.delete, to: routeB) }
        defer { otherMethod.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await otherMethod.value
        #expect(await fixture.transport.count == 2)

        try await fixture.transport.respond(0)
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await first.value
        _ = try await sameTemplate.value
    }

    @Test func knownCapacityIsReservedAndOutOfOrderRepliesCannotRestoreIt() async throws {
        let fixture = try RESTFixture()
        let route = try channelRoute("1")
        let seed = Task { try await fixture.client.send(.get, to: route) }
        defer { seed.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: [
            "X-RateLimit-Bucket": "burst", "X-RateLimit-Limit": "3",
            "X-RateLimit-Remaining": "2", "X-RateLimit-Reset-After": "1",
        ])
        _ = try await seed.value

        let first = Task { try await fixture.client.send(.get, to: route) }
        let second = Task { try await fixture.client.send(.get, to: route) }
        defer { first.cancel(); second.cancel() }
        try await fixture.waitForRequests(3)
        let waiting = Task { try await fixture.client.send(.get, to: route) }
        defer { waiting.cancel() }
        try await fixture.waitForQueue(1)

        try await fixture.transport.respond(2, headers: [
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "1",
        ])
        try await fixture.transport.respond(1, headers: [
            "X-RateLimit-Remaining": "2", "X-RateLimit-Reset-After": "1",
        ])
        _ = try await first.value
        _ = try await second.value
        #expect(await fixture.limiter.queuedCount == 1)
        #expect(await fixture.transport.count == 3)

        try await fixture.waitForTimer(.seconds(1))
        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3)
        _ = try await waiting.value
    }

    @Test(arguments: ["body", "scope", "header"])
    func global429BlocksUnrelatedRoutesAndUsesTheLongerRetrySignal(source: String) async throws {
        let fixture = try RESTFixture()
        let limited = Task { try await fixture.client.send(.post, to: channelRoute("1")) }
        defer { limited.cancel() }
        try await fixture.waitForRequests(1)
        var headers = ["Retry-After": "2.5"]
        if source == "scope" { headers["X-RateLimit-Scope"] = "global" }
        if source == "header" { headers["X-RateLimit-Global"] = "true" }
        let body = source == "body" ? #"{"global":true,"retry_after":1}"# : #"{"retry_after":1}"#
        try await fixture.transport.respond(0, status: 429, headers: headers, body: body)
        try await fixture.waitForQueue(1)
        let unrelated = Task { try await fixture.client.send(.get, to: channelRoute("2")) }
        defer { unrelated.cancel() }
        try await fixture.waitForQueue(2)

        try await fixture.waitForTimer(.milliseconds(2_500))
        fixture.time.advance(by: .seconds(2))
        #expect(await fixture.transport.count == 1)
        fixture.time.advance(by: .milliseconds(500))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(1)
        try await fixture.transport.respond(2)
        _ = try await limited.value
        _ = try await unrelated.value
    }

    @Test func rateLimitRetriesAreBounded() async throws {
        let fixture = try RESTFixture()
        let request = Task { try await fixture.client.send(.post, to: channelRoute("1")) }
        defer { request.cancel() }

        for index in 0..<3 {
            try await fixture.waitForRequests(index + 1)
            try await fixture.transport.respond(index, status: 429, headers: [
                "X-RateLimit-Scope": "user", "Retry-After": "0.25",
            ])
            if index < 2 {
                try await fixture.waitForQueue(1)
                fixture.time.advance(by: .milliseconds(250))
            }
        }
        let error = await #expect(throws: DiscordAPIError.self) { try await request.value }
        #expect(error?.statusCode == 429)
        #expect(error?.retryAfter == 0.25)
        #expect(error?.rateLimitScope == .user)
        #expect(await fixture.transport.count == 3)
    }

    @Test func malformedRelativeTimingFallsBackToAbsoluteReset() async throws {
        let fixture = try RESTFixture()
        let request = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { request.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 429, headers: [
            "Retry-After": "NaN", "X-RateLimit-Reset-After": "-3", "X-RateLimit-Reset": "1700000001.5",
            "X-RateLimit-Limit": "bad", "X-RateLimit-Remaining": "18446744073709551615",
        ])
        try await fixture.waitForQueue(1)
        try await fixture.waitForTimer(.milliseconds(1_500))
        fixture.time.advance(by: .seconds(1))
        #expect(await fixture.transport.count == 1)
        fixture.time.advance(by: .milliseconds(500))
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await request.value
    }

    @Test func missingRetryTimingDoesNotAuthorizeAnAutomaticRetry() async throws {
        let fixture = try RESTFixture()
        let request = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { request.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 429, headers: ["Retry-After": "inf"], body:
            #"{"retry_after":"invalid","message":"Slow down"}"#)
        let error = await #expect(throws: DiscordAPIError.self) { try await request.value }
        #expect(error?.retryAfter == nil)
        #expect(await fixture.transport.count == 1)

        let later = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { later.cancel() }
        try await fixture.waitForQueue(1)
        fixture.time.advance(by: .seconds(5))
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await later.value
    }

    @Test func aLimitWithoutRemainingDoesNotGrantUnobservedCapacity() async throws {
        let fixture = try RESTFixture()
        let seed = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { seed.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: [
            "X-RateLimit-Limit": "10", "X-RateLimit-Reset-After": "0.5",
        ])
        _ = try await seed.value

        let waiting = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { waiting.cancel() }
        try await fixture.waitForTimer(.milliseconds(500))
        #expect(await fixture.transport.count == 1)
        fixture.time.advance(by: .milliseconds(500))
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await waiting.value
    }

    @Test func queueBoundAndCancellationReleaseBothQueueAndFlightSlots() async throws {
        let fixture = try RESTFixture(policy: .init(maximumInFlight: 1, maximumQueued: 1))
        let active = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { active.cancel() }
        try await fixture.waitForRequests(1)

        let firstWaiter = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { firstWaiter.cancel() }
        try await fixture.waitForQueue(1)
        await #expect(throws: DiscordRESTError.overloaded) {
            try await fixture.client.send(.get, to: channelRoute("2"))
        }

        firstWaiter.cancel()
        await #expect(throws: CancellationError.self) { try await firstWaiter.value }
        #expect(await fixture.limiter.queuedCount == 0)

        let next = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { next.cancel() }
        try await fixture.waitForQueue(1)
        active.cancel()
        await #expect(throws: CancellationError.self) { try await active.value }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await next.value
    }

    @Test func globalPacingAndInvalidRequestBudgetAlsoApplyWithout429s() async throws {
        let fixture = try RESTFixture(policy: .init(startsPerSecond: 1, invalidBudget: 1))
        let denied = Task { try await fixture.client.send(.get, to: channelRoute("1")) }
        defer { denied.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 403)
        let error = await #expect(throws: DiscordAPIError.self) { try await denied.value }
        #expect(error?.statusCode == 403)

        let second = Task { try await fixture.client.send(.get, to: channelRoute("2")) }
        defer { second.cancel() }
        try await fixture.waitForQueue(1)
        fixture.time.advance(by: .seconds(599))
        #expect(await fixture.transport.count == 1)
        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        _ = try await second.value

        let third = Task { try await fixture.client.send(.get, to: channelRoute("3")) }
        defer { third.cancel() }
        try await fixture.waitForQueue(1)
        fixture.time.advance(by: .seconds(1))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2)
        _ = try await third.value
    }
}
