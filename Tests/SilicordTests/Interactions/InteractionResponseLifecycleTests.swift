import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct InteractionResponseLifecycleTests {
    @Test func acknowledgmentReservationIsSharedWithACopyAndReplay() async throws {
        let f = InteractionResponseFixture()
        let initial = try f.receipt()
        guard case .command(let responder) = try await f.runtime.capability(for: initial) else {
            throw FixtureError.missingRequest
        }
        let first = Task { try await responder.reply("winner") }
        try await f.waitForRequests(1)
        let replayed = try await f.command(token: secondaryResponseToken)
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentInFlight) {
            try await replayed.deferReply()
        }
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentInFlight) {
            try await responder.reply("racer")
        }
        try await f.wire.release(0, with: interactionCallbackReply())
        #expect(try await first.value.message.id == MessageID("500"))
        await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
            try await replayed.reply("again")
        }
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }

    @Test func autocompleteCannotAcknowledgeTwiceWhileARequestIsInFlight() async throws {
        let f = InteractionResponseFixture()
        let responder = try await f.autocomplete(focusedType: 3)
        let one = Task { try await responder.respond(with: .empty) }
        try await f.waitForRequests(1)
        await #expect(throws: DiscordInteractionResponseError.acknowledgmentInFlight) {
            try await responder.respond(with: .empty)
        }
        try await f.wire.release(0, with: interactionReply())
        try await one.value
        await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
            try await responder.respond(with: .empty)
        }
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }

    @Test func cancellationAfterAdmissionButProvenBeforeSendReleasesReservation() async throws {
        let f = InteractionResponseFixture(cancellation: .notSent)
        let responder = try await f.command()
        let task = Task { try await responder.deferReply() }
        try await f.waitForRequests(1)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        let retry = Task { try await responder.deferReply() }
        try await f.waitForRequests(2)
        try await f.wire.release(1, with: interactionReply())
        try await retry.value
        await f.runtime.shutdown()
    }

    @Test(arguments: [false, true])
    func cancellationAfterTransportStartsKeepsObservedSuccessOrAmbiguity(knownSuccess: Bool) async throws {
        let f = InteractionResponseFixture(cancellation: knownSuccess ? .waitForReply : .unconfirmed)
        let responder = try await f.command()
        let task = Task { try await responder.deferReply() }
        try await f.waitForRequests(1)
        task.cancel()
        try await eventually { await f.wire.cancelled.contains(0) }
        if knownSuccess {
            try await f.wire.release(0, with: interactionReply())
            try await task.value
            await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
                try await responder.reply("duplicate")
            }
        } else {
            let unknown = DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)
            await #expect(throws: unknown) { try await task.value }
            await #expect(throws: unknown) { try await responder.reply("duplicate") }
        }
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }

    @Test(arguments: [(400, 40060), (502, nil), (307, nil)] as [(Int, Int?)])
    func ambiguousCallbackCannotBeRepeatedButOriginalCanBeLookedUp(status: Int, code: Int?) async throws {
        let body = code.map { #"{"code":\#($0),"message":"\#(responseToken)"}"# }
        let f = try InteractionResponseFixture([
            interactionReply(status, body),
            interactionReply(404, #"{"code":10008,"message":"not found"}"#),
            interactionReply(200, interactionMessage(content: "remote content")),
        ])
        let responder = try await f.command()
        let unknown = DiscordInteractionResponseError.outcomeUnknown(statusCode: status, code: code)
        await #expect(throws: unknown) { try await responder.reply("local content") }
        await #expect(throws: unknown) { try await responder.deferReply() }
        await #expect(throws: DiscordInteractionResponseError.rejected(statusCode: 404, code: 10008)) {
            try await responder.original()
        }
        #expect(try await responder.original().message.content == "remote content")
        await #expect(throws: unknown) { try await responder.reply("still unsafe") }
        await #expect(throws: unknown) { try await responder.createFollowUp("not established") }
        #expect(await f.wire.count == 3)
        await f.runtime.shutdown()
    }

    @Test func deferredCompletionIsExclusiveAndDoesNotFallBackToFollowUpPOST() async throws {
        let f = try InteractionResponseFixture([interactionReply()])
        let receipt = try f.receipt()
        guard case .command(let responder) = try await f.runtime.capability(for: receipt),
              case .slashCommand(let command) = receipt.observation else { throw FixtureError.missingRequest }
        try await responder.deferReply(visibility: .ephemeral)
        try await expectInteractionRequest(f.wire.request(0), method: "POST",
            path: "/interactions/\(command.interaction.id)/\(responseToken)/callback", json: #"{"type":5,"data":{"flags":64}}"#)
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUp("too early")
        }
        await #expect(throws: DiscordInteractionResponseError.deferredReplyRequiresText) {
            try await responder.editOriginal(.init())
        }
        let completing = Task { try await responder.editOriginal(.init(content: .value("done"))) }
        try await f.waitForRequests(2)
        await #expect(throws: DiscordInteractionResponseError.originalMutationInFlight) {
            try await responder.deleteOriginal()
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUp("still too early")
        }
        try await f.wire.release(1, with: interactionReply(200, "{"))
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) { try await completing.value }
        let follow = Task { try await responder.createFollowUp("now") }
        try await f.waitForRequests(3)
        try await f.wire.release(2, with: interactionReply(200, interactionMessage(id: 501)))
        #expect(try await follow.value.message.id == MessageID("501"))
        try await expectInteractionRequest(f.wire.request(1), method: "PATCH", path: "/webhooks/102/\(responseToken)/messages/@original",
            json: #"{"content":"done","allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(2), method: "POST", path: "/webhooks/102/\(responseToken)",
            json: #"{"content":"now","allowed_mentions":{"parse":[]}}"#)
        await f.runtime.shutdown()
    }

    @Test func ambiguousDeferredEditDoesNotUnlockFollowUps() async throws {
        let f = try InteractionResponseFixture([
            interactionReply(), .unconfirmed, interactionReply(200, interactionMessage(flags: 64)),
            interactionReply(200, interactionMessage(id: 501)),
        ])
        let responder = try await f.command()
        try await responder.deferReply(visibility: .ephemeral)
        await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
            try await responder.editOriginal(.init(content: .value("done")))
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUp("too early")
        }
        let original = try await responder.editOriginal(.init(content: .value("done")))
        #expect(original.isEphemeral == true)
        #expect(try await responder.createFollowUp("now").message.id == MessageID("501"))
        #expect(await f.wire.count == 4)
        await f.runtime.shutdown()
    }

    @Test func followUpLimitCountsKnownAndPossibleCreationsButNotRejectionsOrDeletes() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(),
            interactionReply(400, #"{"code":50035}"#),
            interactionReply(200, nil),
            .unconfirmed,
            interactionReply(200, interactionMessage(id: 501)),
            interactionReply(),
            interactionReply(200, interactionMessage(id: 502)),
            interactionReply(200, interactionMessage(id: 503)),
        ])
        let responder = try await f.command()
        _ = try await responder.reply("ready")
        await #expect(throws: DiscordInteractionResponseError.rejected(statusCode: 400, code: 50035)) {
            try await responder.createFollowUp("rejected")
        }
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) {
            try await responder.createFollowUp("one")
        }
        await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
            try await responder.createFollowUp("two maybe")
        }
        #expect(await f.wire.count == 4)
        let three = try await responder.createFollowUp("three")
        try await responder.deleteFollowUp(three.message.id)
        _ = try await responder.createFollowUp("four")
        _ = try await responder.createFollowUp("five")
        await #expect(throws: DiscordInteractionResponseError.followUpCapacityReached) {
            try await responder.createFollowUp("six")
        }
        #expect(await f.wire.count == 8)
        await f.runtime.shutdown()
    }

    @Test func serverFollowUpLimitIsAuthoritativeEvenWithoutLocalCount() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(), interactionReply(400, #"{"code":40094,"message":"\#(responseToken)"}"#),
            interactionReply(200, interactionMessage()),
        ])
        let responder = try await f.command(source: responseGuildSource)
        _ = try await responder.reply("ready")
        for _ in 0..<2 {
            await #expect(throws: DiscordInteractionResponseError.followUpLimitReached) {
                try await responder.createFollowUp("blocked")
            }
        }
        #expect(try await responder.original().message.id == MessageID("500"))
        #expect(await f.wire.count == 3)
        await f.runtime.shutdown()
    }

    @Test func responseOperationCapacityDoesNotConsumeAnUnsentReservation() async throws {
        let f = InteractionResponseFixture(maximumOperations: 1)
        let first = try await f.command()
        let second = try await f.command(index: 2, token: secondaryResponseToken)
        let holding = Task { try await first.deferReply() }
        try await f.waitForRequests(1)
        await #expect(throws: DiscordInteractionResponseError.overloaded) { try await second.deferReply() }
        try await f.wire.release(0, with: interactionReply())
        try await holding.value
        let retry = Task { try await second.deferReply() }
        try await f.waitForRequests(2)
        try await f.wire.release(1, with: interactionReply())
        try await retry.value
        await f.runtime.shutdown()
    }

    @Test func shutdownCancelsInFlightOperationsAndInvalidatesAllCapabilities() async throws {
        let f = InteractionResponseFixture()
        let responder = try await f.command()
        let autocomplete = try await f.autocomplete(index: 2, focusedType: 3)
        let first = Task { try await responder.deferReply() }
        try await f.waitForRequests(1)
        async let one: Void = f.runtime.shutdown()
        async let two: Void = f.runtime.shutdown()
        _ = await (one, two)
        #expect(await f.wire.pendingCount == 0)
        await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
            try await first.value
        }
        await #expect(throws: DiscordInteractionResponseError.unavailable) { try await responder.original() }
        await #expect(throws: DiscordInteractionResponseError.unavailable) { try await autocomplete.respond(with: .empty) }
        await #expect(throws: DiscordInteractionResponseError.unavailable) { try await f.command(index: 3) }
        #expect(await f.wire.count == 1)
    }
}
