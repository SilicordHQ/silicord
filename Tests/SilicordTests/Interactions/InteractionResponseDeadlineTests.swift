import Foundation
import Synchronization
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct InteractionResponseDeadlineTests {
    @Test func retryOnlyAfterExplicit429AndKeepTheOriginalACKBudget() async throws {
        let f = try InteractionResponseFixture([
            interactionReply(429, #"{"retry_after":0.25}"#), interactionReply(),
        ])
        let receipt = try f.receipt(receivedAgo: .seconds(1))
        guard case .command(let responder) = try await f.runtime.capability(for: receipt),
              case .slashCommand(let command) = receipt.observation else { throw FixtureError.missingRequest }
        let reply = Task { try await responder.deferReply() }
        try await eventually { await f.transport.limiter.queuedCount == 1 }
        #expect(await f.wire.count == 1)
        f.time.advance(by: .milliseconds(249))
        #expect(await f.wire.count == 1)
        f.time.advance(by: .milliseconds(1))
        try await reply.value
        #expect(await f.wire.count == 2)
        for index in 0..<2 {
            try await expectInteractionRequest(f.wire.request(index), method: "POST",
                path: "/interactions/\(command.interaction.id)/\(responseToken)/callback", json: #"{"type":5}"#)
        }
        let first = try await f.wire.request(0)
        let second = try await f.wire.request(1)
        #expect(first.urlRequest.timeoutInterval == 1.25)
        #expect(second.urlRequest.timeoutInterval == 1)
        await f.runtime.shutdown()
    }

    @Test func a429BeyondTheDeadlineDoesNotScheduleARetry() async throws {
        let f = try InteractionResponseFixture([
            interactionReply(429, #"{"retry_after":2.0,"message":"\#(responseToken)"}"#, headers: ["X-RateLimit-Scope": "shared"]),
        ])
        let responder = try await f.command(receivedAgo: .seconds(1))
        await #expect(throws: DiscordInteractionResponseError.rateLimited(retryAfter: 2, scope: .shared)) {
            try await responder.deferReply()
        }
        #expect(await f.wire.count == 1)
        #expect(await f.transport.limiter.queuedCount == 0)
        await f.runtime.shutdown()
    }

    @Test func rateLimitQueueExpiresWhileTheServerBucketIsStillClosed() async throws {
        let f = try InteractionResponseFixture([
            interactionReply(429, #"{"retry_after":0.25}"#, headers: [
                "X-RateLimit-Bucket": "cooldown", "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "5",
            ]),
        ])
        let responder = try await f.command(receivedAgo: .seconds(1))
        let reply = Task { try await responder.deferReply() }
        try await eventually { await f.transport.limiter.queuedCount == 1 }
        f.time.advance(by: .milliseconds(1_250))
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentDeadlineExceeded) { try await reply.value }
        #expect(await f.wire.count == 1)
        #expect(await f.transport.limiter.queuedCount == 0)
        await f.runtime.shutdown()
    }

    @Test func cancellationBeforeRateLimitAdmissionSendsNothingAndAllowsAnExplicitReply() async throws {
        let f = try InteractionResponseFixture([interactionReply()])
        let limiter = f.transport.limiter
        let initial = try await limiter.acquire(.init(method: .get, template: [.literal("seed")], major: []))
        let url = try #require(URL(string: "https://discord.com"))
        let limit = try #require(HTTPURLResponse(url: url, statusCode: 429, httpVersion: nil, headerFields: [
            "Retry-After": "0.5", "X-RateLimit-Scope": "global",
        ]))
        _ = await limiter.complete(initial, response: limit, payload: nil)
        let responder = try await f.command()
        let cancelled = Task { try await responder.deferReply() }
        try await eventually { await limiter.queuedCount == 1 }
        cancelled.cancel()
        await #expect(throws: CancellationError.self) { try await cancelled.value }
        #expect(await f.wire.count == 0)
        #expect(await limiter.queuedCount == 0)
        f.time.advance(by: .milliseconds(500))
        try await responder.deferReply()
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }

    @Test(arguments: [false, true])
    func deadlineCancelsAnActiveTransportWithoutOverwritingKnownHTTPStatus(accepted: Bool) async throws {
        let f = InteractionResponseFixture(cancellation: accepted ? .waitForReply : .unconfirmed)
        let responder = try await f.command(receivedAgo: .seconds(1))
        let callback = Task { try await responder.deferReply() }
        try await f.waitForRequests(1)
        f.time.advance(by: .milliseconds(1_250))
        try await eventually { await f.wire.cancelled.contains(0) }
        if accepted {
            try await f.wire.release(0, with: interactionReply())
            try await callback.value
            await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
                try await responder.deferReply()
            }
        } else {
            await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
                try await callback.value
            }
        }
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }

    @Test func expiryCancelsAnActiveFollowUpAndNeverRetriesIt() async throws {
        let f = try InteractionResponseFixture([interactionCallbackReply()])
        let responder = try await f.command()
        _ = try await responder.reply("accepted")
        f.time.advance(by: .seconds(899))
        let followUp = Task { try await responder.createFollowUp("maybe sent") }
        try await f.waitForRequests(2)
        f.time.advance(by: .milliseconds(500))
        await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
            try await followUp.value
        }
        await #expect(throws: DiscordInteractionResponseError.tokenExpired) { try await responder.original() }
        #expect(await f.wire.count == 2)
        await f.runtime.shutdown()
    }

    @Test func oldReceiptsAndReplaysCannotObtainFreshACKBudgets() async throws {
        let f = try InteractionResponseFixture([interactionReply()])
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentDeadlineExceeded) {
            try await f.command(index: 1, receivedAgo: .seconds(3))
        }
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentDeadlineExceeded) {
            try await f.command(index: 2, createdAgo: 4)
        }
        await #expect(throws: DiscordInteractionResponseError.tokenExpired) {
            try await f.command(index: 3, createdAgo: 902)
        }
        #expect(await f.wire.count == 0)
        // Small observed skew does not make a new receipt stale.
        let responder = try await f.command(index: 4, createdAgo: -0.2)
        try await responder.deferReply()
        #expect(await f.wire.count == 1)
        let request = try await f.wire.request(0)
        #expect(request.urlRequest.timeoutInterval == 2.25)
        await f.runtime.shutdown()
    }

    @Test func ackAndReplayDoNotRestartTokenLifetimeAndRateMetadataExpires() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(),
            interactionReply(200, interactionMessage(), headers: ["X-RateLimit-Bucket": "learned"]),
        ], capacity: 1)
        let responder = try await f.command()
        f.time.advance(by: .seconds(1))
        _ = try await responder.reply("confirmed")
        _ = try await responder.original()
        #expect(await f.transport.limiter.trackedRouteCount > 0)
        await #expect(throws: DiscordInteractionResponseError.overloaded) { try await f.command(index: 2) }

        f.time.advance(by: .seconds(897))
        let replay = try await f.command(token: secondaryResponseToken)
        await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) { try await replay.deferReply() }
        f.time.advance(by: .milliseconds(1_500))
        try await eventually { await f.transport.limiter.trackedRouteCount == 0 }
        await #expect(throws: DiscordInteractionResponseError.tokenExpired) { try await responder.original() }
        await #expect(throws: DiscordInteractionResponseError.tokenExpired) { try await replay.original() }
        #expect(await f.wire.count == 2)
        _ = try await f.command(index: 2)
        await f.runtime.shutdown()
    }

    @Test func cooldownIsPartitionedByOpaqueWebhookIdentity() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(), interactionCallbackReply(),
            interactionReply(429, #"{"retry_after":0.5}"#, headers: [
                "X-RateLimit-Scope": "shared", "X-RateLimit-Bucket": "shared-hash",
            ]),
            interactionReply(200, interactionMessage(id: 501), headers: ["X-RateLimit-Bucket": "shared-hash"]),
            interactionReply(200, interactionMessage(), headers: ["X-RateLimit-Bucket": "shared-hash"]),
        ])
        let a = try await f.command()
        let b = try await f.command(index: 2, token: secondaryResponseToken)
        _ = try await a.reply("a")
        _ = try await b.reply("b")
        let waiting = Task { try await a.original() }
        try await eventually { await f.transport.limiter.queuedCount == 1 }
        #expect(try await b.original().message.id == MessageID("501"))
        let bRequest = try await f.wire.request(3)
        try expectInteractionRequest(bRequest, method: "GET", path: "/webhooks/102/\(secondaryResponseToken)/messages/@original")
        f.time.advance(by: .milliseconds(500))
        #expect(try await waiting.value.message.id == MessageID("500"))
        #expect(await f.wire.count == 5)
        await f.runtime.shutdown()
    }

    @Test func botAndInteractionGlobalLimitsDoNotBlockEachOther() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(), interactionReply(429, #"{"retry_after":0.5,"global":true}"#),
            interactionReply(200, interactionMessage()),
        ])
        let botLimiter = RESTRateLimiter(clock: f.time.clock)
        let botCalls = Mutex(0)
        let bot = try DiscordRESTClient(botToken: fixtureToken, limiter: botLimiter) { request in
            let call = botCalls.withLock { $0 += 1; return $0 }
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
            if call == 1 {
                return try httpResponse(request.url, status: 429, headers: ["Retry-After": "120", "X-RateLimit-Global": "true"])
            }
            return try httpResponse(request.url)
        }
        let channel = try channelRoute("123")
        do {
            _ = try await bot.send(.get, to: channel)
            Issue.record("Expected the initial bot limit.")
        } catch {
            #expect((error as? DiscordAPIError)?.retryAfter == 120)
        }
        let responder = try await f.command()
        _ = try await responder.reply("bot limiter does not apply")
        f.time.advance(by: .seconds(120))
        let waiting = Task { try await responder.original() }
        try await eventually { await f.transport.limiter.queuedCount == 1 }
        _ = try await bot.send(.get, to: channel)
        #expect(botCalls.withLock { $0 } == 2)
        #expect(await f.transport.limiter.queuedCount == 1)
        f.time.advance(by: .milliseconds(500))
        #expect(try await waiting.value.message.id == MessageID("500"))
        await f.runtime.shutdown()
    }
}
