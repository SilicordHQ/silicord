import Foundation

/// Guild data shared by available GUILD_CREATE and GUILD_UPDATE payloads, not a REST snapshot.
///
/// Updates may omit fields. Omitted fields do not describe the current state.
public struct DiscordGatewayGuild: Decodable, Equatable, Sendable {
    public let id: GuildID
    public let name: String?
    public let icon: DiscordGatewayField<String>
    public let splash: DiscordGatewayField<String>
    public let discoverySplash: DiscordGatewayField<String>
    public let banner: DiscordGatewayField<String>
    public let description: DiscordGatewayField<String>
    public let ownerID: UserID?
    public let applicationID: DiscordGatewayField<ApplicationID>
    public let afkChannelID: DiscordGatewayField<ChannelID>
    public let afkTimeout: Int?
    public let widgetEnabled: Bool?
    public let widgetChannelID: DiscordGatewayField<ChannelID>
    public let verificationLevel: DiscordGuildVerificationLevel?
    public let defaultMessageNotifications: DiscordGuildNotificationLevel?
    public let explicitContentFilter: DiscordGuildContentFilter?
    public let roles: [DiscordRole]?
    public let emojis: [DiscordCustomEmoji]?
    public let stickers: [DiscordSticker]?
    public let features: [DiscordGuildFeature]?
    public let mfaLevel: Int?
    public let systemChannelID: DiscordGatewayField<ChannelID>
    public let systemChannelFlags: DiscordGuildSystemChannelFlags?
    public let rulesChannelID: DiscordGatewayField<ChannelID>
    public let publicUpdatesChannelID: DiscordGatewayField<ChannelID>
    public let safetyAlertsChannelID: DiscordGatewayField<ChannelID>
    public let maxPresences: DiscordGatewayField<Int>
    public let maxMembers: Int?
    public let maxVideoChannelUsers: Int?
    public let maxStageVideoChannelUsers: Int?
    public let vanityURLCode: DiscordGatewayField<String>
    public let premiumTier: Int?
    public let premiumSubscriptionCount: Int?
    public let preferredLocale: String?
    public let nsfwLevel: Int?
    public let premiumProgressBarEnabled: Bool?
    public let incidentsData: DiscordGatewayField<DiscordGuildIncidents>

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, splash, banner, description, roles, emojis, stickers, features
        case discoverySplash = "discovery_splash"
        case ownerID = "owner_id"
        case applicationID = "application_id"
        case afkChannelID = "afk_channel_id"
        case afkTimeout = "afk_timeout"
        case widgetEnabled = "widget_enabled"
        case widgetChannelID = "widget_channel_id"
        case verificationLevel = "verification_level"
        case defaultMessageNotifications = "default_message_notifications"
        case explicitContentFilter = "explicit_content_filter"
        case mfaLevel = "mfa_level"
        case systemChannelID = "system_channel_id"
        case systemChannelFlags = "system_channel_flags"
        case rulesChannelID = "rules_channel_id"
        case publicUpdatesChannelID = "public_updates_channel_id"
        case safetyAlertsChannelID = "safety_alerts_channel_id"
        case maxPresences = "max_presences"
        case maxMembers = "max_members"
        case maxVideoChannelUsers = "max_video_channel_users"
        case maxStageVideoChannelUsers = "max_stage_video_channel_users"
        case vanityURLCode = "vanity_url_code"
        case premiumTier = "premium_tier"
        case premiumSubscriptionCount = "premium_subscription_count"
        case preferredLocale = "preferred_locale"
        case nsfwLevel = "nsfw_level"
        case premiumProgressBarEnabled = "premium_progress_bar_enabled"
        case incidentsData = "incidents_data"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(GuildID.self, forKey: .id)
        name = try fields.decodeIfSupplied(.name)
        icon = try fields.decodeGatewayField(.icon)
        splash = try fields.decodeGatewayField(.splash)
        discoverySplash = try fields.decodeGatewayField(.discoverySplash)
        banner = try fields.decodeGatewayField(.banner)
        description = try fields.decodeGatewayField(.description)
        ownerID = try fields.decodeIfSupplied(.ownerID)
        applicationID = try fields.decodeGatewayField(.applicationID)
        afkChannelID = try fields.decodeGatewayField(.afkChannelID)
        afkTimeout = try fields.decodeIfSupplied(.afkTimeout)
        widgetEnabled = try fields.decodeIfSupplied(.widgetEnabled)
        widgetChannelID = try fields.decodeGatewayField(.widgetChannelID)
        verificationLevel = try fields.decodeIfSupplied(.verificationLevel)
        defaultMessageNotifications = try fields.decodeIfSupplied(.defaultMessageNotifications)
        explicitContentFilter = try fields.decodeIfSupplied(.explicitContentFilter)
        roles = try fields.decodeIfSupplied(.roles)
        emojis = try fields.decodeIfSupplied(.emojis)
        stickers = try fields.decodeIfSupplied(.stickers)
        features = try fields.decodeIfSupplied(.features)
        mfaLevel = try fields.decodeIfSupplied(.mfaLevel)
        systemChannelID = try fields.decodeGatewayField(.systemChannelID)
        systemChannelFlags = try fields.decodeIfSupplied(.systemChannelFlags)
        rulesChannelID = try fields.decodeGatewayField(.rulesChannelID)
        publicUpdatesChannelID = try fields.decodeGatewayField(.publicUpdatesChannelID)
        safetyAlertsChannelID = try fields.decodeGatewayField(.safetyAlertsChannelID)
        maxPresences = try fields.decodeGatewayField(.maxPresences)
        maxMembers = try fields.decodeIfSupplied(.maxMembers)
        maxVideoChannelUsers = try fields.decodeIfSupplied(.maxVideoChannelUsers)
        maxStageVideoChannelUsers = try fields.decodeIfSupplied(.maxStageVideoChannelUsers)
        vanityURLCode = try fields.decodeGatewayField(.vanityURLCode)
        premiumTier = try fields.decodeIfSupplied(.premiumTier)
        premiumSubscriptionCount = try fields.decodeIfSupplied(.premiumSubscriptionCount)
        preferredLocale = try fields.decodeIfSupplied(.preferredLocale)
        nsfwLevel = try fields.decodeIfSupplied(.nsfwLevel)
        premiumProgressBarEnabled = try fields.decodeIfSupplied(.premiumProgressBarEnabled)
        incidentsData = try fields.decodeGatewayField(.incidentsData)
    }
}

