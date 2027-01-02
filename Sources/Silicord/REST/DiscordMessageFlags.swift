/// Received message flags. Bits not named by Silicord are preserved.
public struct DiscordMessageFlags: OptionSet, Decodable, Sendable {
    /// The full flag bitmask.
    public let rawValue: UInt64

    /// Creates a flag set without discarding unknown bits.
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    /// The message has been published to following channels.
    public static let crossposted = Self(rawValue: 1 << 0)
    /// The message originated in another channel.
    public static let isCrosspost = Self(rawValue: 1 << 1)
    /// Discord suppresses the message's embeds.
    public static let suppressEmbeds = Self(rawValue: 1 << 2)
    /// The source message for this crosspost was deleted.
    public static let sourceMessageDeleted = Self(rawValue: 1 << 3)
    /// The message came from Discord's urgent message system.
    public static let urgent = Self(rawValue: 1 << 4)
    /// The message has an associated thread.
    public static let hasThread = Self(rawValue: 1 << 5)
    /// The message is visible only to the invoking user.
    public static let ephemeral = Self(rawValue: 1 << 6)
    /// The interaction response is still in its loading state.
    public static let loading = Self(rawValue: 1 << 7)
    /// Some mentioned roles could not be added to the thread.
    public static let failedToMentionSomeRolesInThread = Self(rawValue: 1 << 8)
    /// The message does not trigger push or desktop notifications.
    public static let suppressNotifications = Self(rawValue: 1 << 12)
    /// The message is a voice message.
    public static let isVoiceMessage = Self(rawValue: 1 << 13)
    /// The message contains a forwarded snapshot.
    public static let hasSnapshot = Self(rawValue: 1 << 14)
    /// The message uses Components V2.
    public static let isComponentsV2 = Self(rawValue: 1 << 15)
}
