import Foundation

/// Emoji information supplied with reactions, not a complete guild emoji resource.
public struct DiscordGatewayReactionEmoji: Decodable, Equatable, Sendable {
    /// The custom emoji ID. Unicode emoji have no ID.
    public let id: EmojiID?
    /// The Unicode sequence or custom name. Discord can omit a custom emoji's name
    /// or send null if its data is unavailable.
    public let name: String?
    /// Whether the emoji is animated, when supplied.
    public let isAnimated: Bool?

    /// The corresponding REST route input, or nil if the custom name is unavailable.
    public var reactionEmoji: DiscordReactionEmoji? {
        guard let name else { return nil }
        if let id { return .custom(name: name, id: id) }
        return .unicode(name)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name
        case isAnimated = "animated"
    }

    /// Decodes a partial emoji, requiring a custom ID or a name.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decodeIfPresent(EmojiID.self, forKey: .id)
        name = try fields.decodeIfPresent(String.self, forKey: .name)
        isAnimated = try fields.decodeIfPresent(Bool.self, forKey: .isAnimated)
        guard id != nil || name != nil else {
            throw DecodingError.dataCorruptedError(
                forKey: .name, in: fields, debugDescription: "Expected an emoji ID or name."
            )
        }
    }
}

/// A partial guild member profile, as supplied in Gateway and interaction payloads.
public struct DiscordGatewayMember: Decodable, Equatable, Sendable {
    /// The member's user, when supplied. Message author context omits it.
    public let user: DiscordUser?
    /// The guild nickname, when set.
    public let nickname: String?
    /// The guild avatar hash, when set.
    public let avatar: String?
    /// The guild banner hash, when set.
    public let banner: String?
    /// The member's role IDs, when supplied.
    public let roles: [RoleID]?
    /// When the member joined the guild, if available.
    public let joinedAt: Date?
    /// When the member began boosting the guild, if applicable.
    public let premiumSince: Date?
    /// Whether the member is server deafened, when supplied.
    public let isDeafened: Bool?
    /// Whether the member is server muted, when supplied.
    public let isMuted: Bool?
    /// The member's flag bits, including unknown bits, when supplied.
    public let flags: UInt64?
    /// The typed flags, without defaulting an omitted field to an empty set.
    public var memberFlags: DiscordGuildMemberFlags? {
        flags.map(DiscordGuildMemberFlags.init(rawValue:))
    }
    /// Whether member screening is pending, when supplied.
    public let isPending: Bool?
    /// When the member's timeout expires, if set.
    public let communicationDisabledUntil: Date?

    private enum CodingKeys: String, CodingKey {
        case user, avatar, banner, roles, flags
        case nickname = "nick"
        case joinedAt = "joined_at"
        case premiumSince = "premium_since"
        case isDeafened = "deaf"
        case isMuted = "mute"
        case isPending = "pending"
        case communicationDisabledUntil = "communication_disabled_until"
    }

    /// Decodes supplied member properties without assuming that partial context is complete.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if fields.contains(.user) {
            user = try DiscordUser(from: fields.superDecoder(forKey: .user), allowOmittedNullableFields: true)
        } else {
            user = nil
        }
        nickname = try fields.decodeIfPresent(String.self, forKey: .nickname)
        avatar = try fields.decodeIfPresent(String.self, forKey: .avatar)
        banner = try fields.decodeIfPresent(String.self, forKey: .banner)
        roles = try fields.decodeIfPresent([RoleID].self, forKey: .roles)
        joinedAt = try fields.decodeIfPresent(DiscordTimestamp.self, forKey: .joinedAt)?.value
        premiumSince = try fields.decodeIfPresent(DiscordTimestamp.self, forKey: .premiumSince)?.value
        isDeafened = try fields.decodeIfPresent(Bool.self, forKey: .isDeafened)
        isMuted = try fields.decodeIfPresent(Bool.self, forKey: .isMuted)
        flags = try fields.decodeIfPresent(UInt64.self, forKey: .flags)
        isPending = try fields.decodeIfPresent(Bool.self, forKey: .isPending)
        communicationDisabledUntil = try fields.decodeIfPresent(DiscordTimestamp.self, forKey: .communicationDisabledUntil)?.value
    }
}

/// A message's aggregate reaction information, when included in a message update.
public struct DiscordGatewayReactionSummary: Decodable, Equatable, Sendable {
    /// The breakdown of reaction counts.
    public struct CountDetails: Decodable, Equatable, Sendable {
        /// The normal reaction count.
        public let normal: Int
        /// The burst reaction count.
        public let burst: Int
    }

