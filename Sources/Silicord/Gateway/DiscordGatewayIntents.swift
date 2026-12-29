/// Gateway intent flags for a Discord v10 Identify. An empty set requests no optional events.
///
/// Privileged intents must be enabled (and, where required, approved) for the bot.
/// Use ``init(rawValue:)`` to pass flags that Silicord does not yet name.
public struct DiscordGatewayIntents: OptionSet, Sendable {
    /// The bitmask sent to Discord.
    public let rawValue: UInt64

    /// Creates a set without discarding unknown bits.
    public init(rawValue: UInt64) { self.rawValue = rawValue }

    /// Guild, role, channel, and thread lifecycle events, thread sync and bot
    /// membership updates, and guild channel pin updates.
    public static let guilds = Self(rawValue: 1 << 0)
    /// Guild member events and thread membership changes for other users.
    /// Privileged. The bot's own membership updates do not require this intent.
    public static let guildMembers = Self(rawValue: 1 << 1)
    /// Guild ban and audit log entry events.
    public static let guildModeration = Self(rawValue: 1 << 2)
    /// Guild emoji, sticker, and soundboard events.
    public static let guildExpressions = Self(rawValue: 1 << 3)
    /// Integration lifecycle events.
    public static let guildIntegrations = Self(rawValue: 1 << 4)
    /// Webhook update events.
    public static let guildWebhooks = Self(rawValue: 1 << 5)
    /// Guild invite events.
    public static let guildInvites = Self(rawValue: 1 << 6)
    /// Guild voice state and voice channel effect events.
    public static let guildVoiceStates = Self(rawValue: 1 << 7)
    /// Guild presence events. Privileged.
    public static let guildPresences = Self(rawValue: 1 << 8)
    /// Guild message lifecycle events.
    public static let guildMessages = Self(rawValue: 1 << 9)
    /// Guild message reaction events.
    public static let guildMessageReactions = Self(rawValue: 1 << 10)
    /// Guild typing events.
    public static let guildMessageTyping = Self(rawValue: 1 << 11)
    /// Direct message lifecycle and channel pin events.
    public static let directMessages = Self(rawValue: 1 << 12)
    /// Direct message reaction events.
    public static let directMessageReactions = Self(rawValue: 1 << 13)
    /// Direct message typing events.
    public static let directMessageTyping = Self(rawValue: 1 << 14)
    /// Controls access to message content fields; does not subscribe to events. Privileged.
    public static let messageContent = Self(rawValue: 1 << 15)
    /// Guild scheduled event lifecycle and subscription events.
    public static let guildScheduledEvents = Self(rawValue: 1 << 16)
    /// Auto Moderation rule lifecycle events.
    public static let autoModerationConfiguration = Self(rawValue: 1 << 20)
    /// Auto Moderation action execution events.
    public static let autoModerationExecution = Self(rawValue: 1 << 21)
    /// Guild message poll vote events.
    public static let guildMessagePolls = Self(rawValue: 1 << 24)
    /// Direct message poll vote events.
    public static let directMessagePolls = Self(rawValue: 1 << 25)
}
