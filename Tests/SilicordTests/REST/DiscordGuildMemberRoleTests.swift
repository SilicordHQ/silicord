import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordGuildMemberRoleTests {
    private let guild = GuildID(rawValue: 123)
    private let user = UserID(rawValue: UInt64.max)
    private let role = RoleID(rawValue: UInt64.max - 1)
    private let memberPath = "/guilds/123/members/18446744073709551615"
    private let rolePath = "/guilds/123/roles/18446744073709551614"
    private static let permissions = "000340282366920938463463374607431768211456"
    private static let member = """
        {"user":{"id":"18446744073709551615","username":"tester","discriminator":"0","avatar":null,"global_name":"Tester"},
        "nick":"Guild Tester","avatar":"guild-avatar","banner":"guild-banner","roles":["18446744073709551614"],
        "joined_at":"2025-01-01T00:00:00Z","premium_since":"2025-01-01T01:00:00.250+01:00",
        "communication_disabled_until":"2025-01-01T00:01:00Z","pending":true,"mute":false,"deaf":true,
        "flags":9223372036854775813}
        """
    private static let guildRole = """
        {"id":"18446744073709551614","name":"Fixture","permissions":"\(permissions)","position":2147483647,
        "color":16777216,"colors":{"primary_color":16777216,"secondary_color":-2,"tertiary_color":null},
        "managed":true,"mentionable":false,"hoist":true,"icon":"hash","unicode_emoji":"🌱","flags":9223372036854775809,
        "tags":{"bot_id":"18446744073709551615","integration_id":"18446744073709551613",
        "subscription_listing_id":"18446744073709551612","premium_subscriber":null,"guild_connections":null,
        "future_tag":123}}
        """

    @Test func fetchPreservesFullMemberProfile() async throws {
        let client = try mock(.get, memberPath, response: Self.member)
        let member = try await client.guildMember(user, in: guild)
        #expect(member.user.id == user && member.user.globalName == "Tester")
        #expect(member.roles == [role])
        #expect(member.profile.nickname == "Guild Tester" && member.profile.avatar == "guild-avatar")
        #expect(member.profile.banner == "guild-banner")
        let joined = try #require(member.profile.joinedAt)
        #expect(joined.timeIntervalSince1970 == 1_735_689_600)
        #expect(member.profile.premiumSince == joined.addingTimeInterval(0.25))
        #expect(member.profile.communicationDisabledUntil == joined.addingTimeInterval(60))
        #expect(member.profile.isPending == true && member.profile.isMuted == false && member.profile.isDeafened == true)
        let flags = try #require(member.profile.memberFlags)
        #expect(flags.contains([.didRejoin, .bypassesVerification]))
        #expect(flags.rawValue == (UInt64(1) << 63) | 5)
    }

    @Test func partialProfileNeverDefaultsOmittedFields() throws {
        let decoder = JSONDecoder()
        let partial = Data(#"{"nick":"Guest","joined_at":null,"communication_disabled_until":null}"#.utf8)
        let profile = try decoder.decode(DiscordPartialGuildMember.self, from: partial)
        #expect(profile.nickname == "Guest" && profile.user == nil && profile.roles == nil)
        #expect(profile.joinedAt == nil && profile.premiumSince == nil && profile.communicationDisabledUntil == nil)
        #expect(profile.isPending == nil && profile.isDeafened == nil && profile.isMuted == nil)
        #expect(profile.flags == nil && profile.memberFlags == nil)
        #expect(throws: DecodingError.self) { try decoder.decode(DiscordGuildMember.self, from: partial) }

        let interaction = try decoder.decode(DiscordInteractionMember.self, from: Data(
            #"{"roles":[],"pending":false,"flags":0,"permissions":"\#(Self.permissions)"}"#.utf8
        ))
        #expect(interaction.profile.roles == [] && interaction.profile.isPending == false)
        #expect(interaction.profile.memberFlags == [] && interaction.permissions?.description == Self.permissions)
    }

    @Test func memberPagesAndSearchSerializeOnlySuppliedQueryItems() async throws {
        let first = try mock(.get, "/guilds/123/members", response: "[\(Self.member)]")
        let page = try await first.guildMembers(in: guild)
        #expect(page.map(\.user.id) == [user])
        let next = try mock(.get, "/guilds/123/members?limit=1000&after=18446744073709551615", response: "[]")
        #expect(try await next.guildMembers(in: guild, after: page.first?.user.id, limit: 1000).isEmpty)
        let zero = try mock(.get, "/guilds/123/members?after=0", response: "[]")
        #expect(try await zero.guildMembers(in: guild, after: .init(rawValue: 0)).isEmpty)

        let search = try mock(.get, "/guilds/123/members/search?query=%C3%A9%20%2B%26%3D&limit=1",
                              response: "[\(Self.member)]")
        #expect(try await search.searchGuildMembers(in: guild, query: "é +&=", limit: 1).first?.user.id == user)
    }

    @Test func modifyMemberDistinguishesOmissionNullAndReplacement() async throws {
        let unchanged = try mock(.patch, memberPath, status: 204) { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            #expect(json.isEmpty)
        }
        #expect(try await unchanged.modifyGuildMember(user, in: guild, with: .init()) == nil)

        var edit = DiscordGuildMemberEdit()
        edit.nickname = .null
        edit.roles = .value([])
        edit.isMuted = .value(false)
        edit.isDeafened = .value(true)
        edit.voiceChannelID = .null
        edit.communicationDisabledUntil = .null
        let clear = try mock(.patch, memberPath, response: Self.member, auditHeader: "remove%20%2B%20%C3%A9") { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            #expect(json["nick"] is NSNull && json["channel_id"] is NSNull && json["communication_disabled_until"] is NSNull)
            #expect(json["roles"] as? [String] == [] && json["mute"] as? Bool == false && json["deaf"] as? Bool == true)
            #expect(json["flags"] == nil)
        }
        let updated = try await clear.modifyGuildMember(user, in: guild, with: edit, auditLogReason: "remove + é")
        #expect(updated?.user.id == user)

        let timestamp = Date(timeIntervalSince1970: 1_735_689_600.25)
        let set = try mock(.patch, memberPath, status: 204) { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            let value = try #require(json["communication_disabled_until"] as? String)
            #expect(DiscordTimestamp(value)?.value == timestamp)
            #expect(json["roles"] as? [String] == ["18446744073709551614"])
            #expect(json["channel_id"] as? String == "18446744073709551615")
            #expect(json["flags"] as? UInt64 == (UInt64(1) << 63) | 4)
        }
        edit = .init()
        edit.roles = .value([role])
        edit.voiceChannelID = .value(ChannelID(rawValue: UInt64.max))
        edit.communicationDisabledUntil = .value(timestamp)
        edit.flags = .value([.bypassesVerification, .init(rawValue: 1 << 63)])
        try await set.modifyGuildMember(user, in: guild, with: edit)
    }

    @Test func memberRoleAssignmentAndKickUseEmptyResponses() async throws {
        let assignment = memberPath + "/roles/" + role.description
        let add = try mock(.put, assignment, status: 204, auditHeader: "grant")
        try await add.addGuildMemberRole(role, to: user, in: guild, auditLogReason: "grant")
        let remove = try mock(.delete, assignment, status: 204, auditHeader: "revoke")
        try await remove.removeGuildMemberRole(role, from: user, in: guild, auditLogReason: "revoke")
        let kick = try mock(.delete, memberPath, status: 204, auditHeader: "kick")
        try await kick.removeGuildMember(user, from: guild, auditLogReason: "kick")
    }

    @Test func successfulMemberEditWithMissingSnapshotIsNotNoContent() async throws {
        let client = try mock(.patch, memberPath, status: 200) { _ in }
        await #expect(throws: DiscordRESTError.emptyResponse) {
            try await client.modifyGuildMember(user, in: guild, with: .init())
        }
    }

    @Test func listAndFetchRolesPreserveTagsPermissionBitsAndUnknownValues() async throws {
        let list = try mock(.get, "/guilds/123/roles", response: "[\(Self.guildRole)]")
        let get = try mock(.get, rolePath, response: Self.guildRole)
        let result = try await get.guildRole(role, in: guild)
        #expect(try await list.guildRoles(guild) == [result])
        #expect(result.permissions.description == Self.permissions && result.id == role && result.isManaged)
        #expect(result.position == 2_147_483_647 && result.flags == (UInt64(1) << 63) | 1)
        #expect(result.color == 16_777_216 && result.colors?.primary == 16_777_216 && result.colors?.secondary == -2)
        let tags = try #require(result.tags)
        #expect(tags.botID == user && tags.integrationID?.rawValue == UInt64.max - 2)
        #expect(tags.subscriptionListingID?.rawValue == UInt64.max - 3)
        #expect(tags.isPremiumSubscriber && tags.isGuildConnection && !tags.isAvailableForPurchase)

        let decoder = JSONDecoder()
        let legacy = try decoder.decode(DiscordRole.self, from: Data(
            #"{"id":"123","name":"@everyone","color":0,"position":0,"permissions":"0","hoist":false,"managed":false,"mentionable":false}"#.utf8
        ))
        #expect(legacy.tags == nil && legacy.colors == nil && legacy.flags == nil)
        let resolved = try decoder.decode(DiscordInteractionRole.self, from: Data(
            #"{"id":"123","tags":{"available_for_purchase":null}}"#.utf8
        ))
        #expect(resolved.tags?.isAvailableForPurchase == true && resolved.tags?.isPremiumSubscriber == false)
    }

    @Test func roleWritesUseTypedBodiesAndExactPermissionStrings() async throws {
        let create = try mock(.post, "/guilds/123/roles", response: Self.guildRole, auditHeader: "create") { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            #expect(json["name"] as? String == "Role" && json["permissions"] as? String == Self.permissions)
            #expect(json["icon"] as? String == "data:image/png;base64,AQID")
            #expect(json["color"] == nil && json["mentionable"] == nil && json["hoist"] as? Bool == false)
            let colors = try #require(json["colors"] as? [String: Any])
            #expect(colors["primary_color"] as? Int == 0x12_34_56)
            #expect(colors["secondary_color"] is NSNull && colors["tertiary_color"] == nil)
        }
        var settings = DiscordGuildRoleSettings(name: .value("Role"))
        settings.permissions = .value(try #require(DiscordPermissionBits(Self.permissions)))
        settings.colors = .value(.init(primary: .value(0x12_34_56), secondary: .null))
        settings.icon = .value(try DiscordGuildImage(Data([1, 2, 3]), format: .png))
        settings.isHoisted = .value(false)
        #expect(try await create.createGuildRole(in: guild, with: settings, auditLogReason: "create").id == role)

        let update = try mock(.patch, rolePath, response: Self.guildRole, auditHeader: "edit") { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            #expect(json["icon"] is NSNull && json["unicode_emoji"] is NSNull && json["colors"] is NSNull)
            #expect(json["name"] == nil && json["permissions"] == nil)
        }
        settings = .init()
        settings.icon = .null
        settings.unicodeEmoji = .null
        settings.colors = .null
        #expect(try await update.modifyGuildRole(role, in: guild, with: settings, auditLogReason: "edit").id == role)
    }

    @Test func roleReorderUsesArrayAndDeleteDoesNotRequireBody() async throws {
        let reorder = try mock(.patch, "/guilds/123/roles", response: "[\(Self.guildRole)]", auditHeader: "order") { request in
            let json = try memberRoleJSON(request, as: [[String: Any]].self)
            #expect(json.count == 3)
            #expect(json.first?["id"] as? String == "18446744073709551614" && json.first?["position"] as? Int == 0)
            #expect(json.dropFirst().first?["position"] is NSNull && json.last?["position"] == nil)
        }
        let roles = try await reorder.modifyGuildRolePositions(in: guild, with: [
            .init(id: role, position: .value(0)), .init(id: .init(rawValue: 1), position: .null),
            .init(id: .init(rawValue: 2)),
        ], auditLogReason: "order")
        #expect(roles.map(\.id) == [role])
        let delete = try mock(.delete, rolePath, status: 204, auditHeader: "delete")
        try await delete.deleteGuildRole(role, in: guild, auditLogReason: "delete")
    }

    @Test func localValidationStopsInvalidRequestsBeforeTransport() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid guild member or role request reached transport")
            throw FixtureError.missingRequest
        }
        for limit in [0, 1001] {
            await #expect(throws: DiscordGuildMemberRequestError.invalidLimit) { try await client.guildMembers(in: guild, limit: limit) }
            await #expect(throws: DiscordGuildMemberRequestError.invalidLimit) {
                try await client.searchGuildMembers(in: guild, query: "valid", limit: limit)
            }
        }
        for query in ["", String(repeating: "x", count: 101)] {
            await #expect(throws: DiscordGuildMemberRequestError.invalidQuery) {
                try await client.searchGuildMembers(in: guild, query: query)
            }
        }
        var edit = DiscordGuildMemberEdit()
        edit.nickname = .value(String(repeating: "x", count: 33))
        await #expect(throws: DiscordGuildMemberRequestError.invalidNickname) {
            try await client.modifyGuildMember(user, in: guild, with: edit)
        }
        edit.nickname = .omitted
        for invalidRoles in [[role, role], (1...351).map { RoleID(rawValue: UInt64($0)) }] {
            edit.roles = .value(invalidRoles)
            await #expect(throws: DiscordGuildMemberRequestError.invalidRoles) {
                try await client.modifyGuildMember(user, in: guild, with: edit)
            }
        }
        edit.roles = .omitted
        edit.communicationDisabledUntil = .value(.distantFuture)
        await #expect(throws: DiscordGuildMemberRequestError.invalidTimeout) {
            try await client.modifyGuildMember(user, in: guild, with: edit)
        }
        await #expect(throws: DiscordMessageRequestError.invalidAuditLogReason) {
            try await client.deleteGuildRole(role, in: guild, auditLogReason: String(repeating: "x", count: 513))
        }

        await #expect(throws: DiscordGuildRoleRequestError.invalidName) {
            try await client.createGuildRole(in: guild, with: .init(name: .value(String(repeating: "x", count: 101))))
        }
        var settings = DiscordGuildRoleSettings()
        settings.colors = .value(.init(primary: .value(0x1_00_00_00)))
        await #expect(throws: DiscordGuildRoleRequestError.invalidColor) {
            try await client.modifyGuildRole(role, in: guild, with: settings)
        }
        settings.colors = .value(.init(primary: .value(0), tertiary: .value(16_761_760)))
        await #expect(throws: DiscordGuildRoleRequestError.invalidHolographicColors) {
            try await client.modifyGuildRole(role, in: guild, with: settings)
        }
        settings.colors = .value(.init(primary: .value(11_127_295), secondary: .value(16_759_788), tertiary: .value(16_761_760)))
        try settings.validate()
        let now = Date(timeIntervalSince1970: 1_735_689_600)
        edit.communicationDisabledUntil = .value(now.addingTimeInterval(28 * 86_400))
        try edit.validate(now: now)
        edit.communicationDisabledUntil = .value(now.addingTimeInterval(28 * 86_400 + 1))
        #expect(throws: DiscordGuildMemberRequestError.invalidTimeout) { try edit.validate(now: now) }
    }

    @Test func discordDecidesHierarchyPermissionsAndTimeoutEligibility() async throws {
        let forbidden = #"{"code":50013,"message":"Missing Permissions"}"#
        let assignment = try mock(.put, memberPath + "/roles/" + role.description, status: 403, response: forbidden)
        let grantError = await #expect(throws: DiscordAPIError.self) {
            try await assignment.addGuildMemberRole(role, to: user, in: guild)
        }
        #expect(grantError?.statusCode == 403 && grantError?.code == 50013)
        let delete = try mock(.delete, rolePath, status: 403, response: forbidden)
        let deleteError = await #expect(throws: DiscordAPIError.self) { try await delete.deleteGuildRole(role, in: guild) }
        #expect(deleteError?.statusCode == 403 && deleteError?.code == 50013)
        let timeout = try mock(.patch, memberPath, status: 403, response: forbidden) { request in
            let json = try memberRoleJSON(request, as: [String: Any].self)
            #expect(json["communication_disabled_until"] is String)
        }
        var edit = DiscordGuildMemberEdit()
        edit.communicationDisabledUntil = .value(.now.addingTimeInterval(3_600))
        let timeoutError = await #expect(throws: DiscordAPIError.self) {
            try await timeout.modifyGuildMember(user, in: guild, with: edit)
        }
        #expect(timeoutError?.statusCode == 403 && timeoutError?.code == 50013)

        let missing = try mock(.get, memberPath, status: 404, response: #"{"code":10007,"message":"Unknown Member"}"#)
        let missingError = await #expect(throws: DiscordAPIError.self) { try await missing.guildMember(user, in: guild) }
        #expect(missingError?.statusCode == 404 && missingError?.code == 10007)
        let malformed = try mock(.patch, memberPath, response: #"{"nick":"missing identity and roles"}"#) { _ in }
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await malformed.modifyGuildMember(user, in: guild, with: .init())
        }
    }

    @Test func memberRoleRequestsShareGuildBucketAndCancelCleanly() async throws {
        let fixture = try RESTFixture()
        let initial = Task { try await fixture.client.addGuildMemberRole(role, to: user, in: guild) }
        defer { initial.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: [
            "X-RateLimit-Bucket": "guild-member-role", "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
        ])
        try await initial.value
        let queued = Task {
            try await fixture.client.addGuildMemberRole(.init(rawValue: 2), to: .init(rawValue: 1), in: guild)
        }
        defer { queued.cancel() }
        try await fixture.waitForQueue(1)
        let otherGuild = Task {
            try await fixture.client.addGuildMemberRole(role, to: user, in: .init(rawValue: 456))
        }
        defer { otherGuild.cancel() }
        try await fixture.waitForRequests(2)
        otherGuild.cancel()
        await #expect(throws: CancellationError.self) { try await otherGuild.value }
        queued.cancel()
        await #expect(throws: CancellationError.self) { try await queued.value }
        try await fixture.waitForQueue(0)
        #expect(await fixture.transport.count == 2)
    }

    private func mock(
        _ method: DiscordHTTPMethod, _ path: String, status: Int = 200, response: String = "",
        auditHeader: String? = nil, inspect: (@Sendable (URLRequest) throws -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + path)
            #expect(request.httpMethod == method.rawValue)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)
            if let inspect {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                try inspect(request)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, body: response)
        }
    }
}

private func memberRoleJSON<Object>(_ request: URLRequest, as type: Object.Type) throws -> Object {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? Object)
}
