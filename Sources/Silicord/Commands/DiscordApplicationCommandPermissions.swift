/// Command permission overrides returned for an application in a guild.
public struct DiscordApplicationCommandPermissions: Decodable, Equatable, Sendable {
    /// The owner of a permission entry set within the application.
    public enum Target: Equatable, Sendable {
        /// Defaults inherited by commands without their own permission overrides.
        case application(ApplicationID)
        /// Overrides specific to a registered command.
        case command(ApplicationCommandID)
    }

    /// A Discord permission override for a role, user, or channel.
    public struct Override: Decodable, Equatable, Sendable {
        /// A role, user, channel, scope-wide constant, or future type.
        public enum Target: Equatable, Sendable {
            /// The guild's everyone role is represented by the guild ID.
            case role(RoleID)
            /// A specific user.
            case user(UserID)
            /// A specific channel.
            case channel(ChannelID)
            /// Discord represents all channels with the guild ID minus one.
            case allChannels
            /// An unrecognized target type and the raw ID.
            case unknown(type: Int, id: UInt64)
        }

        /// The original Snowflake value, including special permission constants.
        public let id: Snowflake<Target>
        /// The original numeric override type.
        public let type: Int
        /// Whether the target is allowed to use the command.
        public let isAllowed: Bool

        /// Interprets the target in its containing guild, including the all-channels constant.
        public func target(in guild: GuildID) -> Target {
            switch type {
            case 1: .role(RoleID(rawValue: id.rawValue))
            case 2: .user(UserID(rawValue: id.rawValue))
            case 3 where guild.rawValue > 0 && id.rawValue == guild.rawValue - 1: .allChannels
            case 3: .channel(ChannelID(rawValue: id.rawValue))
            default: .unknown(type: type, id: id.rawValue)
            }
        }

        private enum CodingKeys: String, CodingKey {
            case id, type
            case isAllowed = "permission"
        }
    }

    /// The command or application Snowflake returned by Discord.
    public let id: Snowflake<Target>
    /// Application owning the permission rules.
    public let applicationID: ApplicationID
    /// The guild in which the rules apply.
    public let guildID: GuildID
    /// Whether the overrides apply to one command or to the application's defaults.
    public var target: Target {
        id.rawValue == applicationID.rawValue ? .application(applicationID) : .command(.init(rawValue: id.rawValue))
    }
    /// Permission overrides supplied by Discord.
    public let permissions: [Override]

    private enum CodingKeys: String, CodingKey {
        case id, permissions
        case applicationID = "application_id"
        case guildID = "guild_id"
    }
}
