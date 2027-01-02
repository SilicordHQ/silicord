import Foundation

/// Guild member information sent with an interaction, not a complete guild member.
public struct DiscordInteractionMember: Decodable, Equatable, Sendable {
    /// The supplied member profile. Resolved members omit the embedded user and voice state.
    public let profile: DiscordGatewayMember
    /// The member's effective permissions at the source location, when supplied.
    public let permissions: DiscordPermissionBits?

    private enum CodingKeys: String, CodingKey { case permissions }

    /// Decodes the member profile and interaction-specific permissions.
    public init(from decoder: any Decoder) throws {
        profile = try DiscordGatewayMember(from: decoder)
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        permissions = try fields.decodeIfPresent(DiscordPermissionBits.self, forKey: .permissions)
    }
}

/// A channel snapshot sent with an interaction. It contains only the fields Discord supplied.
public struct DiscordInteractionChannel: Decodable, Equatable, Sendable {
    /// Thread state included for a resolved thread.
    public struct ThreadMetadata: Decodable, Equatable, Sendable {
        /// Whether the thread is archived.
        public let isArchived: Bool
        /// Inactive minutes before the thread is hidden.
        public let autoArchiveDuration: Int
        /// The ISO 8601 archive status timestamp as supplied by Discord.
        public let archiveTimestamp: String
        /// Whether the thread is locked.
        public let isLocked: Bool
        /// Whether non-moderators can invite users to a private thread.
        public let isInvitable: Bool?
        /// The ISO 8601 creation timestamp, when supplied.
        public let creationTimestamp: String?

        private enum CodingKeys: String, CodingKey {
            case isArchived = "archived"
            case autoArchiveDuration = "auto_archive_duration"
            case archiveTimestamp = "archive_timestamp"
            case isLocked = "locked"
            case isInvitable = "invitable"
            case creationTimestamp = "create_timestamp"
        }
    }

    /// The channel's identifier.
    public let id: ChannelID
    /// The numeric channel type, including unknown codes.
    public let type: Int
    /// The channel's name, when supplied.
    public let name: String?
    /// The caller's effective permissions on this channel, when supplied.
    public let permissions: DiscordPermissionBits?
    /// The application's effective permissions on this channel, when supplied.
    public let applicationPermissions: DiscordPermissionBits?
    /// The last message reported by Discord, when supplied.
    public let lastMessageID: MessageID?
    /// The ISO 8601 timestamp of the last pin, when supplied.
    public let lastPinTimestamp: String?
    /// Whether this channel is age-restricted, when supplied.
    public let isAgeRestricted: Bool?
    /// The parent channel, when supplied.
    public let parentID: ChannelID?
    /// The containing guild, when supplied.
    public let guildID: GuildID?
    /// Channel flag bits, when supplied.
    public let flags: UInt64?
    /// Slowmode delay in seconds, when supplied.
    public let rateLimitPerUser: Int?
    /// The channel topic, when supplied.
    public let topic: String?
    /// The channel sorting position, when supplied.
    public let position: Int?
    /// Thread state, when supplied.
    public let threadMetadata: ThreadMetadata?

    private enum CodingKeys: String, CodingKey {
        case id, type, name, permissions, flags, topic, position
        case applicationPermissions = "app_permissions"
        case lastMessageID = "last_message_id"
        case lastPinTimestamp = "last_pin_timestamp"
        case isAgeRestricted = "nsfw"
        case parentID = "parent_id"
        case guildID = "guild_id"
        case rateLimitPerUser = "rate_limit_per_user"
        case threadMetadata = "thread_metadata"
    }
}

/// Role information included in an interaction's resolved data.
public struct DiscordInteractionRole: Decodable, Equatable, Sendable {
    /// The role's primary and optional gradient colors as RGB integers.
    public struct Colors: Decodable, Equatable, Sendable {
        /// The primary role color.
        public let primary: Int
        /// The secondary gradient color, if set.
        public let secondary: Int?
        /// The tertiary gradient color, if set.
        public let tertiary: Int?

        private enum CodingKeys: String, CodingKey {
            case primary = "primary_color"
            case secondary = "secondary_color"
            case tertiary = "tertiary_color"
        }
    }

