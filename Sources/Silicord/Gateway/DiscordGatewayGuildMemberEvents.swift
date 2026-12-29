import Foundation

/// A GUILD_MEMBER_ADD dispatch. Discord can also send it for an existing member.
public struct DiscordGatewayGuildMemberAdd: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let member: DiscordGuildMember

    private enum CodingKeys: String, CodingKey { case guildID = "guild_id" }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        member = try DiscordGuildMember(from: decoder)
    }
}

/// A GUILD_MEMBER_UPDATE dispatch. Optional profile data is not a REST snapshot.
///
/// Nullable fields distinguish omitted data from null. An omitted field does not
/// report a change, and a supplied value is not necessarily different from before.
public struct DiscordGatewayGuildMemberUpdate: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let user: DiscordUser
    /// The supplied role IDs. An empty list is distinct from missing profile fields.
    public let roles: [RoleID]
    public let nickname: DiscordGatewayField<String>
    public let avatar: DiscordGatewayField<String>
    public let banner: DiscordGatewayField<String>
    public let joinedAt: DiscordGatewayField<Date>
    public let premiumSince: DiscordGatewayField<Date>
    public let isDeafened: Bool?
    public let isMuted: Bool?
    public let isPending: Bool?
    public let memberFlags: DiscordGuildMemberFlags?
    public let communicationDisabledUntil: DiscordGatewayField<Date>
    public let avatarDecorationData: DiscordGatewayField<DiscordGatewayObject>
    public let collectibles: DiscordGatewayField<DiscordGatewayObject>

    private enum CodingKeys: String, CodingKey {
        case user, roles, avatar, banner, collectibles
        case guildID = "guild_id"
        case nickname = "nick"
        case joinedAt = "joined_at"
        case premiumSince = "premium_since"
        case isDeafened = "deaf"
        case isMuted = "mute"
        case isPending = "pending"
        case memberFlags = "flags"
        case communicationDisabledUntil = "communication_disabled_until"
        case avatarDecorationData = "avatar_decoration_data"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        user = try DiscordUser(from: fields.superDecoder(forKey: .user), allowOmittedNullableFields: true)
        roles = try fields.decode([RoleID].self, forKey: .roles)
        nickname = try fields.decodeGatewayField(.nickname)
        avatar = try fields.decodeGatewayField(.avatar)
        banner = try fields.decodeGatewayField(.banner)
        joinedAt = try fields.decodeGatewayField(.joinedAt) { (timestamp: DiscordTimestamp) in timestamp.value }
        premiumSince = try fields.decodeGatewayField(.premiumSince) { (timestamp: DiscordTimestamp) in timestamp.value }
        isDeafened = try fields.decodeIfSupplied(.isDeafened)
        isMuted = try fields.decodeIfSupplied(.isMuted)
        isPending = try fields.decodeIfSupplied(.isPending)
        memberFlags = try fields.decodeIfSupplied(.memberFlags)
        communicationDisabledUntil = try fields.decodeGatewayField(.communicationDisabledUntil) { (timestamp: DiscordTimestamp) in
            timestamp.value
        }
        avatarDecorationData = try fields.decodeGatewayField(.avatarDecorationData)
        collectibles = try fields.decodeGatewayField(.collectibles)
    }
}

/// A GUILD_MEMBER_REMOVE dispatch. It supplies a user, not the former member profile.
public struct DiscordGatewayGuildMemberRemove: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let user: DiscordUser

    private enum CodingKeys: String, CodingKey {
        case user
        case guildID = "guild_id"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        user = try DiscordUser(from: fields.superDecoder(forKey: .user), allowOmittedNullableFields: true)
    }
}
