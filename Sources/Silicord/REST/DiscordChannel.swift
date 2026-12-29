import Foundation

/// Discord's numeric channel type, including values unknown to Silicord.
public struct DiscordChannelType: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let guildText = Self(rawValue: 0)
    public static let directMessage = Self(rawValue: 1)
    public static let guildVoice = Self(rawValue: 2)
    public static let groupDirectMessage = Self(rawValue: 3)
    public static let guildCategory = Self(rawValue: 4)
    public static let guildAnnouncement = Self(rawValue: 5)
    public static let announcementThread = Self(rawValue: 10)
    public static let publicThread = Self(rawValue: 11)
    public static let privateThread = Self(rawValue: 12)
    public static let guildStageVoice = Self(rawValue: 13)
    public static let guildDirectory = Self(rawValue: 14)
    public static let guildForum = Self(rawValue: 15)
    public static let guildMedia = Self(rawValue: 16)

    var isThread: Bool {
        switch self {
        case .announcementThread, .publicThread, .privateThread: true
        default: false
        }
    }

    var isDirectMessage: Bool { self == .directMessage || self == .groupDirectMessage }
    var isForumOrMedia: Bool { self == .guildForum || self == .guildMedia }
    var isVoice: Bool { self == .guildVoice || self == .guildStageVoice }
    var isGuildChannel: Bool {
        switch self {
        case .guildText, .guildVoice, .guildCategory, .guildAnnouncement, .guildStageVoice,
             .guildDirectory, .guildForum, .guildMedia: true
        default: false
        }
    }

    var isTextOrAnnouncement: Bool { self == .guildText || self == .guildAnnouncement }
}

/// Channel flags. Unknown bits are preserved.
public struct DiscordChannelFlags: OptionSet, Codable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let pinned = Self(rawValue: 1 << 1)
    public static let requireTag = Self(rawValue: 1 << 4)
    public static let hideMediaDownloadOptions = Self(rawValue: 1 << 15)
    public static let channelObfuscated = Self(rawValue: 1 << 17)
    public static let isSpoilerChannel = Self(rawValue: 1 << 21)
}

/// A Discord channel with shared identifiers and details selected by its numeric type.
///
/// A missing or null response field is nil. An empty array, zero, or false is
/// preserved as a supplied value. Nested values are not synthesized for partial payloads.
public struct DiscordChannel: Decodable, Equatable, Sendable {
    /// The channel's identifier.
    public let id: ChannelID
    /// Discord's numeric channel type. Unknown values are preserved.
    public let type: Int
    /// The typed view of the numeric channel type.
    public var kind: DiscordChannelType { .init(rawValue: type) }
    /// The containing guild, when supplied.
    public let guildID: GuildID?
    /// The channel's name, when available.
    public let name: String?
    /// The channel's topic, when available.
    public let topic: String?
    /// The channel flags, when supplied.
    public let flags: DiscordChannelFlags?
    /// The payload for this kind of channel.
    public let details: Details

    public enum Details: Equatable, Sendable {
        /// A non-thread guild channel, including a category.
        case guild(DiscordGuildChannel)
        case thread(DiscordThreadChannel)
        /// A one-to-one or group direct-message payload.
        case directMessage(DiscordDirectMessageChannel)
        /// An unrecognized kind without a guild ID. Shared fields remain available.
        case unknown
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, name, topic, flags
        case guildID = "guild_id"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(ChannelID.self, forKey: .id)
        type = try fields.decode(Int.self, forKey: .type)
        name = try fields.decodeIfPresent(String.self, forKey: .name)
        topic = try fields.decodeIfPresent(String.self, forKey: .topic)
        guildID = try fields.decodeIfPresent(GuildID.self, forKey: .guildID)
        flags = try fields.decodeIfPresent(DiscordChannelFlags.self, forKey: .flags)

        let kind = DiscordChannelType(rawValue: type)
        if kind.isThread {
            details = .thread(try DiscordThreadChannel(from: decoder))
        } else if kind.isDirectMessage {
            details = .directMessage(try DiscordDirectMessageChannel(from: decoder))
        } else if kind.isGuildChannel || guildID != nil {
            details = .guild(try DiscordGuildChannel(from: decoder, kind: kind))
        } else {
            details = .unknown
        }
    }
}

/// Data reported for a non-thread guild channel, including categories.
public struct DiscordGuildChannel: Equatable, Sendable {
    /// The ID reported as the channel's last activity. The resource may no longer exist.
    public enum LastActivity: Equatable, Sendable {
        case message(MessageID)
        case thread(ChannelID)
    }