    /// The role's identifier.
    public let id: RoleID
    /// The name, when supplied.
    public let name: String?
    /// The legacy RGB color, when supplied.
    public let color: Int?
    /// The role's colors, when supplied.
    public let colors: Colors?
    /// Whether the role is shown separately in the member list, when supplied.
    public let isHoisted: Bool?
    /// The role's icon hash, when supplied.
    public let icon: String?
    /// The Unicode role icon, when supplied.
    public let unicodeEmoji: String?
    /// The role's sorting position, when supplied.
    public let position: Int?
    /// The role's permissions, when supplied.
    public let permissions: DiscordPermissionBits?
    /// Whether an integration manages the role, when supplied.
    public let isManaged: Bool?
    /// Whether members can mention the role, when supplied.
    public let isMentionable: Bool?
    /// Role flag bits, when supplied.
    public let flags: UInt64?
    /// Metadata for managed or special roles, when supplied.
    public let tags: DiscordRole.Tags?

    private enum CodingKeys: String, CodingKey {
        case id, name, color, colors, icon, position, permissions, flags, tags
        case isHoisted = "hoist"
        case unicodeEmoji = "unicode_emoji"
        case isManaged = "managed"
        case isMentionable = "mentionable"
    }
}

/// Metadata for a received Discord attachment. Decoding does not fetch the file.
public struct DiscordInteractionAttachment: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The attachment's identifier.
    public let id: AttachmentID
    /// The filename on Discord.
    public let filename: String
    /// The display title, when supplied.
    public let title: String?
    /// The alternative text, when supplied.
    public let description: String?
    /// The media type, when supplied.
    public let contentType: String?
    /// The file size in bytes.
    public let size: UInt64
    /// The file URL as supplied by Discord. It may be signed or expire.
    public let url: String
    /// The media proxy URL as supplied by Discord.
    public let proxyURL: String?
    /// Image or video height, when supplied.
    public let height: Int?
    /// Image or video width, when supplied.
    public let width: Int?
    /// ThumbHash image preview, when supplied.
    public let placeholder: String?
    /// The preview format version, when supplied.
    public let placeholderVersion: Int?
    /// Whether Discord treats the attachment as ephemeral, when supplied.
    public let isEphemeral: Bool?
    /// Media duration in seconds, when supplied.
    public let duration: Double?
    /// Base64-encoded audio waveform, when supplied.
    public let waveform: String?
    /// Attachment flag bits, including unknown bits, when supplied.
    public let flags: UInt64?

    private enum CodingKeys: String, CodingKey {
        case id, filename, title, description, size, url, height, width, placeholder, waveform, flags
        case contentType = "content_type"
        case proxyURL = "proxy_url"
        case placeholderVersion = "placeholder_version"
        case isEphemeral = "ephemeral"
        case duration = "duration_secs"
    }

    func containsText(where matches: (String) -> Bool) -> Bool {
        [filename, title, description, contentType, url, proxyURL, placeholder, waveform].contains {
            $0.map(matches) ?? false
        }
    }

    /// A debug description that omits server-provided fields, including signed URLs.
    public var debugDescription: String { "DiscordInteractionAttachment" }
    /// Reflection omits server-provided fields, including signed URLs.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// Attachment metadata on a received message or in resolved interaction data.
public typealias DiscordAttachment = DiscordInteractionAttachment

/// The supplied core fields of a resolved message, not a full REST message.
public struct DiscordInteractionMessage: Decodable, Equatable, Sendable {
    /// The message's identifier.
    public let id: MessageID
    /// The channel containing the message, when supplied.
    public let channelID: ChannelID?
    /// The message author, when supplied. The author may be a user or a webhook.
    public let author: DiscordGatewayMessageUpdate.Author?
    /// The originating webhook, when supplied.
    public let webhookID: WebhookID?
    /// The text as sent, including the empty string, or nil if omitted.
    public let content: String?
    /// The ISO 8601 send timestamp, when supplied.
    public let timestamp: String?
    /// The ISO 8601 edit timestamp, when supplied.
    public let editedTimestamp: String?
    /// The numeric message type, including unrecognized codes.
    public let type: Int?
    /// Message flag bits, when supplied.
    public let flags: UInt64?
    /// Whether the message is pinned, when supplied.
    public let isPinned: Bool?
    /// Whether the message uses text-to-speech, when supplied.
    public let isTTS: Bool?
    /// Whether the message mentions everyone, when supplied.
    public let mentionsEveryone: Bool?
    /// The IDs of mentioned roles, when supplied.
    public let mentionedRoleIDs: [RoleID]?
    /// Attachments on the message, when supplied.
    public let attachments: [DiscordInteractionAttachment]?

