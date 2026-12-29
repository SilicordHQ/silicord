/// A Discord guild feature identifier. Unknown identifiers round-trip unchanged.
public struct DiscordGuildFeature: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: String

    public init(rawValue: String) { self.rawValue = rawValue }

    public static let animatedBanner = Self(rawValue: "ANIMATED_BANNER")
    public static let animatedIcon = Self(rawValue: "ANIMATED_ICON")
    public static let banner = Self(rawValue: "BANNER")
    public static let community = Self(rawValue: "COMMUNITY")
    public static let discoverable = Self(rawValue: "DISCOVERABLE")
    public static let invitesDisabled = Self(rawValue: "INVITES_DISABLED")
    public static let inviteSplash = Self(rawValue: "INVITE_SPLASH")
    public static let raidAlertsDisabled = Self(rawValue: "RAID_ALERTS_DISABLED")
    public static let vanityURL = Self(rawValue: "VANITY_URL")
}

/// The requirements for participating in a guild. Unknown levels are preserved.
public struct DiscordGuildVerificationLevel: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let none = Self(rawValue: 0)
    public static let low = Self(rawValue: 1)
    public static let medium = Self(rawValue: 2)
    public static let high = Self(rawValue: 3)
    public static let veryHigh = Self(rawValue: 4)
}

/// The guild's default notification policy. Unknown values are preserved.
public struct DiscordGuildNotificationLevel: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let allMessages = Self(rawValue: 0)
    public static let onlyMentions = Self(rawValue: 1)
}

/// The guild's media scanning policy. Unknown values are preserved.
public struct DiscordGuildContentFilter: RawRepresentable, Codable, Hashable, Sendable {
    public let rawValue: Int

    public init(rawValue: Int) { self.rawValue = rawValue }

    public static let disabled = Self(rawValue: 0)
    public static let membersWithoutRoles = Self(rawValue: 1)
    public static let allMembers = Self(rawValue: 2)
}

/// Suppression flags for the guild's system channel, including unrecognized bits.
public struct DiscordGuildSystemChannelFlags: OptionSet, Codable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let suppressJoinNotifications = Self(rawValue: 1 << 0)
    public static let suppressPremiumSubscriptions = Self(rawValue: 1 << 1)
    public static let suppressGuildReminderNotifications = Self(rawValue: 1 << 2)
    public static let suppressJoinNotificationReplies = Self(rawValue: 1 << 3)
    public static let suppressRoleSubscriptionPurchaseNotifications = Self(rawValue: 1 << 4)
    public static let suppressRoleSubscriptionPurchaseNotificationReplies = Self(rawValue: 1 << 5)
}
