import Foundation

/// An unsigned 64-bit Discord identifier scoped to a resource kind.
///
/// Use a resource alias such as ``UserID`` or ``GuildID`` to prevent mixing IDs.
/// The raw value identifies neither the kind nor whether the resource exists.
///
/// `Codable` uses a single decimal string, not a number or keyed object, matching
/// the representation of Discord-generated IDs in JSON.
public struct Snowflake<Kind>: RawRepresentable, LosslessStringConvertible, Codable, Hashable, Sendable {
    /// The full unsigned value, including the timestamp and lower identifier bits.
    public let rawValue: UInt64

    /// Creates an identifier from any unsigned 64-bit value.
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// Parses a nonempty string of ASCII decimal digits as an unsigned 64-bit value.
    ///
    /// Leading zeros are accepted. Signs, whitespace, other characters, and values
    /// above `UInt64.max` return `nil`.
    public init?(_ description: String) {
        guard let rawValue = UInt64(description),
              description.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else {
            return nil
        }
        self.init(rawValue: rawValue)
    }

    /// The decimal representation without leading zeros, except for `"0"` itself.
    public var description: String {
        String(rawValue)
    }

    /// The creation timestamp encoded in the ID, in exact milliseconds since the Unix epoch.
    ///
    /// Discord stores milliseconds since 2015-01-01T00:00:00Z in the upper 42 bits.
    /// See the [Discord Snowflake reference](https://docs.discord.com/developers/reference#snowflakes).
    public var creationTimestampMilliseconds: UInt64 {
        // The 42-bit offset plus the Discord epoch fits in UInt64 for every raw value.
        (rawValue >> 22) + 1_420_070_400_000
    }

    /// The encoded creation time as a Foundation date.
    ///
    /// Use ``creationTimestampMilliseconds`` for exact integer arithmetic.
    public var creationDate: Date {
        Date(timeIntervalSince1970: Double(creationTimestampMilliseconds) / 1_000)
    }

    /// Decodes a decimal string. Numeric values and invalid strings are rejected.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let string = try container.decode(String.self)
        guard let snowflake = Self(string) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected an unsigned 64-bit decimal snowflake string."
            )
        }
        self = snowflake
    }

    /// Encodes the identifier as a single canonical decimal string.
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// Type markers that distinguish Discord resource identifiers at compile time.
public enum SnowflakeKind {
    /// The kind of a user identifier.
    public enum User {}
    /// The kind of a guild identifier.
    public enum Guild {}
    /// The kind of a channel identifier.
    public enum Channel {}
    /// The kind of a forum or media channel tag identifier.
    public enum ForumTag {}
    /// The kind of a message identifier.
    public enum Message {}
    /// The kind of an attachment identifier.
    public enum Attachment {}
    /// The kind of a custom emoji identifier.
    public enum Emoji {}
    /// The kind of a sticker identifier.
    public enum Sticker {}
    /// The kind of a guild onboarding prompt identifier.
    public enum GuildOnboardingPrompt {}
    /// The kind of a guild onboarding option identifier.
    public enum GuildOnboardingOption {}
    /// The kind of an application identifier.
    public enum Application {}
    /// The kind of an application command identifier.
    public enum ApplicationCommand {}
    /// The kind of an application command version.
    public enum ApplicationCommandVersion {}
    /// The kind of a role identifier.
    public enum Role {}
    /// The kind of a guild integration identifier.
    public enum Integration {}
    /// The kind of a role subscription listing identifier.
    public enum RoleSubscriptionListing {}
    /// The kind of an interaction identifier.
    public enum Interaction {}
    /// The kind of a user-or-role option identifier.
    public enum Mentionable {}
    /// The kind of an authorizing owner for an unrecognized installation type.
    public enum InstallationOwner {}
    /// The kind of a webhook identifier.
    public enum Webhook {}
}

/// A Discord user identifier.
public typealias UserID = Snowflake<SnowflakeKind.User>
/// A Discord guild identifier.
public typealias GuildID = Snowflake<SnowflakeKind.Guild>
/// A Discord channel identifier.
public typealias ChannelID = Snowflake<SnowflakeKind.Channel>
/// A tag identifier in a Discord forum or media channel.
public typealias ForumTagID = Snowflake<SnowflakeKind.ForumTag>
/// A Discord message identifier.
public typealias MessageID = Snowflake<SnowflakeKind.Message>
/// A Discord attachment identifier.
public typealias AttachmentID = Snowflake<SnowflakeKind.Attachment>
/// A Discord custom emoji identifier. Unicode emoji have no Snowflake ID.
public typealias EmojiID = Snowflake<SnowflakeKind.Emoji>
/// A Discord sticker identifier.
public typealias StickerID = Snowflake<SnowflakeKind.Sticker>
/// A Discord guild onboarding prompt identifier.
public typealias GuildOnboardingPromptID = Snowflake<SnowflakeKind.GuildOnboardingPrompt>
/// A Discord guild onboarding option identifier.
public typealias GuildOnboardingOptionID = Snowflake<SnowflakeKind.GuildOnboardingOption>
/// A Discord application identifier.
public typealias ApplicationID = Snowflake<SnowflakeKind.Application>
/// A Discord application command identifier.
public typealias ApplicationCommandID = Snowflake<SnowflakeKind.ApplicationCommand>
/// A Discord application command revision, not the command's identifier.
public typealias ApplicationCommandVersion = Snowflake<SnowflakeKind.ApplicationCommandVersion>
/// A Discord role identifier.
public typealias RoleID = Snowflake<SnowflakeKind.Role>
/// A Discord guild integration identifier.
public typealias IntegrationID = Snowflake<SnowflakeKind.Integration>
/// A Discord role subscription listing identifier.
public typealias RoleSubscriptionListingID = Snowflake<SnowflakeKind.RoleSubscriptionListing>

/// A Discord webhook identifier.
public typealias WebhookID = Snowflake<SnowflakeKind.Webhook>

/// A Discord interaction identifier.
public typealias InteractionID = Snowflake<SnowflakeKind.Interaction>
/// A Discord user or role identifier whose kind is not known without resolution.
public typealias MentionableID = Snowflake<SnowflakeKind.Mentionable>
/// A Discord installation owner identifier whose kind is not recognized.
public typealias InstallationOwnerID = Snowflake<SnowflakeKind.InstallationOwner>
