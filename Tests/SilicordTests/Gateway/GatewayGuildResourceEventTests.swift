import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayGuildResourceEventTests {
    @Test func availableGuildCreateExposesGatewayDataWithoutSynthesizingARoster() throws {
        let body = """
        {"id":"456","name":"Fixture","owner_id":"123","unavailable":false,
         "joined_at":"2026-05-01T15:30:15.123456+00:00","large":true,"member_count":75001,
         "roles":[\(Self.role)],"features":["FUTURE_FEATURE"],"verification_level":313,
         "emojis":[],"channels":[{"id":"111","type":0,"name":"text"},{"id":"112","type":791}],
         "threads":[{"id":"222","type":11,"parent_id":"111"}],
         "members":[{"user":\(Self.user),"roles":[],"pending":false},{"nick":"partial"}],
         "voice_states":[{"user_id":"123"}],"future":{"nested":[false,18446744073709551615]}}
        """
        guard case .guildCreate(let created) = try Self.payload("GUILD_CREATE", body),
              case .available(let data) = created else {
            Issue.record("Expected an available guild.")
            return
        }
        #expect(created.guildID == GuildID(rawValue: 456))
        #expect(data.guild.name == "Fixture")
        #expect(data.guild.ownerID == UserID(rawValue: 123))
        #expect(data.guild.roles?.first?.id.rawValue == UInt64.max)
        #expect(data.guild.features?.map(\.rawValue) == ["FUTURE_FEATURE"])
        #expect(data.guild.verificationLevel?.rawValue == 313)
        #expect(data.guild.emojis == [])
        #expect(data.guild.stickers == nil)
        #expect(data.joinedAt != nil)
        #expect(data.isLarge == true)
        #expect(data.memberCount == 75_001)
        let members = try #require(data.members)
        #expect(members.count == 2)
        #expect(members.first?.user?.id.rawValue == UInt64.max)
        #expect(members.first?.roles == [])
        #expect(members.first?.isPending == false)
        #expect(members.last?.user == nil)
        #expect(members.last?.roles == nil)
        #expect(data.channels?.map(\.type) == [0, 791])
        #expect(data.channels?.allSatisfy { $0.guildID == nil } == true)
        guard case .thread(let thread)? = data.threads?.first?.details else {
            Issue.record("Expected a nested thread.")
            return
        }
        #expect(thread.parentID == ChannelID(rawValue: 111))
        #expect(thread.metadata == nil)

        guard case .guildCreate(.available(let partial)) = try Self.payload("GUILD_CREATE", Self.availableGuild) else {
            Issue.record("Expected an available guild with missing collections.")
            return
        }
        #expect(partial.members == nil)
        #expect(partial.channels == nil)
        #expect(partial.threads == nil)
    }

    @Test func guildUpdatePreservesOmissionNullAndSuppliedValues() throws {
        let body = """
        {"id":"18446744073709551615","icon":null,"banner":"new","system_channel_id":null,
         "rules_channel_id":"222","roles":[],"widget_enabled":false,"afk_timeout":0,
         "default_message_notifications":98,"explicit_content_filter":97,
         "system_channel_flags":9223372036854775808,"nsfw_level":50,"premium_tier":44}
        """
        guard case .guildUpdate(let updated) = try Self.payload("GUILD_UPDATE", body) else {
            Issue.record("Expected partial guild data.")
            return
        }
        #expect(updated.id.rawValue == UInt64.max)
        #expect(updated.name == nil)
        #expect(updated.icon == .null)
        #expect(updated.banner == .value("new"))
        #expect(updated.description == .omitted)
        #expect(updated.systemChannelID == .null)
        #expect(updated.rulesChannelID == .value(ChannelID(rawValue: 222)))
        #expect(updated.roles == [])
        #expect(updated.emojis == nil)
        #expect(updated.widgetEnabled == false)
        #expect(updated.afkTimeout == 0)
        #expect(updated.defaultMessageNotifications?.rawValue == 98)
        #expect(updated.explicitContentFilter?.rawValue == 97)
        #expect(updated.systemChannelFlags?.rawValue == 1 << 63)
        #expect(updated.nsfwLevel == 50)
        #expect(updated.premiumTier == 44)
    }

    @Test func unavailableGuildCreateIsNotAnAvailableGuildOrRemoval() throws {
        let payload = try Self.payload("GUILD_CREATE", Self.unavailableGuild)
        #expect(payload == .guildCreate(.unavailable(GuildID(rawValue: 456))))
    }

    @Test(arguments: [
        (#"{"id":"456","unavailable":true}"#, DiscordGatewayGuildDelete.Disposition.unavailable),
        (#"{"id":"456"}"#, .removed),
        (#"{"id":"456","unavailable":false}"#, .removed),
    ])
    func guildDeleteDistinguishesOutageFromRemoval(body: String, disposition: DiscordGatewayGuildDelete.Disposition) throws {
        guard case .guildDelete(let deleted) = try Self.payload("GUILD_DELETE", body) else {
            Issue.record("Expected a guild delete dispatch.")
            return
        }
        #expect(deleted.guildID == GuildID(rawValue: 456))
        #expect(deleted.disposition == disposition)
    }

    @Test func channelCreateReusesTheChannelObject() throws {
        let body = """
        {"id":"100","guild_id":"456","type":15,"name":"posts","topic":"fixture","last_message_id":"222",
         "permission_overwrites":[{"id":"18446744073709551615","type":73,"allow":"18446744073709551617","deny":"0"}],
         "default_forum_layout":74,"flags":9223372036854775808}
        """
        guard case .channelCreate(let channel) = try Self.payload("CHANNEL_CREATE", body),
              case .guild(let details) = channel.details else {
            Issue.record("Expected a guild forum channel.")
            return
        }
        #expect(channel.guildID == GuildID(rawValue: 456))
        #expect(channel.kind == .guildForum)
        #expect(channel.topic == "fixture")
        #expect(channel.flags?.rawValue == 1 << 63)
        #expect(details.lastActivity == .thread(ChannelID(rawValue: 222)))
        #expect(details.forum?.defaultForumLayout == 74)
        #expect(details.permissionOverwrites?.first?.target == .unknown(type: 73, id: UInt64.max))
        #expect(details.permissionOverwrites?.first?.allow == DiscordPermissionBits("18446744073709551617"))
    }

    @Test func channelUpdatePreservesAnUnrecognizedTypeAndOptionalData() throws {
        let body = #"{"id":"18446744073709551615","type":991,"name":"future","topic":null,"future":[]}"#
        guard case .channelUpdate(let channel) = try Self.payload("CHANNEL_UPDATE", body) else {
            Issue.record("Expected an updated channel.")
            return
        }
        #expect(channel.id.rawValue == UInt64.max)
        #expect(channel.kind.rawValue == 991)
        #expect(channel.guildID == nil)
        #expect(channel.name == "future")
        #expect(channel.topic == nil)
        #expect(channel.details == .unknown)
    }

    @Test func channelDeleteDoesNotRequireOptionalChannelDetails() throws {
        let body = #"{"id":"100","guild_id":"456","type":0}"#
        guard case .channelDelete(let channel) = try Self.payload("CHANNEL_DELETE", body),
              case .guild(let details) = channel.details else {
            Issue.record("Expected a deleted guild channel.")
            return
        }
        #expect(channel.id == ChannelID(rawValue: 100))
        #expect(channel.name == nil)
        #expect(details.parentID == nil)
        #expect(details.permissionOverwrites == nil)
    }

    @Test func threadCreateDistinguishesCreationFromGainingMembership() throws {
        let new = #"{"id":"222","type":11,"parent_id":"100","newly_created":true}"#
        let existing = """
        {"id":"333","type":12,"guild_id":"456","parent_id":"100",
         "member":{"join_timestamp":"2026-05-01T15:30:15Z","flags":9223372036854775808}}
        """
        guard case .threadCreate(let created) = try Self.payload("THREAD_CREATE", new),
              case .threadCreate(let joined) = try Self.payload("THREAD_CREATE", existing),
              case .thread(let details) = joined.channel.details else {
            Issue.record("Expected typed thread creation and membership payloads.")
            return
        }
        #expect(created.newlyCreated == true)
        #expect(created.channel.kind == .publicThread)
        #expect(joined.newlyCreated == nil)
        #expect(joined.channel.kind == .privateThread)
        #expect(details.parentID == ChannelID(rawValue: 100))
        #expect(details.member?.userID == nil)
        #expect(details.member?.flags == 1 << 63)
    }

    @Test func threadUpdatePreservesPartialThreadMetadata() throws {
        let body = #"{"id":"222","type":11,"thread_metadata":{"archived":true,"locked":false}}"#
        guard case .threadUpdate(let channel) = try Self.payload("THREAD_UPDATE", body),
              case .thread(let thread) = channel.details else {
            Issue.record("Expected a typed thread update.")
            return
        }
        #expect(channel.guildID == nil)
        #expect(thread.metadata?.archived == true)
        #expect(thread.metadata?.locked == false)
        #expect(thread.metadata?.archiveTimestamp == nil)
        #expect(thread.parentID == nil)
        #expect(thread.member == nil)
    }

    @Test func threadDeleteDecodesOnlyItsDocumentedIdentity() throws {
        let body = #"{"id":"222","guild_id":"456","parent_id":"100","type":999,"future":true}"#
        guard case .threadDelete(let deleted) = try Self.payload("THREAD_DELETE", body) else {
            Issue.record("Expected a thread deletion.")
            return
        }
        #expect(deleted.id == ChannelID(rawValue: 222))
        #expect(deleted.guildID == GuildID(rawValue: 456))
        #expect(deleted.parentID == ChannelID(rawValue: 100))
        #expect(deleted.kind.rawValue == 999)
    }

    @Test func roleCreateAndUpdateShareTheRoleContract() throws {
        let body = #"{"guild_id":"456","role":\#(Self.role)}"#
        guard case .guildRoleCreate(let created) = try Self.payload("GUILD_ROLE_CREATE", body),
              case .guildRoleUpdate(let updated) = try Self.payload("GUILD_ROLE_UPDATE", body) else {
            Issue.record("Expected distinct role lifecycle cases.")
            return
        }
        #expect(created == updated)
        #expect(created.guildID == GuildID(rawValue: 456))
        #expect(created.role.permissions == DiscordPermissionBits("18446744073709551617"))
        #expect(created.role.colors?.primary == 1)
        #expect(created.role.tags?.isPremiumSubscriber == true)
        #expect(created.role.flags == 1 << 63)
    }

    @Test func roleDeleteRequiresOnlyIdentity() throws {
        let body = #"{"guild_id":"456","role_id":"18446744073709551615"}"#
        guard case .guildRoleDelete(let deleted) = try Self.payload("GUILD_ROLE_DELETE", body) else {
            Issue.record("Expected a role deletion.")
            return
        }
        #expect(deleted.guildID == GuildID(rawValue: 456))
        #expect(deleted.roleID.rawValue == UInt64.max)
    }

    @Test func memberAddReusesTheMemberResourceWithoutFillingItsProfile() throws {
        let body = #"{"guild_id":"456","user":\#(Self.user),"roles":["9"],"nick":"member","pending":false}"#
        guard case .guildMemberAdd(let added) = try Self.payload("GUILD_MEMBER_ADD", body) else {
            Issue.record("Expected a member addition.")
            return
        }
        #expect(added.guildID == GuildID(rawValue: 456))
        #expect(added.member.user.id.rawValue == UInt64.max)
        #expect(added.member.roles == [RoleID(rawValue: 9)])
        #expect(added.member.profile.nickname == "member")
        #expect(added.member.profile.isPending == false)
        #expect(added.member.profile.isMuted == nil)
    }

    @Test func memberUpdateDoesNotTreatOmittedProfileFieldsAsCleared() throws {
        let body = """
        {"guild_id":"456","user":\(Self.user),"roles":[],"nick":null,"avatar":"guild-avatar",
         "joined_at":null,"deaf":false,"communication_disabled_until":"2026-05-01T15:30:15Z",
         "flags":9223372036854775808,"avatar_decoration_data":null,"collectibles":{"future":true}}
        """
        guard case .guildMemberUpdate(let updated) = try Self.payload("GUILD_MEMBER_UPDATE", body) else {
            Issue.record("Expected a partial member update.")
            return
        }
        #expect(updated.guildID == GuildID(rawValue: 456))
        #expect(updated.user.id.rawValue == UInt64.max)
        #expect(updated.roles.isEmpty)
        #expect(updated.nickname == .null)
        #expect(updated.avatar == .value("guild-avatar"))
        #expect(updated.banner == .omitted)
        #expect(updated.joinedAt == .null)
        #expect(updated.premiumSince == .omitted)
        #expect(updated.isDeafened == false)
        #expect(updated.isMuted == nil)
        #expect(updated.isPending == nil)
        #expect(updated.communicationDisabledUntil == .value(Date(timeIntervalSince1970: 1_777_649_415)))
        #expect(updated.memberFlags?.rawValue == 1 << 63)
        #expect(updated.avatarDecorationData == .null)
        guard case .value(let collectibles) = updated.collectibles else {
            Issue.record("Expected supplied collectibles.")
            return
        }
        #expect(collectibles.fields["future"] == .boolean(true))
    }

    @Test func memberRemoveDoesNotRequireAFormerMemberProfile() throws {
        let body = #"{"guild_id":"456","user":\#(Self.user)}"#
        guard case .guildMemberRemove(let removed) = try Self.payload("GUILD_MEMBER_REMOVE", body) else {
            Issue.record("Expected a member removal.")
            return
        }
        #expect(removed.guildID == GuildID(rawValue: 456))
        #expect(removed.user.id.rawValue == UInt64.max)
        #expect(removed.user.username == "fixture")
    }

    @Test(arguments: [
        ("GUILD_CREATE", #"{"id":"456","unavailable":false}"#),
        ("GUILD_UPDATE", #"{"id":"456","verification_level":"wrong"}"#),
        ("GUILD_DELETE", #"{"id":"456","unavailable":"false"}"#),
        ("CHANNEL_CREATE", #"{"type":0}"#),
        ("CHANNEL_UPDATE", #"{"id":"100","type":"0"}"#),
        ("CHANNEL_DELETE", "null"),
        ("THREAD_CREATE", #"{"id":"222","type":11,"newly_created":"true"}"#),
        ("THREAD_UPDATE", #"{"id":"222","type":11,"thread_metadata":[]}"#),
        ("THREAD_DELETE", #"{"id":"222","type":11,"parent_id":"100"}"#),
        ("GUILD_ROLE_CREATE", #"{"guild_id":"456","role":{"id":"9"}}"#),
        ("GUILD_ROLE_UPDATE", #"{"role":{}}"#),
        ("GUILD_ROLE_DELETE", #"{"guild_id":"456","role_id":"invalid"}"#),
        ("GUILD_MEMBER_ADD", #"{"guild_id":"456","nick":"missing user"}"#),
        ("GUILD_MEMBER_UPDATE", #"{"guild_id":"456","user":{},"roles":[]}"#),
        ("GUILD_MEMBER_REMOVE", #"{"guild_id":"456","user":null}"#),
    ])
    func malformedResourceBodiesDoNotFallBackToRawJSON(name: String, body: String) throws {
        #expect(try Self.payload(name, body) == .malformed)
    }

    @Test func malformedResourceAdvancesHeartbeatAndResumeAndReplayStaysTyped() async throws {
        let fixture = try GatewayFixture(intents: [.guilds])
        let events = try await fixture.connection.start()
        let first = try await fixture.handshake()
        #expect(first.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        try await first.process(gatewayReady)
        try await first.process(Self.frame("GUILD_ROLE_DELETE", #"{"role_id":"9"}"#, sequence: 42))
        try await fixture.advance(.seconds(2))
        try await first.waitForWrites(2)
        #expect(first.writes.last == GatewayOutput(opcode: 1, sequence: 42))
        try await first.process(gatewayACK)
        first.inject(gatewayReconnect)

        let second = try await fixture.handshake(socket: 1)
        #expect(second.writes == [GatewayOutput(opcode: 6, sequence: 42, resumeIsValid: true)])
        try await second.process(Self.frame("GUILD_DELETE", Self.unavailableGuild, sequence: 43))
        try await second.process(Self.frame("GUILD_CREATE", Self.availableGuild, sequence: 44))
        try await second.process(dispatch(45, name: "RESUMED"))
        // The current bot's own update is delivered even without GUILD_MEMBERS.
        let botUpdate = #"{"guild_id":"456","user":{"id":"123","username":"fixture-bot","discriminator":"0","bot":true},"roles":[]}"#
        try await second.process(Self.frame("GUILD_MEMBER_UPDATE", botUpdate, sequence: 46))
        await fixture.connection.shutdown()

        var observed: [DiscordGatewayEvent] = []
        for try await event in events { observed.append(event) }
        #expect(observed.map(\.sequence) == [41, 42, 43, 44, 45, 46])
        #expect(observed.map(\.deliveryIndex) == [1, 2, 3, 4, 5, 6])
        #expect(observed.allSatisfy { $0.sessionIndex == 1 })
        let payloads = observed.map(\.payload)
        #expect(payloads.dropFirst().first == .malformed)
        guard case .guildDelete(let deleted)? = payloads.dropFirst(2).first,
              case .guildCreate(.available(let created))? = payloads.dropFirst(3).first,
              case .resumed? = payloads.dropFirst(4).first,
              case .guildMemberUpdate(let updated)? = payloads.last else {
            Issue.record("Expected typed replay events and the bot's member update.")
            return
        }
        #expect(deleted.disposition == .unavailable)
        #expect(deleted.guildID == created.guild.id)
        #expect(updated.user.id == UserID(rawValue: 123))
        #expect(updated.nickname == .omitted)
        #expect(updated.isPending == nil)
        #expect(fixture.sockets.count == 2)
        #expect(!fixture.sockets.overlap)
    }

    private static let unavailableGuild = #"{"id":"456","unavailable":true}"#
    private static let availableGuild = #"{"id":"456","name":"Fixture"}"#
    private static let user = #"{"id":"18446744073709551615","username":"fixture","discriminator":"0"}"#
    private static let role = """
    {"id":"18446744073709551615","name":"Fixture","color":1,"colors":{"primary_color":1},
     "position":2,"permissions":"18446744073709551617","hoist":false,"managed":true,"mentionable":false,
     "flags":9223372036854775808,"tags":{"premium_subscriber":null,"future":true}}
    """

    private static func frame(_ name: String, _ body: String, sequence: Int) -> String {
        #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":\#(body)}"#
    }

    private static func payload(_ name: String, _ body: String) throws -> DiscordGatewayEvent.Payload {
        guard case .dispatch(let dispatch) = try GatewayPayload.decode(frame(name, body, sequence: 42)) else {
            throw FixtureError.missingRequest
        }
        #expect(dispatch.name == name)
        #expect(dispatch.sequence == 42)
        #expect(dispatch.ready == nil)
        #expect(dispatch.interactionReceipt == nil)
        return dispatch.payload
    }
}
