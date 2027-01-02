import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct InteractionResponseTransportTests {
    @Test func callbackAndWebhookCRUDUseExactUnauthenticatedRoutes() async throws {
        let f = try InteractionResponseFixture([
            interactionCallbackReply(interactionMessage(content: "hi", flags: 64)),
            interactionReply(200, interactionMessage(content: "hi", flags: 64)),
            interactionReply(200, interactionMessage(content: "", flags: 64)),
            interactionReply(200, interactionMessage(id: 501, content: "next", flags: 64)),
            interactionReply(200, interactionMessage(id: 501, content: "next", flags: 64)),
            interactionReply(200, interactionMessage(id: 501, content: "edited", flags: 64)),
            interactionReply(), interactionReply(),
        ])
        let receipt = try f.receipt()
        guard case .command(let responder) = try await f.runtime.capability(for: receipt),
              case .slashCommand(let invocation) = receipt.observation else {
            Issue.record("Expected a command responder.")
            return
        }
        let id = invocation.interaction.id
        let reply = try await responder.reply("hi", visibility: .ephemeral)
        #expect(reply.message.id == MessageID("500"))
        #expect(reply.isEphemeral == true)
        #expect(try await responder.original() == reply)
        let original = try await responder.editOriginal(.init(content: .null))
        #expect(original.isEphemeral == true)
        let followUp = try await responder.createFollowUp("next", visibility: .ephemeral, allowedMentions: [.users])
        #expect(followUp.message.id == MessageID("501"))
        #expect(try await responder.followUp(followUp.message.id) == followUp)
        let edited = try await responder.editFollowUp(followUp.message.id, with: .init(
            allowedMentions: .omitted, retainedAttachments: .value([])
        ))
        #expect(edited.isEphemeral == true)
        try await responder.deleteFollowUp(followUp.message.id)
        try await responder.deleteOriginal()

        let webhook = "/webhooks/102/\(responseToken)"
        try await expectInteractionRequest(f.wire.request(0), method: "POST", path: "/interactions/\(id)/\(responseToken)/callback",
            query: "with_response=true", json: #"{"type":4,"data":{"content":"hi","flags":64,"allowed_mentions":{"parse":[]}}}"#)
        try await expectInteractionRequest(f.wire.request(1), method: "GET", path: webhook + "/messages/@original")
        try await expectInteractionRequest(f.wire.request(2), method: "PATCH", path: webhook + "/messages/@original",
            json: #"{"content":null,"allowed_mentions":{"parse":[]}}"#)
        try await expectInteractionRequest(f.wire.request(3), method: "POST", path: webhook,
            json: #"{"content":"next","flags":64,"allowed_mentions":{"parse":["users"]}}"#)
        try await expectInteractionRequest(f.wire.request(4), method: "GET", path: webhook + "/messages/501")
        try await expectInteractionRequest(f.wire.request(5), method: "PATCH", path: webhook + "/messages/501",
            json: #"{"attachments":[]}"#)
        try await expectInteractionRequest(f.wire.request(6), method: "DELETE", path: webhook + "/messages/501")
        try await expectInteractionRequest(f.wire.request(7), method: "DELETE", path: webhook + "/messages/@original")
        #expect(await f.wire.count == 8)
        expectRedacted(responder, markers: [responseToken])
        expectRedacted(reply, markers: [responseToken])
        await f.runtime.shutdown()
    }

    @Test func autocompleteSerializesEachChoiceTypeAndEmptyResults() async throws {
        let f = try InteractionResponseFixture((0..<4).map { _ in try interactionReply() })
        let text = try await f.autocomplete(index: 1, focusedType: 3)
        let integer = try await f.autocomplete(index: 2, focusedType: 4)
        let number = try await f.autocomplete(index: 3, focusedType: 10)
        let unknown = try await f.autocomplete(index: 4, focusedType: 90)
        await #expect(throws: DiscordInteractionResponseError.invalidChoices) {
            try await text.respond(with: .integers([.init(name: .init("wrong type"), value: 1)]))
        }
        await #expect(throws: DiscordInteractionResponseError.invalidChoices) {
            try await integer.respond(with: .integers([.init(name: .init("too large"), value: 9_007_199_254_740_992)]))
        }
        await #expect(throws: DiscordInteractionResponseError.invalidChoices) {
            try await number.respond(with: .numbers([.init(name: .init("infinite"), value: .infinity)]))
        }
        await #expect(throws: DiscordInteractionResponseError.invalidChoices) {
            try await text.respond(with: .strings(Array(repeating: .init(name: .init("n"), value: "v"), count: 26)))
        }
        #expect(await f.wire.count == 0)
        try await text.respond(with: .strings([.init(name: .init("abc", localizations: ["ja": "候補"]), value: "abc")]))
        try await integer.respond(with: .integers([.init(name: .init("integer"), value: 9_007_199_254_740_991)]))
        try await number.respond(with: .numbers([.init(name: .init("ratio"), value: -1.25)]))
        try await unknown.respond(with: .empty)
        let choices = [
            #"{"type":8,"data":{"choices":[{"name":"abc","name_localizations":{"ja":"候補"},"value":"abc"}]}}"#,
            #"{"type":8,"data":{"choices":[{"name":"integer","value":9007199254740991}]}}"#,
            #"{"type":8,"data":{"choices":[{"name":"ratio","value":-1.25}]}}"#,
            #"{"type":8,"data":{"choices":[]}}"#,
        ]
        for (index, focused) in [3, 4, 10, 90].enumerated() {
            let receipt = try f.receipt(index: UInt64(index + 1), focusedType: focused)
            guard case .autocomplete(let invocation) = receipt.observation else { throw FixtureError.missingRequest }
            try await expectInteractionRequest(f.wire.request(index), method: "POST",
                path: "/interactions/\(invocation.interaction.id)/\(responseToken)/callback", json: choices[index])
        }
        await #expect(throws: DiscordInteractionResponseError.alreadyAcknowledged) {
            try await integer.respond(with: .empty)
        }
        expectRedacted(integer, markers: [responseToken])
        await f.runtime.shutdown()
    }

    @Test(arguments: [
        (401, nil),
        (404, 10062),
        (404, 10015),
        (400, 50027),
    ] as [(Int, Int?)])
    func deadCredentialDoesNotRetryOrAffectOtherWebhookCredentials(status: Int, code: Int?) async throws {
        let payload = """
        {"code":\(code.map(String.init) ?? "null"),"message":"bad token: \(responseToken)"}
        """
        let f = try InteractionResponseFixture([interactionReply(status, payload), interactionReply()])
        let first = try await f.command()
        let other = try await f.command(index: 2, token: secondaryResponseToken)
        for _ in 0..<2 {
            do {
                try await first.deferReply()
                Issue.record("Expected an invalid credential error.")
            } catch {
                #expect(error as? DiscordInteractionResponseError == .invalidCredential)
                expectRedacted(error, markers: [responseToken, secondaryResponseToken])
                expectRedacted((error as NSError).userInfo, markers: [responseToken, secondaryResponseToken])
            }
        }
        try await other.deferReply()
        #expect(await f.wire.count == 2)
        await f.runtime.shutdown()
    }

    @Test func unsafeOrExcessiveCredentialsAreNotAdmitted() async throws {
        let f = InteractionResponseFixture(capacity: 1)
        for token in ["bad/path", String(repeating: "x", count: 1_025)] {
            await #expect(throws: DiscordInteractionResponseError.invalidCredential) {
                try await f.command(token: token)
            }
        }
        _ = try await f.command()
        #expect(await f.wire.count == 0)
        await f.runtime.shutdown()
    }

    @Test func nativeRedirectDelegateNeverForwardsTheRequest() async throws {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let initial = try #require(URL(string: "https://discord.com/api/v10/webhooks/102/\(responseToken)"))
        let destination = try #require(URL(string: "https://example.test/redirect"))
        let task = session.dataTask(with: initial)
        let response = try #require(HTTPURLResponse(url: initial, statusCode: 307, httpVersion: nil, headerFields: [
            "Location": destination.absoluteString,
        ]))
        let redirected = await NoRedirects().urlSession(
            session, task: task, willPerformHTTPRedirection: response, newRequest: URLRequest(url: destination)
        )
        #expect(redirected == nil)
    }

    @Test func diagnosticAndEchoedResponseDataDoNotExposeCredentials() async throws {
        let encodedToken = responseToken.utf8.map { String(format: "%%%02X", $0) }.joined()
        let f = try InteractionResponseFixture([
            interactionReply(400, #"{"code":50035,"message":"\#(responseToken)","errors":{"secret":"\#(responseToken)"}}"#),
            interactionCallbackReply(interactionMessage(content: encodedToken)),
            interactionReply(200, interactionMessage(content: "safe")),
        ])
        let responder = try await f.command()
        do {
            _ = try await responder.reply("first")
            Issue.record("Expected a rejected body.")
        } catch {
            #expect(error as? DiscordInteractionResponseError == .rejected(statusCode: 400, code: 50035))
            expectRedacted(error, markers: [responseToken, encodedToken])
            expectRedacted((error as NSError).userInfo, markers: [responseToken, encodedToken])
        }
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) {
            try await responder.reply("replacement")
        }
        let recovered = try await responder.original()
        #expect(recovered.message.content == "safe")
        expectRedacted(recovered, markers: [responseToken, encodedToken])
        expectRedacted(f.runtime, markers: [responseToken, encodedToken])
        let networkReply = try interactionReply(403, responseToken, headers: ["X-RateLimit-Bucket": responseToken])
        expectRedacted(networkReply, markers: [responseToken, encodedToken])
        await f.runtime.shutdown()
    }

    @Test func callbackAndOriginalExposeReceivedMessageResources() async throws {
        let fixture = DiscordRESTEndpointTests.richMessage
        let f = try InteractionResponseFixture([interactionCallbackReply(fixture), interactionReply(200, fixture)])
        let responder = try await f.command()
        let reply = try await responder.reply("fixture")
        #expect(reply.flags == (UInt64(1) << 63 | 68))
        #expect(reply.message.flags?.contains(.ephemeral) == true)
        #expect(reply.isEphemeral == true)
        #expect(reply.message.embeds.first?.type == "future-embed")
        #expect(reply.message.attachments.first?.filename == "fixture.ogg")
        #expect(try await responder.original() == reply)
        expectRedacted(reply, markers: [DiscordRESTEndpointTests.signedURLMarker])
        await f.runtime.shutdown()
    }

    @Test func credentialsEchoedInNestedMessageResourcesAreRejected() async throws {
        let base = interactionMessage().dropLast()
        let encodedToken = responseToken.utf8.map { String(format: "%%%02X", $0) }.joined()
        let escapedToken = responseToken.utf8.map { String(format: "\\u%04X", $0) }.joined()
        let embed = #"\#(base),"embeds":[{"fields":[{"name":"fixture","value":"\#(escapedToken)"}]}]}"#
        let attachment = #"\#(base),"attachments":[{"id":"901","filename":"fixture.txt","size":0,"url":"https://example.test","proxy_url":"https://example.test?hm=\#(encodedToken)"}]}"#
        let f = try InteractionResponseFixture([
            interactionCallbackReply(embed),
            interactionReply(200, attachment),
            interactionReply(200, DiscordRESTEndpointTests.richMessage),
        ])
        let responder = try await f.command()
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) { try await responder.reply("fixture") }
        await #expect(throws: DiscordInteractionResponseError.responseDecodingFailed) { try await responder.original() }
        #expect(try await responder.original().message.attachments.first?.filename == "fixture.ogg")
        await f.runtime.shutdown()
    }
}
