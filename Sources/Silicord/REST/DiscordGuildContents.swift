/// A role as supplied by guild REST endpoints and Gateway guild and role dispatches.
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
    /// Role flag bits, including unknown bits, when supplied.
    public let flags: UInt64?
    public let tags: Tags?

    private enum CodingKeys: String, CodingKey {
        case id, name, permissions, position, color, colors, icon, flags, tags
        case unicodeEmoji = "unicode_emoji"
        case isHoisted = "hoist"
        case isManaged = "managed"
        case isMentionable = "mentionable"
    }
}

extension DiscordRole {
    /// Links to the role's managing resources and markers for special role types.
    public struct Tags: Decodable, Equatable, Sendable {
        public let botID: UserID?
        public let integrationID: IntegrationID?
        public let subscriptionListingID: RoleSubscriptionListingID?
        public let isPremiumSubscriber: Bool
        public let isAvailableForPurchase: Bool
        public let isGuildConnection: Bool

        private enum CodingKeys: String, CodingKey {
            case botID = "bot_id"
            case integrationID = "integration_id"
            case subscriptionListingID = "subscription_listing_id"
            case isPremiumSubscriber = "premium_subscriber"
            case isAvailableForPurchase = "available_for_purchase"
            case isGuildConnection = "guild_connections"
        }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            botID = try fields.decodeIfPresent(UserID.self, forKey: .botID)
            integrationID = try fields.decodeIfPresent(IntegrationID.self, forKey: .integrationID)
            subscriptionListingID = try fields.decodeIfPresent(RoleSubscriptionListingID.self, forKey: .subscriptionListingID)
            isPremiumSubscriber = try Self.marker(.isPremiumSubscriber, in: fields)
            isAvailableForPurchase = try Self.marker(.isAvailableForPurchase, in: fields)
            isGuildConnection = try Self.marker(.isGuildConnection, in: fields)
        }

        private static func marker(_ key: CodingKeys, in fields: KeyedDecodingContainer<CodingKeys>) throws -> Bool {
            guard fields.contains(key) else { return false }
            guard try fields.decodeNil(forKey: key) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: fields, debugDescription: "Expected a null role tag.")
            }
            return true
        }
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
