import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct InteractionRichResponseTests {
    @Test func richCallbacksAndWebhookOperationsUseTheExistingRoutesAndVisibility() async throws {
        let received = #"\#(interactionMessage(content: "", flags: 64).dropLast()),"embeds":[{"title":"Summary"}]}"#
        let f = try InteractionResponseFixture([
            interactionCallbackReply(received),
            interactionReply(200, received),
            interactionReply(200, interactionMessage(flags: 64)),
            interactionReply(200, interactionMessage(id: 501)),
            interactionReply(200, interactionMessage(id: 501)),
            interactionReply(200, interactionMessage(id: 501)),
            interactionReply(200, interactionMessage(id: 501)),
        ])
        let receipt = try f.receipt()
        guard case .command(let responder) = try await f.runtime.capability(for: receipt),
              case .slashCommand(let invocation) = receipt.observation else { throw FixtureError.missingRequest }
        let summary = try DiscordOutboundEmbed(title: "Summary")
        let details = try DiscordOutboundEmbed(description: "Details")
        let reply = try await responder.replyWithMessage(.init(embeds: [summary]), visibility: .ephemeral)
        #expect(reply.message.embeds.first?.title == "Summary")
        #expect(reply.isEphemeral == true)
        let original = try await responder.editOriginalMessage(embeds: .value([details]))
        #expect(original.isEphemeral == true)
        _ = try await responder.editOriginalMessage(.init(content: .value("kept")), embeds: .value([]))
        let followUp = try await responder.createFollowUpMessage(.init(
            content: "extra", embeds: [details], allowedMentions: [.users, .roles]
        ))
        #expect(followUp.isEphemeral == false)
        let id = followUp.message.id
        _ = try await responder.editFollowUpMessage(id, with: .init(retainedAttachments: .value([])), embeds: .value([summary]))
        _ = try await responder.editFollowUpMessage(id, embeds: .null)
        _ = try await responder.editFollowUpMessage(id, with: .init(content: .value("edited")), embeds: .omitted)

        let webhook = "/webhooks/102/\(responseToken)"
        let followUpPath = webhook + "/messages/501"
        try await expectInteractionRequest(f.wire.request(0), method: "POST",
            path: "/interactions/\(invocation.interaction.id)/\(responseToken)/callback", query: "with_response=true",
            json: #"{"type":4,"data":{"embeds":[{"title":"Summary"}],"flags":64,"allowed_mentions":{"parse":[]}}}"#)
        try await expectInteractionRequest(f.wire.request(1), method: "PATCH", path: webhook + "/messages/@original",
            json: #"{"embeds":[{"description":"Details"}],"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(2), method: "PATCH", path: webhook + "/messages/@original",
            json: #"{"content":"kept","embeds":[],"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(3), method: "POST", path: webhook,
            json: #"{"content":"extra","embeds":[{"description":"Details"}],"allowed_mentions":{"parse":["roles","users"]}}"#)
        try await expectInteractionRequest(f.wire.request(4), method: "PATCH", path: followUpPath,
            json: #"{"embeds":[{"title":"Summary"}],"attachments":[],"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(5), method: "PATCH", path: followUpPath,
            json: #"{"embeds":null,"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(6), method: "PATCH", path: followUpPath,
            json: #"{"content":"edited","allowed_mentions":{"parse":[]}}"#)
        #expect(await f.wire.count == 7)
        await f.runtime.shutdown()
    }

    @Test func invalidRichPayloadsDoNotReserveAcknowledgmentOrFollowUpSlots() async throws {
        let accepted = try interactionReply(200, interactionMessage(id: 501))
        let f = try InteractionResponseFixture([interactionCallbackReply(), .unconfirmed] + Array(repeating: accepted, count: 4))
        let responder = try await f.command()
        let embed = try DiscordOutboundEmbed(description: String(repeating: "x", count: 3_001))
        let longText = String(repeating: "x", count: 2_001)
        let oversizedEdit = DiscordMessageEdit(content: .value(longText))
        let tooMany = Array(repeating: embed, count: 11)
        await #expect(throws: DiscordMessageContentError.empty) {
            try await responder.replyWithMessage(.init(content: ""))
        }
        await #expect(throws: DiscordOutboundEmbed.ValidationError.tooManyEmbeds) {
            try await responder.replyWithMessage(.init(embeds: tooMany))
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await responder.replyWithMessage(.init(content: longText, embeds: [embed]))
        }
        #expect(await f.wire.count == 0)

        let reply = responder.reply
        let editOriginal = responder.editOriginal
        let editFollowUp = responder.editFollowUp
        let createFollowUp = responder.createFollowUp
        _ = try await reply("ready", .channel, [])
        let id = try #require(MessageID("501"))
        await #expect(throws: DiscordMessageContentError.tooLong) { try await editOriginal(oversizedEdit) }
        await #expect(throws: DiscordMessageContentError.tooLong) { try await editFollowUp(id, oversizedEdit) }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await responder.editOriginalMessage(oversizedEdit, embeds: .value([embed]))
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await responder.editFollowUpMessage(id, with: oversizedEdit, embeds: .value([embed]))
        }
        await #expect(throws: DiscordOutboundEmbed.ValidationError.totalTextTooLong) {
            try await responder.editOriginalMessage(embeds: .value([embed, embed]))
        }
        await #expect(throws: DiscordOutboundEmbed.ValidationError.tooManyEmbeds) {
            try await responder.editFollowUpMessage(id, embeds: .value(tooMany))
        }
        await #expect(throws: DiscordOutboundEmbed.ValidationError.totalTextTooLong) {
            try await responder.createFollowUpMessage(.init(embeds: [embed, embed]))
        }
        #expect(await f.wire.count == 1)

        await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
            try await responder.createFollowUpMessage(.init(embeds: [embed]))
        }
        #expect(await f.wire.count == 2)
        for _ in 0..<4 {
            #expect(try await responder.createFollowUpMessage(.init(embeds: [embed])).message.id == id)
        }
        await #expect(throws: DiscordInteractionResponseError.followUpCapacityReached) {
            try await createFollowUp("over budget", .channel, [])
        }
        #expect(await f.wire.count == 6)
        await f.runtime.shutdown()
    }

    @Test func embedOnlyEditCompletesDeferredOriginalAtAggregateLimit() async throws {
        let f = try InteractionResponseFixture([
            interactionReply(), interactionReply(200, interactionMessage(content: "")),
            interactionReply(200, interactionMessage(id: 501)),
        ])
        let responder = try await f.command()
        let section = String(repeating: "😀", count: 600)
        let embeds = try Array(repeating: DiscordOutboundEmbed(description: section), count: 10)
        let excess = try Array(embeds.dropLast()) + [DiscordOutboundEmbed(description: section + "x")]
        try await responder.deferReply()
        await #expect(throws: DiscordOutboundEmbed.ValidationError.totalTextTooLong) {
            try await responder.editOriginalMessage(embeds: .value(excess))
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUp("too early")
        }
        #expect(await f.wire.count == 1)
        let original = try await responder.editOriginalMessage(embeds: .value(embeds))
        let follow = try await responder.createFollowUpMessage(.init(embeds: embeds))
        #expect(original.message.id == MessageID("500"))
        #expect(follow.message.id == MessageID("501"))
        #expect(await f.wire.count == 3)
        await f.runtime.shutdown()
    }

    @Test func onlyConfirmedEmbedCompletionAllowsSeparateFollowUpCreation() async throws {
        let f = try InteractionResponseFixture([interactionReply()], cancellation: .waitForReply)
        let responder = try await f.command()
        let embed = try DiscordOutboundEmbed(title: "Ready")
        try await responder.deferReply(visibility: .ephemeral)
        for clear: DiscordMessageEditField<[DiscordOutboundEmbed]> in [.omitted, .null, .value([])] {
            await #expect(throws: DiscordMessageContentError.empty) {
                try await responder.editOriginalMessage(.init(content: .value("")), embeds: clear)
            }
        }
        #expect(await f.wire.count == 1)

        let completing = Task { try await responder.editOriginalMessage(embeds: .value([embed])) }
        try await f.waitForRequests(2)
        completing.cancel()
        try await eventually { await f.wire.cancelled.contains(1) }
        await #expect(throws: DiscordInteractionResponseError.originalMutationInFlight) {
            try await responder.editOriginalMessage(embeds: .value([embed]))
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUpMessage(.init(embeds: [embed]))
        }
        // Cancellation cannot undo a known successful PATCH, even without a readable body.
        try await f.wire.release(1, with: interactionReply(200, "{"))
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) { try await completing.value }
        let follow = Task { try await responder.createFollowUpMessage(.init(embeds: [embed]), visibility: .ephemeral) }
        try await f.waitForRequests(3)
        try await f.wire.release(2, with: interactionReply(200, interactionMessage(id: 501, flags: 64)))
        #expect(try await follow.value.message.id == MessageID("501"))
        let webhook = "/webhooks/102/\(responseToken)"
        try await expectInteractionRequest(f.wire.request(1), method: "PATCH", path: webhook + "/messages/@original",
            json: #"{"embeds":[{"title":"Ready"}],"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(2), method: "POST", path: webhook,
            json: #"{"embeds":[{"title":"Ready"}],"flags":64,"allowed_mentions":{"parse":[]}}"#)
        await f.runtime.shutdown()
    }

    @Test(arguments: [InteractionWireFixture.Cancellation.notSent, .unconfirmed])
    func rejectedOrCancelledEmbedCompletionDoesNotUnlockFollowUps(cancellation: InteractionWireFixture.Cancellation) async throws {
        let f = try InteractionResponseFixture([interactionReply(), interactionReply(400, #"{"code":50035}"#)],
            cancellation: cancellation)
        let responder = try await f.command()
        let embed = try DiscordOutboundEmbed(title: "Result")
        try await responder.deferReply()
        await #expect(throws: DiscordInteractionResponseError.rejected(statusCode: 400, code: 50035)) {
            try await responder.editOriginalMessage(embeds: .value([embed]))
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUpMessage(.init(embeds: [embed]))
        }
        let cancelled = Task { try await responder.editOriginalMessage(embeds: .value([embed])) }
        try await f.waitForRequests(3)
        cancelled.cancel()
        if cancellation == .notSent {
            await #expect(throws: CancellationError.self) { try await cancelled.value }
        } else {
            await #expect(throws: DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)) {
                try await cancelled.value
            }
        }
        await #expect(throws: DiscordInteractionResponseError.originalNotCompleted) {
            try await responder.createFollowUpMessage(.init(embeds: [embed]))
        }
        #expect(await f.wire.count == 3)
        await f.runtime.shutdown()
    }

    @Test func richAcknowledgmentUsesTheReceiptDeadlineAndCannotBeRepeatedAfterAmbiguity() async throws {
        let f = InteractionResponseFixture()
        let responder = try await f.command(receivedAgo: .seconds(1))
        let embed = try DiscordOutboundEmbed(title: "Late")
        let reply = Task { try await responder.replyWithMessage(.init(embeds: [embed])) }
        try await f.waitForRequests(1)
        f.time.advance(by: .milliseconds(1_250))
        let unknown = DiscordInteractionResponseError.outcomeUnknown(statusCode: nil, code: nil)
        await #expect(throws: unknown) { try await reply.value }
        await #expect(throws: unknown) { try await responder.replyWithMessage(.init(embeds: [embed])) }
        await #expect(throws: unknown) { try await responder.deferReply() }
        #expect(await f.wire.count == 1)
        await f.runtime.shutdown()
    }
}
