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
    private static let message = """
        {"id":"400","channel_id":"200","author":{"id":"100","username":"fixture-bot",
         "discriminator":"0","avatar":null,"global_name":null,"bot":true},
         "content":"hello","timestamp":"2026-12-27T09:00:00.125000+00:00","edited_timestamp":null,
         "tts":false,"mention_everyone":false,"mentions":[],"mention_roles":[],"attachments":[],
         "embeds":[],"pinned":false,"type":902,"components":[],"flags":0}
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