    public let position: Int?
    public let permissionOverwrites: [DiscordChannelPermissionOverwrite]?
    public let isNSFW: Bool?
    /// The parent category, if any. Categories do not themselves have a parent.
    public let parentID: ChannelID?
    /// The last message, or the last thread for forum and media channels.
    public let lastActivity: LastActivity?
    public var lastPinTimestamp: Date? { lastPin?.value }
    public let rateLimitPerUser: Int?
    public let defaultAutoArchiveDuration: Int?
    public let defaultThreadRateLimitPerUser: Int?
    /// Computed invoker permissions, when included in resolved interaction data.
    public let permissions: DiscordPermissionBits?
    /// Computed app permissions, when included in resolved interaction data.
    public let appPermissions: DiscordPermissionBits?
    public let voice: DiscordChannelVoiceSettings?
    public let forum: DiscordChannelForumSettings?

    private let lastPin: DiscordTimestamp?

    private enum CodingKeys: String, CodingKey {
        case position, permissions
        case permissionOverwrites = "permission_overwrites"
        case isNSFW = "nsfw"
        case parentID = "parent_id"
        case lastActivity = "last_message_id"
        case lastPin = "last_pin_timestamp"
        case rateLimitPerUser = "rate_limit_per_user"
        case defaultAutoArchiveDuration = "default_auto_archive_duration"
        case defaultThreadRateLimitPerUser = "default_thread_rate_limit_per_user"
        case appPermissions = "app_permissions"
    }

    init(from decoder: any Decoder, kind: DiscordChannelType) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        position = try fields.decodeIfPresent(Int.self, forKey: .position)
        permissionOverwrites = try fields.decodeIfPresent([DiscordChannelPermissionOverwrite].self, forKey: .permissionOverwrites)
        isNSFW = try fields.decodeIfPresent(Bool.self, forKey: .isNSFW)
        parentID = try fields.decodeIfPresent(ChannelID.self, forKey: .parentID)
        if kind.isForumOrMedia {
            lastActivity = try fields.decodeIfPresent(ChannelID.self, forKey: .lastActivity).map(LastActivity.thread)
        } else {
            lastActivity = try fields.decodeIfPresent(MessageID.self, forKey: .lastActivity).map(LastActivity.message)
        }
        lastPin = try fields.decodeIfPresent(DiscordTimestamp.self, forKey: .lastPin)
        rateLimitPerUser = try fields.decodeIfPresent(Int.self, forKey: .rateLimitPerUser)
        defaultAutoArchiveDuration = try fields.decodeIfPresent(Int.self, forKey: .defaultAutoArchiveDuration)
        defaultThreadRateLimitPerUser = try fields.decodeIfPresent(Int.self, forKey: .defaultThreadRateLimitPerUser)
        permissions = try fields.decodeIfPresent(DiscordPermissionBits.self, forKey: .permissions)
        appPermissions = try fields.decodeIfPresent(DiscordPermissionBits.self, forKey: .appPermissions)
        voice = kind.isVoice ? try DiscordChannelVoiceSettings(from: decoder) : nil
        forum = kind.isForumOrMedia ? try DiscordChannelForumSettings(from: decoder) : nil
    }
}

/// Settings reported for a voice or stage channel.
public struct DiscordChannelVoiceSettings: Decodable, Equatable, Sendable {
    public let bitrate: Int?
    public let userLimit: Int?
    /// Nil when Discord chooses the region or does not report it.
    public let rtcRegion: String?
    /// Discord's numeric video quality mode, when reported.
    public let videoQualityMode: Int?

    private enum CodingKeys: String, CodingKey {
        case bitrate
        case userLimit = "user_limit"
        case rtcRegion = "rtc_region"
        case videoQualityMode = "video_quality_mode"
    }
}

/// Settings reported for a forum or media channel.
public struct DiscordChannelForumSettings: Decodable, Equatable, Sendable {
    public let availableTags: [DiscordForumTag]?
    public let defaultReactionEmoji: DiscordDefaultReaction?
    /// Discord's numeric default sort order, or nil when not set or not reported.
    public let defaultSortOrder: Int?
    /// Discord's numeric default layout, reported for forums.
    public let defaultForumLayout: Int?

    private enum CodingKeys: String, CodingKey {
        case availableTags = "available_tags"
        case defaultReactionEmoji = "default_reaction_emoji"
        case defaultSortOrder = "default_sort_order"
        case defaultForumLayout = "default_forum_layout"
    }
}

/// A tag returned for a forum or media channel.
public struct DiscordForumTag: Decodable, Equatable, Sendable {
    public let id: ForumTagID
    public let name: String
    public let moderated: Bool
    public let emojiID: EmojiID?
    public let emojiName: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, moderated
        case emojiID = "emoji_id"
        case emojiName = "emoji_name"
    }
}

/// The default reaction for posts in a forum or media channel.
public struct DiscordDefaultReaction: Codable, Equatable, Sendable {
    public let emojiID: EmojiID?
    public let emojiName: String?

    public init(emojiID: EmojiID) {
        self.emojiID = emojiID
        emojiName = nil
    }

    public init(emojiName: String) {
        emojiID = nil
        self.emojiName = emojiName
    }

    private enum CodingKeys: String, CodingKey {
        case emojiID = "emoji_id"
        case emojiName = "emoji_name"
    }
}
