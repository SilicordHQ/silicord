import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordGuildOperationTests {
    private let guild = GuildID(rawValue: UInt64.max)
    private let base = "/guilds/18446744073709551615"
    private static let permissions = "18446744073709551616000000001"
    private static let fullFields = """
        "id":"18446744073709551615","name":"Fixture","icon":null,"splash":null,"banner":"banner",
        "features":["COMMUNITY","FUTURE_FEATURE"],"owner_id":"110","application_id":"120",
        "afk_channel_id":"130","afk_timeout":300,"widget_enabled":true,"widget_channel_id":null,
        "verification_level":97,"default_message_notifications":98,"explicit_content_filter":99,
        "mfa_level":100,"system_channel_id":"140","system_channel_flags":9223372036854775810,
        "rules_channel_id":"150","public_updates_channel_id":"160","safety_alerts_channel_id":"170",
        "max_presences":null,"max_members":9007199254740993,"max_video_channel_users":25,
        "max_stage_video_channel_users":50,"vanity_url_code":"fixture","description":null,
        "premium_tier":101,"premium_subscription_count":0,"preferred_locale":"en-US",
        "nsfw_level":102,"premium_progress_bar_enabled":false,
        "roles":[{"id":"180","name":"Fixture role","color":1,"colors":{"primary_color":1,"secondary_color":null,
        "tertiary_color":null},"hoist":false,"position":0,"permissions":"\(permissions)",
        "managed":false,"mentionable":true,"flags":9223372036854775808}],
        "emojis":[{"id":"190","name":"fixture"}],
        "stickers":[{"id":"200","name":"Fixture sticker","description":null,"tags":"fixture","type":203,
        "format_type":204,"available":true,"guild_id":"18446744073709551615"}],
        "incidents_data":{"invites_disabled_until":"2030-01-01T00:00:00.123456+00:00","dms_disabled_until":null}
        """
    private static let full = "{\(fullFields)}"

    @Test func fullGuildDecodesTypedResourcesWithoutLosingValues() async throws {
        let client = try mock(.get, base, response: Self.full)
        let result = try await client.guild(guild)
        #expect(result.id == guild)
        #expect(result.ownerID == UserID(rawValue: 110))
        #expect(result.applicationID == ApplicationID(rawValue: 120))
        #expect(result.afkChannelID == ChannelID(rawValue: 130))
        #expect(result.systemChannelID == ChannelID(rawValue: 140))
        #expect(result.rulesChannelID == ChannelID(rawValue: 150))
        #expect(result.publicUpdatesChannelID == ChannelID(rawValue: 160))
        #expect(result.safetyAlertsChannelID == ChannelID(rawValue: 170))
        #expect(result.approximateMemberCount == nil)
        #expect(result.approximatePresenceCount == nil)
        #expect(result.widgetEnabled == true)
        #expect(result.widgetChannelID == nil)
        #expect(result.verificationLevel.rawValue == 97)
        #expect(result.defaultMessageNotifications.rawValue == 98)
        #expect(result.explicitContentFilter.rawValue == 99)
        #expect(result.mfaLevel == 100)
        #expect(result.premiumTier == 101)
        #expect(result.nsfwLevel == 102)
        #expect(result.features == [.community, .init(rawValue: "FUTURE_FEATURE")])
        #expect(result.systemChannelFlags.rawValue == (UInt64(1) << 63) | 2)
        #expect(result.systemChannelFlags.contains(.suppressPremiumSubscriptions))
        #expect(result.maxMembers == 9_007_199_254_740_993)
        #expect(result.incidentsData?.invitesDisabledUntil == "2030-01-01T00:00:00.123456+00:00")
        #expect(result.incidentsData?.dmsDisabledUntil == nil)
        let role = try #require(result.roles.first)
        #expect(role.id == RoleID(rawValue: 180))
        #expect(role.permissions.description == Self.permissions)
        #expect(role.colors?.primary == 1)
        #expect(role.flags == 1 << 63)
        #expect(result.emojis.first?.id == EmojiID(rawValue: 190))
        let sticker = try #require(result.stickers?.first)
        #expect(sticker.id == StickerID(rawValue: 200))
        #expect(sticker.guildID == guild)
        #expect(sticker.type == 203)
        #expect(sticker.formatType == 204)
    }

    @Test func guildCountsAreOptionalAndCanBeRequestedExplicitly() async throws {
        let counted = "{\(Self.fullFields),\"approximate_member_count\":0,\"approximate_presence_count\":42}"
        let client = try mock(.get, base + "?with_counts=true", response: counted)
        let result = try await client.guild(guild, withCounts: true)
        #expect(result.approximateMemberCount == 0)
        #expect(result.approximatePresenceCount == 42)

        let uncounted = try mock(.get, base + "?with_counts=false", response: Self.full)
        #expect(try await uncounted.guild(guild, withCounts: false).approximatePresenceCount == nil)
    }

    @Test func listGuildsUsesPartialResponsesAndPaginationBounds() async throws {
        let partial = """
            [{"id":"18446744073709551615","name":"Fixture","icon":null,"banner":null,"owner":false,
            "permissions":"\(Self.permissions)","features":["FUTURE_FEATURE"],
            "approximate_member_count":1,"approximate_presence_count":0}]
            """
        let first = try mock(
            .get, "/users/@me/guilds?limit=200&shard=0&with_counts=true", response: partial
        )
        let page = try await first.currentUserGuilds(limit: 200, shard: 0, withCounts: true)
        let entry = try #require(page.first)
        #expect(entry.id == guild)
        #expect(!entry.isOwner)
        #expect(entry.permissions.description == Self.permissions)
        #expect(entry.features.map(\.rawValue) == ["FUTURE_FEATURE"])
        #expect(entry.approximatePresenceCount == 0)

        let next = try mock(.get, "/users/@me/guilds?after=18446744073709551615&limit=1", response: "[]")
        #expect(try await next.currentUserGuilds(after: entry.id, limit: 1).isEmpty)
        let previous = try mock(.get, "/users/@me/guilds?before=18446744073709551615&with_counts=false", response: """
            [{"id":"1","name":"Last","icon":null,"owner":false,"permissions":"0","features":[]}]
            """)
        let uncounted = try await previous.currentUserGuilds(before: entry.id, withCounts: false)
        #expect(uncounted.first?.id == GuildID(rawValue: 1))
        #expect(uncounted.first?.approximateMemberCount == nil)
        let defaultPage = try mock(.get, "/users/@me/guilds", response: "null")
        #expect(try await defaultPage.currentUserGuilds().isEmpty)
    }

    @Test func previewRequiresItsOwnShapeAndCounts() async throws {
        let preview = """
            {"id":"18446744073709551615","name":"Fixture","icon":null,"splash":null,"discovery_splash":"preview",
            "description":"Preview","features":["DISCOVERABLE"],"emojis":[{"id":"2","name":"fixture"}],
            "stickers":[],"approximate_member_count":12,"approximate_presence_count":0}
            """
        let client = try mock(.get, base + "/preview", response: preview)
        let result = try await client.guildPreview(guild)
        #expect(result.id == guild)
        #expect(result.features == [.discoverable])
        #expect(result.approximateMemberCount == 12)
        #expect(result.approximatePresenceCount == 0)
        #expect(result.emojis.first?.id == EmojiID(rawValue: 2))
        #expect(result.stickers.isEmpty)

        let malformed = try mock(.get, base + "/preview", response: Self.full)
        await #expect(throws: DiscordRESTError.decodingFailed) { try await malformed.guildPreview(guild) }
        let partial = try mock(.get, base, response: preview)
        await #expect(throws: DiscordRESTError.decodingFailed) { try await partial.guild(guild) }
    }

    @Test func modificationPreservesOmissionNullAndExplicitValues() async throws {
        let unchanged = try mock(.patch, base, response: Self.full) { body in
            #expect(body.isEmpty)
        }
        _ = try await unchanged.modifyGuild(guild, with: .init())

        let client = try mock(.patch, base, response: Self.full, auditHeader: "guild%20%2B%20%C3%A9") { body in
            #expect(Set(body.keys) == [
                "name", "verification_level", "default_message_notifications", "explicit_content_filter",
                "afk_channel_id", "afk_timeout", "icon", "splash", "discovery_splash", "banner",
                "system_channel_id", "system_channel_flags", "rules_channel_id", "public_updates_channel_id",
                "safety_alerts_channel_id", "preferred_locale", "features", "description", "premium_progress_bar_enabled",
            ])
            #expect(body["name"] as? String == "  Updated  ")
            #expect(body["verification_level"] is NSNull)
            #expect(body["default_message_notifications"] as? Int == 0)
            #expect(body["explicit_content_filter"] as? Int == 2)
            #expect(body["afk_channel_id"] is NSNull)
            #expect(body["afk_timeout"] as? Int == 3_600)
            #expect(body["icon"] as? String == "data:image/gif;base64,AQID")
            #expect(body["splash"] as? String == "data:image/jpeg;base64,/w==")
            #expect(body["discovery_splash"] is NSNull)
            #expect(body["banner"] as? String == "data:image/png;base64,AQID")
            #expect(body["system_channel_id"] as? String == "18446744073709551615")
            #expect(body["system_channel_flags"] as? UInt64 == 1 << 63)
            #expect(body["rules_channel_id"] is NSNull)
            #expect(body["public_updates_channel_id"] as? String == "160")
            #expect(body["safety_alerts_channel_id"] is NSNull)
            #expect(body["preferred_locale"] as? String == "en-US")
            #expect(body["features"] as? [String] == ["COMMUNITY", "FUTURE_FEATURE"])
            #expect(body["description"] as? String == "")
            #expect(body["premium_progress_bar_enabled"] as? Bool == false)
        }
        var edit = DiscordGuildEdit(name: "  Updated  ")
        edit.verificationLevel = .null
        edit.defaultMessageNotifications = .value(.allMessages)
        edit.explicitContentFilter = .value(.allMembers)
        edit.afkChannelID = .null
        edit.afkTimeout = 3_600
        edit.icon = .value(try DiscordGuildImage(Data([1, 2, 3]), format: .gif))
        edit.splash = .value(try DiscordGuildImage(Data([255]), format: .jpeg))
        edit.discoverySplash = .null
        edit.banner = .value(try DiscordGuildImage(Data([1, 2, 3]), format: .png))
        edit.systemChannelID = .value(.init(rawValue: UInt64.max))
        edit.systemChannelFlags = .init(rawValue: 1 << 63)
        edit.rulesChannelID = .null
        edit.publicUpdatesChannelID = .value(.init(rawValue: 160))
        edit.safetyAlertsChannelID = .null
        edit.preferredLocale = .value("en-US")
        edit.features = [.community, .init(rawValue: "FUTURE_FEATURE")]
        edit.description = .value("")
        edit.premiumProgressBarEnabled = false
        #expect(try await client.modifyGuild(guild, with: edit, auditLogReason: "guild + é").id == guild)

        let clear = try mock(.patch, base, response: Self.full) { body in
            #expect(Set(body.keys) == ["features", "description", "system_channel_flags"])
            #expect(body["features"] as? [String] == [])
            #expect(body["description"] is NSNull)
            #expect(body["system_channel_flags"] as? Int == 0)
        }
        var cleared = DiscordGuildEdit()
        cleared.features = []
        cleared.description = .null
        cleared.systemChannelFlags = []
        _ = try await clear.modifyGuild(guild, with: cleared)
    }

    @Test func validationRejectsInvalidRequestsBeforeTransport() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid guild request reached transport.")
            throw FixtureError.missingRequest
        }
        for limit in [0, 201] {
            await #expect(throws: DiscordGuildRequestError.invalidLimit) { try await client.currentUserGuilds(limit: limit) }
        }
        await #expect(throws: DiscordGuildRequestError.invalidShard) { try await client.currentUserGuilds(shard: -1) }
        for name in ["  A  ", String(repeating: "a", count: 101)] {
            await #expect(throws: DiscordGuildRequestError.invalidName) {
                try await client.modifyGuild(guild, with: .init(name: name))
            }
        }
        var edit = DiscordGuildEdit()
        edit.afkTimeout = 61
        await #expect(throws: DiscordGuildRequestError.invalidAFKTimeout) { try await client.modifyGuild(guild, with: edit) }
        edit.afkTimeout = nil
        edit.description = .value(String(repeating: "a", count: 301))
        await #expect(throws: DiscordGuildRequestError.invalidDescription) {
            try await client.modifyGuild(guild, with: edit)
        }
        edit.description = .omitted
        edit.discoverySplash = .value(try DiscordGuildImage(Data([1]), format: .gif))
        await #expect(throws: DiscordGuildRequestError.invalidSplashFormat) {
            try await client.modifyGuild(guild, with: edit)
        }
        #expect(throws: DiscordGuildRequestError.emptyImage) { try DiscordGuildImage(Data(), format: .png) }
        await #expect(throws: DiscordMessageRequestError.invalidAuditLogReason) {
            try await client.modifyGuild(guild, with: .init(), auditLogReason: "")
        }

        let valid = try mock(.patch, base, response: Self.full) { body in
            #expect(body["name"] as? String == String(repeating: "a", count: 100))
            #expect(body["description"] as? String == String(repeating: "b", count: 300))
            #expect(body["afk_timeout"] as? Int == 60)
        }
        var largest = DiscordGuildEdit(name: String(repeating: "a", count: 100))
        largest.description = .value(String(repeating: "b", count: 300))
        largest.afkTimeout = 60
        _ = try await valid.modifyGuild(guild, with: largest)
    }

    @Test func leaveUsesCurrentUserRouteAndAllowsNoContent() async throws {
        let client = try mock(.delete, "/users/@me" + base, status: 204)
        try await client.leaveGuild(guild)
    }

    @Test func metadataReadsUseSeparateResourceShapes() async throws {
        let settings = try mock(.get, base + "/widget", response: #"{"enabled":false,"channel_id":"42"}"#)
        let configuration = try await settings.guildWidgetSettings(guild)
        #expect(!configuration.isEnabled)
        #expect(configuration.channelID == ChannelID(rawValue: 42))

        let widget = try mock(.get, base + "/widget.json", response: """
            {"id":"18446744073709551615","name":"Fixture","instant_invite":null,"presence_count":2,
            "channels":[{"id":"42","name":"Voice","position":0}],
            "members":[{"id":"0","username":"Anon","discriminator":"0000","avatar":null,
            "status":"future_status","avatar_url":"https://cdn.discordapp.com/widget-avatars/fixture"}]}
            """)
        let widgetResult = try await widget.guildWidget(guild)
        #expect(widgetResult.instantInvite == nil)
        #expect(widgetResult.members.first?.id == "0")
        #expect(widgetResult.members.first?.status == "future_status")
        #expect(widgetResult.channels.first?.id == ChannelID(rawValue: 42))
        #expect(widgetResult.presenceCount == 2)

        let vanity = try mock(.get, base + "/vanity-url", response: #"{"code":null,"uses":0}"#)
        let invite = try await vanity.guildVanityURL(guild)
        #expect(invite.code == nil)
        #expect(invite.uses == 0)

        let welcome = try mock(.get, base + "/welcome-screen", response: """
            {"description":null,"welcome_channels":[{"channel_id":"42","description":"Welcome",
            "emoji_id":"99","emoji_name":"custom"}]}
            """)
        let screen = try await welcome.guildWelcomeScreen(guild)
        #expect(screen.description == nil)
        #expect(screen.channels.first?.channelID == ChannelID(rawValue: 42))
        #expect(screen.channels.first?.emojiID == EmojiID(rawValue: 99))

        let onboarding = try mock(.get, base + "/onboarding", response: """
            {"guild_id":"18446744073709551615","enabled":true,"mode":17,"default_channel_ids":["42"],
            "prompts":[{"id":"200","title":"Question","type":18,"single_select":true,"required":false,
            "in_onboarding":true,"options":[{"id":"201","title":"Answer","description":"",
            "channel_ids":["42"],"role_ids":["99"],"emoji":{"id":null,"name":"🌱","animated":false}}]}]}
            """)
        let setup = try await onboarding.guildOnboarding(guild)
        let prompt = try #require(setup.prompts.first)
        let option = try #require(prompt.options.first)
        #expect(setup.guildID == guild)
        #expect(setup.defaultChannelIDs == [ChannelID(rawValue: 42)])
        #expect(setup.mode == 17)
        #expect(prompt.id == GuildOnboardingPromptID(rawValue: 200))
        #expect(prompt.type == 18)
        #expect(option.id == GuildOnboardingOptionID(rawValue: 201))
        #expect(option.emoji?.name == "🌱")
        #expect(option.roleIDs == [RoleID(rawValue: 99)])
    }

    @Test func widgetImageRequestsAndReturnsPNGBytes() async throws {
        let pngSignature = Data([137, 80, 78, 71, 13, 10, 26, 10])
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + base + "/widget.png?style=banner4")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
            #expect(request.value(forHTTPHeaderField: "Accept") == "image/png")
            #expect(request.httpMethod == "GET")
            #expect(request.httpBody == nil)
            let (_, response) = try httpResponse(request.url, status: 200, headers: ["Content-Type": "image/png"])
            return (pngSignature, response)
        }
        #expect(try await client.guildWidgetImage(guild, style: .banner4) == pngSignature)
    }

    @Test func guildAccessErrorsAreNotHiddenOrDecodedAsResources() async throws {
        let denied = try mock(
            .patch, base, status: 403, response: #"{"code":50013,"message":"Missing Permissions"}"#
        ) { _ in }
        let permission = await #expect(throws: DiscordAPIError.self) {
            try await denied.modifyGuild(guild, with: .init(name: "Denied"))
        }
        #expect(permission?.statusCode == 403)
        #expect(permission?.code == 50013)
        #expect(permission?.message == "Missing Permissions")

        let hidden = try mock(.get, base + "/preview", status: 404, response: #"{"code":10004,"message":"Unknown Guild"}"#)
        let unknown = await #expect(throws: DiscordAPIError.self) { try await hidden.guildPreview(guild) }
        #expect(unknown?.statusCode == 404)
        #expect(unknown?.code == 10004)
    }

    @Test func guildCooldownSharesAcrossMethodsButNotGuildIDs() async throws {
        let fixture = try RESTFixture()
        let setup = Task { try await fixture.client.modifyGuild(guild, with: .init(name: "Setup")) }
        defer { setup.cancel() }
        try await fixture.waitForRequests(1)
        let headers = ["X-RateLimit-Bucket": "guild-core"]
        try await fixture.transport.respond(0, status: 200, headers: headers, body: Self.full)
        _ = try await setup.value

        let fetch = Task { try await fixture.client.guild(guild, withCounts: true) }
        defer { fetch.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1, status: 429, headers: headers, body: #"{"retry_after":2,"global":false}"#)
        try await fixture.waitForQueue(1)

        let edit = Task { try await fixture.client.modifyGuild(guild, with: .init(name: "Queued")) }
        defer { edit.cancel() }
        try await fixture.waitForQueue(2)

        let other = Task { try await fixture.client.guild(.init(rawValue: 1)) }
        defer { other.cancel() }
        try await fixture.waitForRequests(3)
        let otherGuild = Self.full.replacingOccurrences(of: #""id":"18446744073709551615""#, with: #""id":"1""#)
        try await fixture.transport.respond(2, status: 200, headers: headers, body: otherGuild)
        #expect(try await other.value.id == GuildID(rawValue: 1))

        edit.cancel()
        await #expect(throws: CancellationError.self) { try await edit.value }
        try await fixture.waitForQueue(1)
        #expect(await fixture.transport.count == 3)
        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(4)
        try await fixture.transport.respond(3, status: 200, headers: headers, body: Self.full)
        #expect(try await fetch.value.id == guild)
    }

    @Test func paginationQueriesDoNotPartitionRateLimits() async throws {
        let fixture = try RESTFixture()
        let first = Task { try await fixture.client.currentUserGuilds(limit: 200) }
        defer { first.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 200, headers: [
            "X-RateLimit-Bucket": "guild-list", "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
        ], body: "[]")
        _ = try await first.value

        let next = Task { try await fixture.client.currentUserGuilds(after: guild, limit: 1) }
        defer { next.cancel() }
        try await fixture.waitForQueue(1)
        #expect(await fixture.transport.count == 1)
        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1, status: 200, body: "[]")
        #expect(try await next.value.isEmpty)
    }

    private func mock(
        _ method: DiscordHTTPMethod, _ path: String, status: Int = 200, response: String = "",
        auditHeader: String? = nil, inspectBody: (@Sendable ([String: Any]) -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.httpMethod == method.rawValue)
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + path)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)

            if let inspectBody {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                inspectBody(body)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, body: response)
        }
    }
}
