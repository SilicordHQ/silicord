/// The guild snapshot returned by Get Guild and Modify Guild, not a Gateway guild.
public struct DiscordGuild: Decodable, Equatable, Sendable {
    public let id: GuildID
    public let name: String
    /// The guild's icon hash, when set.
    public let icon: String?
    public let splash: String?
    public let discoverySplash: String?
    public let banner: String?
    public let description: String?
    public let ownerID: UserID
    /// The creating application, when applicable.
    public let applicationID: ApplicationID?
    public let afkChannelID: ChannelID?
    /// The AFK timeout in seconds.
    public let afkTimeout: Int
    public let widgetEnabled: Bool?
    public let widgetChannelID: ChannelID?
    public let verificationLevel: DiscordGuildVerificationLevel
    public let defaultMessageNotifications: DiscordGuildNotificationLevel
    public let explicitContentFilter: DiscordGuildContentFilter
    public let roles: [DiscordRole]
    public let emojis: [DiscordCustomEmoji]
    public let stickers: [DiscordSticker]?
    public let features: [DiscordGuildFeature]
    /// The numeric moderation MFA level, including unrecognized values.
    public let mfaLevel: Int
    public let systemChannelID: ChannelID?
    public let systemChannelFlags: DiscordGuildSystemChannelFlags
    public let rulesChannelID: ChannelID?
    public let publicUpdatesChannelID: ChannelID?
    public let safetyAlertsChannelID: ChannelID?
    public let maxPresences: Int?
    public let maxMembers: Int?
    public let maxVideoChannelUsers: Int?
    public let maxStageVideoChannelUsers: Int?
    public let vanityURLCode: String?
    /// The numeric Server Boost tier, including unrecognized values.
    public let premiumTier: Int
    public let premiumSubscriptionCount: Int?
    public let preferredLocale: String
    /// The numeric age-restriction level, including unrecognized values.
    public let nsfwLevel: Int
    public let premiumProgressBarEnabled: Bool
    /// Included when Discord returns counts for Get Guild.
    public let approximateMemberCount: Int?
    /// Included when Discord returns counts for Get Guild.
    public let approximatePresenceCount: Int?
    public let incidentsData: DiscordGuildIncidents?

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
        case approximateMemberCount = "approximate_member_count"
        case approximatePresenceCount = "approximate_presence_count"
        case incidentsData = "incidents_data"
    }
}

/// A current-user guild list entry with information relative to the bot.
public struct DiscordPartialGuild: Decodable, Equatable, Sendable {
    public let id: GuildID
    public let name: String
    public let icon: String?
    public let banner: String?
    public let features: [DiscordGuildFeature]
    /// Whether the requesting account owns the guild.
    public let isOwner: Bool
    /// The requesting account's guild permissions, excluding overwrites and implicit permissions.
    public let permissions: DiscordPermissionBits
    public let approximateMemberCount: Int?
    public let approximatePresenceCount: Int?

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, banner, features, permissions
        case isOwner = "owner"
        case approximateMemberCount = "approximate_member_count"
        case approximatePresenceCount = "approximate_presence_count"
    }
}

/// A preview available to guild members or for discoverable guilds.
public struct DiscordGuildPreview: Decodable, Equatable, Sendable {
    public let id: GuildID
    public let name: String
    public let icon: String?
    public let splash: String?
    public let discoverySplash: String?
    public let description: String?
    public let features: [DiscordGuildFeature]
    public let emojis: [DiscordCustomEmoji]
    public let stickers: [DiscordSticker]
    public let approximateMemberCount: Int
    public let approximatePresenceCount: Int

    private enum CodingKeys: String, CodingKey {
        case id, name, icon, splash, description, features, emojis, stickers
        case discoverySplash = "discovery_splash"
        case approximateMemberCount = "approximate_member_count"
        case approximatePresenceCount = "approximate_presence_count"
    }
}

/// The guild's incident timestamps in ISO 8601, as supplied by Discord.
public struct DiscordGuildIncidents: Decodable, Equatable, Sendable {
    public let invitesDisabledUntil: String?
    public let dmsDisabledUntil: String?
    public let dmSpamDetectedAt: String?
    public let raidDetectedAt: String?

    private enum CodingKeys: String, CodingKey {
        case invitesDisabledUntil = "invites_disabled_until"
        case dmsDisabledUntil = "dms_disabled_until"
        case dmSpamDetectedAt = "dm_spam_detected_at"
        case raidDetectedAt = "raid_detected_at"
    }
}