/// A GUILD_CREATE dispatch, which can be an outage notice instead of guild data.
public enum DiscordGatewayGuildCreate: Decodable, Equatable, Sendable {
    /// The guild and its supplied resources.
    indirect case available(Available)
    /// The guild is temporarily unavailable.
    case unavailable(GuildID)

    public var guildID: GuildID {
        switch self {
        case .available(let data): data.guild.id
        case .unavailable(let id): id
        }
    }

    /// The available form of a GUILD_CREATE dispatch.
    public struct Available: Decodable, Equatable, Sendable {
        public let guild: DiscordGatewayGuild
        /// When the authenticated bot joined the guild, if supplied.
        public let joinedAt: Date?
        public let isLarge: Bool?
        /// The total guild member count, not the size of the supplied member list.
        public let memberCount: Int?
        /// The member profiles Discord supplied, which may be a subset of the roster.
        public let members: [DiscordPartialGuildMember]?
        /// The guild channels supplied by Discord. An entry can omit its guild ID.
        public let channels: [DiscordChannel]?
        /// Active threads visible to the bot.
        public let threads: [DiscordChannel]?

        private enum CodingKeys: String, CodingKey {
            case name, members, channels, threads
            case joinedAt = "joined_at"
            case isLarge = "large"
            case memberCount = "member_count"
        }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            guild = try DiscordGatewayGuild(from: decoder)
            guard guild.name != nil else {
                throw DecodingError.keyNotFound(CodingKeys.name, .init(
                    codingPath: decoder.codingPath, debugDescription: "An available guild must have a name."
                ))
            }
            joinedAt = try fields.decodeIfSupplied(.joinedAt).map { (timestamp: DiscordTimestamp) in timestamp.value }
            isLarge = try fields.decodeIfSupplied(.isLarge)
            memberCount = try fields.decodeIfSupplied(.memberCount)
            members = try fields.decodeIfSupplied(.members)
            channels = try fields.decodeIfSupplied(.channels)
            threads = try fields.decodeIfSupplied(.threads)
        }
    }

    private enum CodingKeys: String, CodingKey { case id, unavailable }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        if try fields.decodeIfSupplied(.unavailable) == true {
            self = .unavailable(try fields.decode(GuildID.self, forKey: .id))
        } else {
            self = .available(try Available(from: decoder))
        }
    }
}

/// A GUILD_DELETE dispatch, not a guild or a record of who initiated removal.
public struct DiscordGatewayGuildDelete: Decodable, Equatable, Sendable {
    public enum Disposition: Equatable, Sendable {
        /// The guild is temporarily unavailable. It can be delivered again in GUILD_CREATE.
        case unavailable
        /// The bot left or was removed from the guild.
        case removed
    }

    public let guildID: GuildID
    public let disposition: Disposition

    private enum CodingKeys: String, CodingKey { case id, unavailable }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .id)
        disposition = try fields.decodeIfSupplied(.unavailable) == true ? .unavailable : .removed
    }
}

/// The guild and role supplied by GUILD_ROLE_CREATE or GUILD_ROLE_UPDATE.
public struct DiscordGatewayGuildRole: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let role: DiscordRole

    private enum CodingKeys: String, CodingKey {
        case role
        case guildID = "guild_id"
    }
}

/// The identifiers supplied by GUILD_ROLE_DELETE.
public struct DiscordGatewayGuildRoleDelete: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let roleID: RoleID

    private enum CodingKeys: String, CodingKey {
        case guildID = "guild_id"
        case roleID = "role_id"
    }
}
