/// A guild's widget configuration, not the public widget.
public struct DiscordGuildWidgetSettings: Decodable, Equatable, Sendable {
    public let isEnabled: Bool
    /// The invite channel, or nil if the widget does not generate an invite.
    public let channelID: ChannelID?

    private enum CodingKeys: String, CodingKey {
        case isEnabled = "enabled"
        case channelID = "channel_id"
    }
}

/// The public view of a guild's enabled widget.
public struct DiscordGuildWidget: Decodable, Equatable, Sendable {
    /// A voice or stage channel visible in the widget, not a complete channel.
    public struct Channel: Decodable, Equatable, Sendable {
        public let id: ChannelID
        public let name: String
        public let position: Int
    }

    /// An anonymized presence entry, not a guild member or Discord user object.
    public struct Member: Decodable, Equatable, Sendable {
        /// A widget-local identifier. Do not use it as a user Snowflake.
        public let id: String
        public let username: String
        public let discriminator: String
        public let avatar: String?
        /// Discord's presence status string, including unrecognized values.
        public let status: String
        public let avatarURL: String

        private enum CodingKeys: String, CodingKey {
            case id, username, discriminator, avatar, status
            case avatarURL = "avatar_url"
        }
    }

    public let id: GuildID
    public let name: String
    public let instantInvite: String?
    public let channels: [Channel]
    public let members: [Member]
    public let presenceCount: Int

    private enum CodingKeys: String, CodingKey {
        case id, name, channels, members
        case instantInvite = "instant_invite"
        case presenceCount = "presence_count"
    }
}

/// The PNG layout to request for a guild widget image.
public enum DiscordGuildWidgetImageStyle: String, Sendable {
    case shield, banner1, banner2, banner3, banner4
}

/// The guild's vanity invite code and use count, not a complete invite.
public struct DiscordGuildVanityURL: Decodable, Equatable, Sendable {
    /// Nil when no vanity code is set.
    public let code: String?
    public let uses: Int
}

/// A guild's welcome screen.
public struct DiscordGuildWelcomeScreen: Decodable, Equatable, Sendable {
    /// A channel and its display details on the welcome screen.
    public struct Channel: Decodable, Equatable, Sendable {
        public let channelID: ChannelID
        public let description: String
        public let emojiID: EmojiID?
        public let emojiName: String?

        private enum CodingKeys: String, CodingKey {
            case description
            case channelID = "channel_id"
            case emojiID = "emoji_id"
            case emojiName = "emoji_name"
        }
    }

    public let description: String?
    public let channels: [Channel]

    private enum CodingKeys: String, CodingKey {
        case description
        case channels = "welcome_channels"
    }
}

/// The configuration returned by Get Guild Onboarding.
public struct DiscordGuildOnboarding: Decodable, Equatable, Sendable {
    /// A question presented during onboarding or channel and role customization.
    public struct Prompt: Decodable, Equatable, Sendable {
        /// A selectable answer and the channels and roles it grants.
        public struct Option: Decodable, Equatable, Sendable {
            /// A custom or Unicode emoji used to display the option.
            public struct Emoji: Decodable, Equatable, Sendable {
                public let id: EmojiID?
                public let name: String?
                public let isAnimated: Bool?

                private enum CodingKeys: String, CodingKey {
                    case id, name
                    case isAnimated = "animated"
                }
            }

            public let id: GuildOnboardingOptionID
            public let title: String
            public let description: String
            public let channelIDs: [ChannelID]
            public let roleIDs: [RoleID]
            public let emoji: Emoji?

            private enum CodingKeys: String, CodingKey {
                case id, title, description, emoji
                case channelIDs = "channel_ids"
                case roleIDs = "role_ids"
            }
        }

        public let id: GuildOnboardingPromptID
        public let title: String
        /// The numeric prompt type, including unrecognized values.
        public let type: Int
        public let options: [Option]
        public let isSingleSelect: Bool
        public let isRequired: Bool
        public let isInOnboarding: Bool

        private enum CodingKeys: String, CodingKey {
            case id, title, type, options
            case isSingleSelect = "single_select"
            case isRequired = "required"
            case isInOnboarding = "in_onboarding"
        }
    }

    public let guildID: GuildID
    public let prompts: [Prompt]
    public let defaultChannelIDs: [ChannelID]
    public let isEnabled: Bool
    /// The numeric onboarding mode, including unrecognized values.
    public let mode: Int

    private enum CodingKeys: String, CodingKey {
        case prompts, mode
        case guildID = "guild_id"
        case defaultChannelIDs = "default_channel_ids"
        case isEnabled = "enabled"
    }
}
