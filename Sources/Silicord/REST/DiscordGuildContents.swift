/// Core fields of a role returned with a full guild snapshot.
public struct DiscordRole: Decodable, Equatable, Sendable {
    /// The same color object returned for interaction roles.
    public typealias Colors = DiscordInteractionRole.Colors

    public let id: RoleID
    public let name: String
    public let permissions: DiscordPermissionBits
    public let position: Int
    /// The legacy RGB value. Prefer ``colors`` when available.
    public let color: Int
    public let colors: Colors?
    public let icon: String?
    public let unicodeEmoji: String?
    public let isHoisted: Bool
    public let isManaged: Bool
    public let isMentionable: Bool
    public let flags: UInt64?

    private enum CodingKeys: String, CodingKey {
        case id, name, permissions, position, color, colors, icon, flags
        case unicodeEmoji = "unicode_emoji"
        case isHoisted = "hoist"
        case isManaged = "managed"
        case isMentionable = "mentionable"
    }
}

/// A sticker included in a guild or guild preview.
public struct DiscordSticker: Decodable, Equatable, Sendable {
    public let id: StickerID
    public let name: String
    public let description: String?
    public let tags: String
    /// Discord's numeric sticker type, including unrecognized values.
    public let type: Int
    /// Discord's numeric sticker format, including unrecognized values.
    public let formatType: Int
    public let isAvailable: Bool?
    public let guildID: GuildID?
    public let user: DiscordUser?

    private enum CodingKeys: String, CodingKey {
        case id, name, description, tags, type, user
        case formatType = "format_type"
        case isAvailable = "available"
        case guildID = "guild_id"
    }
}