    private enum CodingKeys: String, CodingKey {
        case id, author, content, timestamp, type, flags, attachments
        case channelID = "channel_id"
        case webhookID = "webhook_id"
        case editedTimestamp = "edited_timestamp"
        case isPinned = "pinned"
        case isTTS = "tts"
        case mentionsEveryone = "mention_everyone"
        case mentionedRoleIDs = "mention_roles"
    }
}

/// Resources Discord included with a command. Nil maps were omitted; missing entries stay unresolved.
public struct DiscordInteractionResolvedData: Decodable, Equatable, Sendable {
    /// Users by ID, when supplied.
    public let users: [UserID: DiscordUser]?
    /// Partial guild members by user ID, when supplied. Look up their users in ``users``.
    public let members: [UserID: DiscordInteractionMember]?
    /// Partial channels by ID, when supplied.
    public let channels: [ChannelID: DiscordInteractionChannel]?
    /// Roles by ID, when supplied.
    public let roles: [RoleID: DiscordInteractionRole]?
    /// Partial messages by ID, when supplied.
    public let messages: [MessageID: DiscordInteractionMessage]?
    /// Attachments by ID, when supplied.
    public let attachments: [AttachmentID: DiscordInteractionAttachment]?

    /// A mentionable ID that Discord resolved as a user or role.
    public enum Mentionable: Equatable, Sendable {
        /// The resolved user.
        case user(DiscordUser)
        /// The resolved role.
        case role(DiscordInteractionRole)
    }

    /// Looks up a mentionable without a network request. Nil means there is no unambiguous match.
    public func mentionable(_ id: MentionableID) -> Mentionable? {
        switch (users?[UserID(rawValue: id.rawValue)], roles?[RoleID(rawValue: id.rawValue)]) {
        case (let user?, nil): .user(user)
        case (nil, let role?): .role(role)
        default: nil
        }
    }

    private enum CodingKeys: String, CodingKey { case users, members, channels, roles, messages, attachments }

    /// Decodes resource maps with decimal snowflake keys.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        users = try Self.map(InteractionUserBody.self, from: fields, key: .users, id: { $0.user.id })?.mapValues(\.user)
        members = try Self.map(DiscordInteractionMember.self, from: fields, key: .members, id: { $0.profile.user?.id })
        channels = try Self.map(DiscordInteractionChannel.self, from: fields, key: .channels, id: { $0.id })
        roles = try Self.map(DiscordInteractionRole.self, from: fields, key: .roles, id: { $0.id })
        messages = try Self.map(DiscordInteractionMessage.self, from: fields, key: .messages, id: { $0.id })
        attachments = try Self.map(DiscordInteractionAttachment.self, from: fields, key: .attachments, id: { $0.id })
    }

    private static func map<ID: LosslessStringConvertible & Hashable, Resource: Decodable>(
        _ type: Resource.Type, from fields: KeyedDecodingContainer<CodingKeys>,
        key: CodingKeys, id: (Resource) -> ID?
    ) throws -> [ID: Resource]? {
        guard fields.contains(key) else { return nil }
        let resources = try fields.decode([String: Resource].self, forKey: key)
        var result: [ID: Resource] = [:]
        result.reserveCapacity(resources.count)
        for (text, resource) in resources {
            guard let keyID = ID(text), result[keyID] == nil, id(resource).map({ $0 == keyID }) ?? true else {
                throw InteractionBodyError.malformed
            }
            result[keyID] = resource
        }
        return result
    }
}

struct InteractionUserBody: Decodable {
    let user: DiscordUser

    init(from decoder: any Decoder) throws {
        user = try DiscordUser(from: decoder, allowOmittedNullableFields: true)
    }
}
