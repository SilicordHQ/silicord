import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordEmojiOperationTests {
    private let guild = GuildID(rawValue: 300)
    private let application = ApplicationID(rawValue: 500)
    private let channel = ChannelID(rawValue: 200)
    private let message = MessageID(rawValue: 400)
    private let emoji = EmojiID(rawValue: 600)
    private let reactions = "/channels/200/messages/400/reactions"

    private static let custom = """
        {"id":"600","name":"party_Parrot","roles":["700"],"user":{"id":"100","username":"fixture","discriminator":"0",
        "avatar":null},"require_colons":true,"managed":false,"animated":true,"available":false}
        """
    private static let minimal = #"{"id":"600","name":"party_Parrot"}"#
    private static let user = #"{"id":"100","username":"fixture","discriminator":"0","avatar":null,"global_name":null}"#

    @Test(arguments: [
        ("❤️", "%E2%9D%A4%EF%B8%8F"),
        ("👩🏽‍💻", "%F0%9F%91%A9%F0%9F%8F%BD%E2%80%8D%F0%9F%92%BB"),
        ("#️⃣", "%23%EF%B8%8F%E2%83%A3"),
        ("🏴\u{E0067}\u{E0062}\u{E0065}\u{E006E}\u{E0067}\u{E007F}",
         "%F0%9F%8F%B4%F3%A0%81%A7%F3%A0%81%A2%F3%A0%81%A5%F3%A0%81%AE%F3%A0%81%A7%F3%A0%81%BF"),
    ])
    func createsReactionWithExactlyOneEncodingPass(sequence: String, encoded: String) async throws {
        let client = try mock(.put, reactions + "/\(encoded)/@me")
        try await client.createReaction(.unicode(sequence), to: message, in: channel)
    }

    @Test func reactionDeletionUsesAllFourDocumentedPaths() async throws {
        let reaction = DiscordReactionEmoji.custom(name: "party_Parrot", id: emoji)
        let customPath = reactions + "/party_Parrot%3A600"
        try await mock(.delete, customPath + "/@me").deleteOwnReaction(reaction, from: message, in: channel)
        try await mock(.delete, customPath + "/100").deleteUserReaction(
            reaction, by: .init(rawValue: 100), from: message, in: channel
        )
        try await mock(.delete, reactions).deleteAllReactions(from: message, in: channel)
        try await mock(.delete, customPath).deleteAllReactions(for: reaction, from: message, in: channel)
    }

    @Test func reactionUserPagesUseTypedCursorAndReactionType() async throws {
        let reaction = DiscordReactionEmoji.unicode("🔥")
        let path = reactions + "/%F0%9F%94%A5"
        let first = try mock(.get, path + "?type=1&limit=100", status: 200, response: "[\(Self.user)]")
        let users = try await first.reactionUsers(for: reaction, on: message, in: channel, type: .burst, limit: 100)
        let last = try #require(users.last)
        #expect(last.id == UserID(rawValue: 100))
        #expect(last.username == "fixture")
        let next = try mock(.get, path + "?type=1&after=100&limit=1", status: 200, response: "[]")
        #expect(try await next.reactionUsers(
            for: reaction, on: message, in: channel, type: .burst, after: last.id, limit: 1
        ).isEmpty)
        let defaultPage = try mock(.get, path, status: 200, response: "[]")
        _ = try await defaultPage.reactionUsers(for: reaction, on: message, in: channel)
        let normal = try mock(.get, path + "?type=0", status: 200, response: "[]")
        _ = try await normal.reactionUsers(for: reaction, on: message, in: channel, type: .normal)
    }

    @Test func guildListAndFetchDecodeEmojiMetadata() async throws {
        let list = try mock(.get, "/guilds/300/emojis", status: 200, response: "[\(Self.custom)]")
        let emojis = try await list.guildEmojis(in: guild)
        let item = try #require(emojis.first)
        #expect(emojis.count == 1)
        #expect(item.id == emoji)
        #expect(item.name == "party_Parrot")
        #expect(item.roles == [RoleID(rawValue: 700)])
        #expect(item.creator?.id == UserID(rawValue: 100))
        #expect(item.creator?.globalName == nil)
        #expect(item.isAnimated == true)
        #expect(item.isAvailable == false)
        #expect(item.isManaged == false)
        #expect(item.requiresColons == true)

        let react = try mock(.put, reactions + "/party_Parrot%3A600/@me")
        try await react.createReaction(item.reactionEmoji, to: message, in: channel)

        let fetch = try mock(.get, "/guilds/300/emojis/600", status: 200, response: Self.minimal)
        let minimal = try await fetch.guildEmoji(emoji, in: guild)
        #expect(minimal.id == emoji)
        #expect(minimal.creator == nil)
        #expect(minimal.roles == nil)
        #expect(minimal.isAnimated == nil)
    }

    @Test func guildCreateModifyDeletePreserveBodyAndAuditSemantics() async throws {
        let image = try DiscordEmojiImage(Data([1, 2, 3]), format: .webp)
        let create = try mock(
            .post, "/guilds/300/emojis", status: 201, response: Self.custom, auditHeader: "add%20%2B%20%C3%A9"
        ) { body in
            #expect(Set(body.keys) == ["name", "image", "roles"])
            #expect(body["name"] as? String == "party_Parrot")
            #expect(body["image"] as? String == "data:image/webp;base64,AQID")
            #expect(body["roles"] as? [String] == ["700"])
        }
        #expect(try await create.createGuildEmoji(
            named: "party_Parrot", image: image, in: guild, roles: [.init(rawValue: 700)], auditLogReason: "add + é"
        ).id == emoji)

        let defaultRoles = try mock(.post, "/guilds/300/emojis", status: 201, response: Self.minimal) { body in
            #expect(body["roles"] as? [String] == [])
        }
        _ = try await defaultRoles.createGuildEmoji(named: "party_Parrot", image: image, in: guild)

        let unchanged = try mock(.patch, "/guilds/300/emojis/600", status: 200, response: Self.custom) { body in
            #expect(body.keys.count == 1)
            #expect(body["name"] as? String == "party_Parrot")
        }
        _ = try await unchanged.modifyGuildEmoji(emoji, in: guild, name: "party_Parrot")

        let null = try mock(
            .patch, "/guilds/300/emojis/600", status: 200, response: Self.custom, auditHeader: "roles"
        ) { body in
            #expect(body.keys.count == 1)
            #expect(body["roles"] is NSNull)
        }
        _ = try await null.modifyGuildEmoji(emoji, in: guild, roles: .null, auditLogReason: "roles")

        for roles: [RoleID] in [[], [.init(rawValue: 700)]] {
            let replace = try mock(.patch, "/guilds/300/emojis/600", status: 200, response: Self.custom) { body in
                #expect(body.keys.count == 1)
                #expect(body["roles"] as? [String] == roles.map(\.description))
            }
            _ = try await replace.modifyGuildEmoji(emoji, in: guild, roles: .replace(roles))
        }
        try await mock(.delete, "/guilds/300/emojis/600", auditHeader: "remove").deleteGuildEmoji(
            emoji, in: guild, auditLogReason: "remove"
        )
    }

    @Test func applicationEmojiCRUDUsesItemsEnvelopeAndNoRolesOrAuditHeader() async throws {
        let path = "/applications/500/emojis"
        let list = try mock(.get, path, status: 200, response: #"{"items":[\#(Self.custom)]}"#)
        let items = try await list.applicationEmojis(in: application)
        let item = try #require(items.first)
        #expect(item.isAnimated == true)
        #expect(item.creator?.id == UserID(rawValue: 100))
        let fetch = try mock(.get, path + "/600", status: 200, response: Self.custom)
        #expect(try await fetch.applicationEmoji(emoji, in: application) == item)

        let image = try DiscordEmojiImage(Data([1, 2, 3]), format: .avif)
        let create = try mock(.post, path, status: 201, response: Self.custom) { body in
            #expect(Set(body.keys) == ["name", "image"])
            #expect(body["name"] as? String == "party_Parrot")
            #expect(body["image"] as? String == "data:image/avif;base64,AQID")
        }
        #expect(try await create.createApplicationEmoji(named: "party_Parrot", image: image, in: application) == item)

        let rename = try mock(.patch, path + "/600", status: 200, response: Self.custom) { body in
            #expect(body as? [String: String] == ["name": "party_Parrot"])
        }
        #expect(try await rename.modifyApplicationEmoji(emoji, in: application, name: "party_Parrot") == item)
        try await mock(.delete, path + "/600").deleteApplicationEmoji(emoji, in: application)
    }

    @Test func imageDataUsesMIMETypesAndChecksRawByteSize() throws {
        for (format, subtype): (DiscordEmojiImage.Format, String) in [(.jpeg, "jpeg"), (.gif, "gif"), (.png, "png")] {
            let image = try DiscordEmojiImage(Data([255]), format: format)
            let encoded = try JSONEncoder().encode(image)
            #expect(try JSONDecoder().decode(String.self, from: encoded) == "data:image/\(subtype);base64,/w==")
        }
        _ = try DiscordEmojiImage(Data(count: 256 * 1_024), format: .png)
        for count in [0, 256 * 1_024 + 1] {
            #expect(throws: DiscordEmojiRequestError.invalidImageSize) {
                try DiscordEmojiImage(Data(count: count), format: .png)
            }
        }
    }

    @Test func rejectsInvalidLimitsNamesAndPreEncodedReactionInputLocally() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid emoji request reached transport.")
            throw FixtureError.missingRequest
        }
        for limit in [0, 101] {
            await #expect(throws: DiscordEmojiRequestError.invalidReactionLimit) {
                try await client.reactionUsers(for: .unicode("🔥"), on: message, in: channel, limit: limit)
            }
        }
        for sequence in ["", "%F0%9F%94%A5", "🔥%2F"] {
            await #expect(throws: DiscordEmojiRequestError.invalidReactionEmoji) {
                try await client.createReaction(.unicode(sequence), to: message, in: channel)
            }
        }
        for sequence in ["🔥/extra", "🔥\u{000A}", "🔥\\extra", "🔥\u{202E}"] {
            await #expect(throws: DiscordRESTError.invalidRoute) {
                try await client.createReaction(.unicode(sequence), to: message, in: channel)
            }
        }
        await #expect(throws: DiscordEmojiRequestError.invalidReactionEmoji) {
            try await client.createReaction(.custom(name: "party%3A", id: emoji), to: message, in: channel)
        }

        let image = try DiscordEmojiImage(Data([1]), format: .png)
        for name in ["", "a", "sp ace", "a-b", "🔥"] {
            await #expect(throws: DiscordEmojiRequestError.invalidName) {
                try await client.createGuildEmoji(named: name, image: image, in: guild)
            }
            await #expect(throws: DiscordEmojiRequestError.invalidName) {
                try await client.modifyApplicationEmoji(emoji, in: application, name: name)
            }
        }
    }

    @Test func malformedResponsesAndPermissionErrorsPropagate() async throws {
        let invalid = try mock(.get, "/applications/500/emojis", status: 200, response: "[\(Self.custom)]")
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await invalid.applicationEmojis(in: application)
        }
        let forbidden = try mock(
            .delete, reactions, status: 403,
            response: #"{"code":50013,"message":"Missing Permissions: \#(fixtureToken)"}"#
        )
        let reactionError = await #expect(throws: DiscordAPIError.self) {
            try await forbidden.deleteAllReactions(from: message, in: channel)
        }
        #expect(reactionError?.statusCode == 403)
        #expect(reactionError?.code == 50013)
        #expect(reactionError?.message == nil)

        let guildForbidden = try mock(
            .delete, "/guilds/300/emojis/600", status: 403, response: #"{"code":50013,"message":"Missing Permissions"}"#
        )
        let emojiError = await #expect(throws: DiscordAPIError.self) {
            try await guildForbidden.deleteGuildEmoji(emoji, in: guild)
        }
        #expect(emojiError?.statusCode == 403)
        #expect(emojiError?.code == 50013)
        #expect(emojiError?.message == "Missing Permissions")
    }

    @Test func reactionRoutesShareChannelBucketAcrossEmojiAndMessageIDs() async throws {
        let fixture = try RESTFixture()
        let first = Task { try await fixture.client.createReaction(.unicode("🔥"), to: message, in: channel) }
        defer { first.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: [
            "X-RateLimit-Bucket": "react", "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
        ])
        try await first.value

        let next = Task {
            try await fixture.client.createReaction(.custom(name: "cheer", id: emoji), to: .init(rawValue: 401), in: channel)
        }
        defer { next.cancel() }
        try await fixture.waitForQueue(1)
        #expect(await fixture.transport.count == 1)
        next.cancel()
        await #expect(throws: CancellationError.self) { try await next.value }
        try await fixture.waitForQueue(0)
    }

    @Test func guildEmoji429SharesCooldownAcrossMethodsButNotGuilds() async throws {
        let fixture = try RESTFixture()
        let first = Task { try await fixture.client.guildEmojis(in: guild) }
        defer { first.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 429, headers: ["X-RateLimit-Reset-After": "60"],
                                            body: #"{"retry_after":2,"global":false}"#)
        try await fixture.waitForQueue(1)

        let second = Task { try await fixture.client.deleteGuildEmoji(emoji, in: guild) }
        defer { second.cancel() }
        try await fixture.waitForQueue(2)
        let other = Task { try await fixture.client.guildEmojis(in: .init(rawValue: 301)) }
        defer { other.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1, status: 200, body: "[]")
        _ = try await other.value

        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2, status: 200, headers: [
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "60",
        ], body: "[]")
        #expect(try await first.value.isEmpty)
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3)
        try await second.value
    }

    @Test func guildEmojiDoesNotRetryWithoutExplicitRetryTiming() async throws {
        let client = try mock(.get, "/guilds/300/emojis", status: 429, headers: ["X-RateLimit-Reset-After": "1"])
        let failure = await #expect(throws: DiscordAPIError.self) {
            try await client.guildEmojis(in: guild)
        }
        #expect(failure?.statusCode == 429)
        #expect(failure?.retryAfter == nil)
    }

    private func mock(
        _ method: DiscordHTTPMethod, _ path: String, status: Int = 204, response: String = "",
        headers: [String: String] = [:], auditHeader: String? = nil,
        inspectBody: (@Sendable ([String: Any]) -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.httpMethod == method.rawValue)
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + path)
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)
            if let inspectBody {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                inspectBody(body)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, headers: headers, body: response)
        }
    }
}