    /// The combined normal and burst count.
    public let count: Int
    /// The normal and burst counts separately.
    public let countDetails: CountDetails
    /// Whether the connected user reacted normally.
    public let me: Bool
    /// Whether the connected user added a burst reaction.
    public let meBurst: Bool
    /// The emoji associated with the counts.
    public let emoji: DiscordGatewayReactionEmoji
    /// Colors used for the burst animation.
    public let burstColors: [String]

    private enum CodingKeys: String, CodingKey {
        case count, me, emoji
        case countDetails = "count_details"
        case meBurst = "me_burst"
        case burstColors = "burst_colors"
    }
}

/// A MESSAGE_REACTION_ADD dispatch.
public struct DiscordGatewayMessageReactionAdd: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The user who reacted.
    public let userID: UserID
    /// The message's channel.
    public let channelID: ChannelID
    /// The message that received the reaction.
    public let messageID: MessageID
    /// The guild, when supplied.
    public let guildID: GuildID?
    /// The reacting member, when supplied in a guild.
    public let member: DiscordGatewayMember?
    /// The emoji used.
    public let emoji: DiscordGatewayReactionEmoji
    /// The message's author, when supplied.
    public let messageAuthorID: UserID?
    /// Whether Discord marks the reaction as a burst.
    public let burst: Bool
    /// Colors Discord supplied for the burst animation, in `#rrggbb` format.
    public let burstColors: [String]?
    /// Discord's numeric reaction type, including unknown values.
    public let type: Int

    /// The reaction type if Silicord recognizes its numeric value.
    public var reactionType: DiscordReactionType? { DiscordReactionType(rawValue: type) }

    private enum CodingKeys: String, CodingKey {
        case member, emoji, burst, type
        case userID = "user_id"
        case channelID = "channel_id"
        case messageID = "message_id"
        case guildID = "guild_id"
        case messageAuthorID = "message_author_id"
        case burstColors = "burst_colors"
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayMessageReactionAdd" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A MESSAGE_REACTION_REMOVE dispatch.
public struct DiscordGatewayMessageReactionRemove: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The user whose reaction was removed.
    public let userID: UserID
    /// The message's channel.
    public let channelID: ChannelID
    /// The message that lost the reaction.
    public let messageID: MessageID
    /// The guild, when supplied.
    public let guildID: GuildID?
    /// The emoji removed.
    public let emoji: DiscordGatewayReactionEmoji
    /// Whether Discord marks the removed reaction as a burst.
    public let burst: Bool
    /// Discord's numeric reaction type, including unknown values.
    public let type: Int

    /// The reaction type if Silicord recognizes its numeric value.
    public var reactionType: DiscordReactionType? { DiscordReactionType(rawValue: type) }

    private enum CodingKeys: String, CodingKey {
        case emoji, burst, type
        case userID = "user_id"
        case channelID = "channel_id"
        case messageID = "message_id"
        case guildID = "guild_id"
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayMessageReactionRemove" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A MESSAGE_REACTION_REMOVE_ALL dispatch.
public struct DiscordGatewayMessageReactionRemoveAll: Decodable, Equatable, Sendable {
    /// The message's channel.
    public let channelID: ChannelID
    /// The message whose reactions were removed.
    public let messageID: MessageID
    /// The guild, when supplied.
    public let guildID: GuildID?

    private enum CodingKeys: String, CodingKey {
        case channelID = "channel_id"
        case messageID = "message_id"
        case guildID = "guild_id"
    }
}

/// A MESSAGE_REACTION_REMOVE_EMOJI dispatch.
public struct DiscordGatewayMessageReactionRemoveEmoji: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The message's channel.
    public let channelID: ChannelID
    /// The message whose reactions to this emoji were removed.
    public let messageID: MessageID
    /// The guild, when supplied.
    public let guildID: GuildID?
    /// The emoji for which all reactions were removed.
    public let emoji: DiscordGatewayReactionEmoji

    private enum CodingKeys: String, CodingKey {
        case emoji
        case channelID = "channel_id"
        case messageID = "message_id"
        case guildID = "guild_id"
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayMessageReactionRemoveEmoji" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A GUILD_EMOJIS_UPDATE dispatch.
public struct DiscordGatewayGuildEmojisUpdate: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The guild whose custom emojis changed.
    public let guildID: GuildID
    /// The guild's updated custom emoji list, which may be empty.
    public let emojis: [DiscordCustomEmoji]

    private enum CodingKeys: String, CodingKey {
        case emojis
        case guildID = "guild_id"
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayGuildEmojisUpdate" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}
