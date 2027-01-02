import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordRESTEndpointTests {
    private static let user = """
        {"id":"100","username":"fixture-bot","discriminator":"0","global_name":null,
         "avatar":null,"bot":true,"public_flags":0,"future":{"enabled":true}}
        """
    private static let channel = """
        {"id":"200","type":901,"guild_id":"300","name":"fixture-channel","topic":null,
         "last_message_id":"400","position":1,"permission_overwrites":[]}
        """
    static let message = """
        {"id":"400","channel_id":"200","author":{"id":"100","username":"fixture-bot",
         "discriminator":"0","avatar":null,"global_name":null,"bot":true},
         "content":"hello","timestamp":"2026-12-27T09:00:00.125000+00:00","edited_timestamp":null,
         "tts":false,"mention_everyone":false,"mentions":[],"mention_roles":[],"attachments":[],
         "embeds":[],"pinned":false,"type":902,"components":[],"flags":0}
        """
    static let signedURLMarker = "fixture-private-signature"
    static let richMessage = """
        {"id":"400","channel_id":"200","author":{"id":"100","username":"fixture-bot","avatar":null},
         "content":"","timestamp":"2026-12-27T09:00:00.125Z","edited_timestamp":null,
         "tts":false,"mention_everyone":false,"mentions":[],"pinned":false,"type":902,
         "flags":9223372036854775876,
         "embeds":[{"type":"future-embed","title":"Fixture","description":"Preview","url":"https://example.test",
           "timestamp":"2026-12-27T10:00:00.125+01:00","color":1193046,"flags":18446744073709551615,
           "footer":{"text":"Footnote","icon_url":"https://example.test/icon?hm=\(signedURLMarker)"},
           "image":{"url":"attachment://fixture.ogg","proxy_url":"https://example.test/image?hm=\(signedURLMarker)",
             "width":100,"height":150,"flags":9223372036854775840},
           "thumbnail":{"url":"https://example.test/thumb"},"video":{"proxy_url":"https://example.test/video"},
           "audio":{"url":"https://example.test/audio","content_type":"audio/ogg"},
           "provider":{"name":"Provider"},"author":{"name":"Author","proxy_icon_url":"https://example.test/icon"},
           "fields":[{"name":"One","value":"First","inline":false},{"name":"Two","value":"Second"}]}],
         "attachments":[{"id":"987","filename":"fixture.ogg","title":"Fixture audio","description":"Recording",
           "content_type":"audio/ogg","size":9007199254740993,"height":null,
           "url":"https://example.test/attachment?hm=\(signedURLMarker)",
           "proxy_url":"https://example.test/proxy?hm=\(signedURLMarker)","ephemeral":true,
           "duration_secs":2.5,"waveform":"AAEC","flags":9223372036854775808}]}
        """

    @Test func identityUsesTheCurrentUserRoute() async throws {
        let client = try mock(method: .get, path: "/api/v10/users/@me", response: Self.user)
        let user = try await client.currentUser()
        #expect(user.id == UserID(rawValue: 100))
        #expect(user.username == "fixture-bot")
        #expect(user.discriminator == "0")
        #expect(user.isBot == true)
        #expect(user.globalName == nil)
        #expect(user.avatar == nil)
    }

    @Test func channelPreservesUnknownTypeAndHandlesMissingAndNullableFields() async throws {
        let id = ChannelID(rawValue: 200)
        let client = try mock(method: .get, path: "/api/v10/channels/200", response: Self.channel)
        let channel = try await client.channel(id)
        #expect(channel.id == id)
        #expect(channel.guildID == GuildID(rawValue: 300))
        #expect(channel.type == 901)
        #expect(channel.name == "fixture-channel")
        #expect(channel.topic == nil)

        let direct = try mock(method: .get, path: "/api/v10/channels/200", response: #"""
            {"id":"200","type":1,"name":null,"recipients":[]}
            """#)
        let dm = try await direct.channel(id)
        #expect(dm.guildID == nil)
        #expect(dm.name == nil)
        #expect(dm.topic == nil)
    }

    @Test func fetchMessagePreservesTypeAndDecodesFractionalTimestamp() async throws {
        let client = try mock(method: .get, path: "/api/v10/channels/200/messages/400", response: Self.message)
        let message = try await client.message(.init(rawValue: 400), in: .init(rawValue: 200))
        #expect(message.id == MessageID(rawValue: 400))
        #expect(message.channelID == ChannelID(rawValue: 200))
        #expect(message.author.id == .user(UserID(rawValue: 100)))
        #expect(message.author.isBot == true)
        #expect(message.content == "hello")
        #expect(message.type == 902)
        #expect(message.timestamp.timeIntervalSince1970 == 1_798_362_000.125)
        #expect(message.editedTimestamp == nil)
        #expect(message.embeds.isEmpty)
        #expect(message.attachments.isEmpty)
        #expect(message.flags == [])
    }

    @Test func fetchMessageDecodesReceivedEmbedsAttachmentsAndFlags() async throws {
        let client = try mock(method: .get, path: "/api/v10/channels/200/messages/400", response: Self.richMessage)
        let message = try await client.message(.init(rawValue: 400), in: .init(rawValue: 200))
        let flags = try #require(message.flags)
        #expect(flags.contains([.suppressEmbeds, .ephemeral]))
        #expect(flags.rawValue == (UInt64(1) << 63 | 68))
        let embed = try #require(message.embeds.first)
        #expect(embed.type == "future-embed")
        #expect(embed.title == "Fixture")
        #expect(embed.timestamp == message.timestamp)
        #expect(embed.color == 0x123456)
        #expect(embed.flags == UInt64.max)
        #expect(embed.footer?.text == "Footnote")
        #expect(embed.image?.url == "attachment://fixture.ogg")
        #expect(embed.image?.height == 150)
        #expect(embed.image?.flags == (UInt64(1) << 63 | 32))
        #expect(embed.thumbnail?.url == "https://example.test/thumb")
        #expect(embed.video?.url == nil)
        #expect(embed.video?.proxyURL == "https://example.test/video")
        #expect(embed.audio?.contentType == "audio/ogg")
        #expect(embed.provider?.name == "Provider")
        #expect(embed.author?.proxyIconURL == "https://example.test/icon")
        #expect(embed.fields?.map(\.value) == ["First", "Second"])
        #expect(embed.fields?.map(\.isInline) == [false, nil])

        let attachment: DiscordInteractionAttachment = try #require(message.attachments.first)
        #expect(attachment.id == AttachmentID(rawValue: 987))
        #expect(attachment.filename == "fixture.ogg")
        #expect(attachment.size == 9_007_199_254_740_993)
        #expect(attachment.height == nil)
        #expect(attachment.url.hasSuffix(Self.signedURLMarker))
        #expect(attachment.proxyURL?.hasSuffix(Self.signedURLMarker) == true)
        #expect(attachment.isEphemeral == true)
        #expect(attachment.duration == 2.5)
        #expect(attachment.waveform == "AAEC")
        #expect(attachment.flags == 1 << 63)
        expectRedacted(message, markers: [Self.signedURLMarker])
        expectRedacted(attachment, markers: [Self.signedURLMarker])
        expectRedacted(embed.footer, markers: [Self.signedURLMarker])
        expectRedacted(embed.image, markers: [Self.signedURLMarker])
    }

    @Test func webhookAuthorAndEditedTimestampDecodeWithoutAFullUser() async throws {
        let response = """
            {"id":"400","channel_id":"200","webhook_id":"500","author":{"id":"500","username":"fixture-hook",
             "avatar":null},"content":"","timestamp":"2026-12-27T09:00:00Z","edited_timestamp":"2026-12-27T10:00:00Z",
             "tts":false,"mention_everyone":false,"mentions":[],"mention_roles":[],"attachments":[],
             "embeds":[],"pinned":true,"type":0}
            """
        let client = try mock(method: .get, path: "/api/v10/channels/200/messages/400", response: response)
        let message = try await client.message(.init(rawValue: 400), in: .init(rawValue: 200))
        let edited = try #require(message.editedTimestamp)
        #expect(edited.timeIntervalSince(message.timestamp) == 3_600)
        #expect(message.author.id == .webhook(WebhookID(rawValue: 500)))
        #expect(message.author.avatar == nil)
        #expect(message.content.isEmpty)
        #expect(message.isPinned)
    }

    @Test func postingPreservesTextAndSuppressesAllMentionsByDefault() async throws {
        let text = "  @everyone <@100> <@&300> @here 🫖\n"
        let client = try postMock(text: text, parse: [])
        let message = try await client.createMessage(text, in: .init(rawValue: 200))
        #expect(message.id == MessageID(rawValue: 400))
    }

    @Test func postingAcceptsAnExplicitMentionPolicyAtTheContentLimit() async throws {
        let text = String(repeating: "é", count: 2_000)
        let client = try postMock(text: text, parse: ["roles", "users"])
        _ = try await client.createMessage(text, in: .init(rawValue: 200), allowedMentions: [.users, .roles])
    }

    @Test func invalidPlainTextNeverReachesTheTransport() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid content reached the transport.")
            throw FixtureError.missingRequest
        }
        let id = ChannelID(rawValue: 200)
        await #expect(throws: DiscordMessageContentError.empty) {
            try await client.createMessage("", in: id)
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await client.createMessage(String(repeating: "e\u{301}", count: 1_001), in: id)
        }
    }

    @Test(arguments: [
        Self.message.replacingOccurrences(of: "\"edited_timestamp\":null,", with: ""),
        Self.message.replacingOccurrences(of: "\"content\":\"hello\"", with: "\"content\":null"),
        Self.message.replacingOccurrences(of: "\"400\"", with: "400"),
        Self.message.replacingOccurrences(of: "2026-12-27T09:00:00.125000+00:00", with: "invalid"),
        Self.message.replacingOccurrences(of: #""flags":0"#, with: #""flags":-1"#),
        Self.richMessage.replacingOccurrences(of: "2026-12-27T10:00:00.125+01:00", with: "invalid"),
        Self.richMessage.replacingOccurrences(of: #""size":9007199254740993"#, with: #""size":-1"#),
    ])
    func malformedMessagesFailDecoding(response: String) async throws {
        let client = try mock(method: .get, path: "/api/v10/channels/200/messages/400", response: response)
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await client.message(.init(rawValue: 400), in: .init(rawValue: 200))
        }
    }

    @Test func malformedRequiredUserAndChannelFieldsFailDecoding() async throws {
        let identity = try mock(
            method: .get, path: "/api/v10/users/@me",
            response: #"{ "id":"100","username":"fixture-bot","discriminator":"0","avatar":null }"#
        )
        await #expect(throws: DiscordRESTError.decodingFailed) { try await identity.currentUser() }

        let channel = try mock(method: .get, path: "/api/v10/channels/200", response: #"{"id":"200","type":"0"}"#)
        await #expect(throws: DiscordRESTError.decodingFailed) { try await channel.channel(.init(rawValue: 200)) }
    }

    @Test func endpointErrorsKeepHTTPStatusAndDiscordCode() async throws {
        let client = try mock(
            method: .post, path: "/api/v10/channels/200/messages", status: 403,
            response: #"{"code":50013,"message":"Missing Permissions"}"#
        )
        let failure = await #expect(throws: DiscordAPIError.self) {
            try await client.createMessage("hello", in: .init(rawValue: 200))
        }
        #expect(failure?.statusCode == 403)
        #expect(failure?.code == 50013)
    }

    @Test func deletesOneMessageWithAnEmptySuccessResponse() async throws {
        let client = try mock(method: .delete, path: "/api/v10/channels/200/messages/400", status: 204, response: "")
        try await client.deleteMessage(.init(rawValue: 400), in: .init(rawValue: 200))
    }

    @Test func deletionPreservesDiscordErrors() async throws {
        let client = try mock(
            method: .delete, path: "/api/v10/channels/200/messages/400", status: 404,
            response: #"{"code":10008,"message":"Unknown Message"}"#
        )
        let error = await #expect(throws: DiscordAPIError.self) {
            try await client.deleteMessage(.init(rawValue: 400), in: .init(rawValue: 200))
        }
        #expect(error?.statusCode == 404)
        #expect(error?.code == 10008)
    }

    private func mock(
        method: DiscordHTTPMethod, path: String, status: Int = 200, response: String
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.httpMethod == method.rawValue)
            #expect(request.url?.absoluteString == "https://discord.com" + path)
            if method == .get || method == .delete { #expect(request.httpBody == nil) }
            return try httpResponse(request.url, status: status, body: response)
        }
    }

    private func postMock(text: String, parse: [String]) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.httpMethod == "POST")
            #expect(request.url?.absoluteString == "https://discord.com/api/v10/channels/200/messages")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let data = try #require(request.httpBody)
            let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            let mentions = try #require(object["allowed_mentions"] as? [String: [String]])
            #expect(Set(object.keys) == ["content", "allowed_mentions"])
            #expect(object["content"] as? String == text)
            #expect(mentions == ["parse": parse])
            return try httpResponse(request.url, status: 200, body: Self.message)
        }
    }
}
