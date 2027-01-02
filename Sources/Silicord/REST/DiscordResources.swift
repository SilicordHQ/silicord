import Foundation

/// The core identity fields of a Discord user.
public struct DiscordUser: Decodable, Equatable, Sendable {
    /// The user's identifier.
    public let id: UserID
    /// The user's account name.
    public let username: String
    /// The user's Discord discriminator.
    public let discriminator: String
    /// The user's display name, when set.
    public let globalName: String?
    /// The user's avatar hash, when set.
    public let avatar: String?
    /// Whether the account is a bot, when supplied.
    public let isBot: Bool?

    private enum CodingKeys: String, CodingKey {
        case id, username, discriminator, avatar
        case globalName = "global_name"
        case isBot = "bot"
    }

    /// Decodes the user object, requiring keys for documented nullable fields.
    public init(from decoder: any Decoder) throws {
        try self.init(from: decoder, allowOmittedNullableFields: false)
    }

    init(from decoder: any Decoder, allowOmittedNullableFields: Bool) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(UserID.self, forKey: .id)
        username = try fields.decode(String.self, forKey: .username)
        discriminator = try fields.decode(String.self, forKey: .discriminator)
        if allowOmittedNullableFields {
            globalName = try fields.decodeIfPresent(String.self, forKey: .globalName)
            avatar = try fields.decodeIfPresent(String.self, forKey: .avatar)
        } else {
            globalName = try fields.decode(String?.self, forKey: .globalName)
            avatar = try fields.decode(String?.self, forKey: .avatar)
        }
        isBot = try fields.decodeIfPresent(Bool.self, forKey: .isBot)
    }
}

/// A received message from REST, the Gateway, or an interaction response.
public struct DiscordMessage: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// A user or webhook presented as the message author.
    public struct Author: Equatable, Sendable {
        /// An author identifier scoped to the source of the message.
        public enum ID: Sendable, Equatable {
            /// An ordinary user or bot author.
            case user(UserID)
            /// A webhook author. Its identifier is not a user ID.
            case webhook(WebhookID)
        }

        /// The author identifier.
        public let id: ID
        /// The username or webhook name shown on the message.
        public let username: String
        /// The author's avatar hash, when set.
        public let avatar: String?
        /// Whether Discord marks the author as a bot, when supplied.
        public let isBot: Bool?
    }

    /// The message identifier.
    public let id: MessageID
    /// The channel the message belongs to.
    public let channelID: ChannelID
    /// The message author.
    public let author: Author
    /// Text returned by Discord. This can be empty, including when Discord withholds message content.
    public let content: String
    /// When the message was sent.
    public let timestamp: Date
    /// When the message was edited, or nil if it has not been edited.
    public let editedTimestamp: Date?
    /// Discord's numeric message type. Unknown values are preserved.
    public let type: Int
    /// Whether the message is pinned.
    public let isPinned: Bool
    /// Whether the message was sent with text-to-speech.
    public let isTTS: Bool
    /// Whether the message mentions everyone.
    public let mentionsEveryone: Bool
    /// The received embeds. Discord may withhold them, even when the message has embeds.
    public let embeds: [DiscordEmbed]
    /// The received attachment metadata. Discord may withhold it, and decoding never downloads files.
    public let attachments: [DiscordAttachment]
    /// Discord's message flags, when supplied.
    public let flags: DiscordMessageFlags?

    private enum CodingKeys: String, CodingKey {
        case id, author, content, timestamp, type, embeds, attachments, flags
        case channelID = "channel_id"
        case editedTimestamp = "edited_timestamp"
        case webhookID = "webhook_id"
        case isPinned = "pinned"
        case isTTS = "tts"
        case mentionsEveryone = "mention_everyone"
    }

    private enum AuthorKeys: String, CodingKey {
        case id, username, avatar
        case isBot = "bot"
    }

    /// Decodes the message object, including Discord's ISO 8601 timestamps.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(MessageID.self, forKey: .id)
        channelID = try fields.decode(ChannelID.self, forKey: .channelID)
        content = try fields.decode(String.self, forKey: .content)
        timestamp = try fields.decode(DiscordTimestamp.self, forKey: .timestamp).value
        editedTimestamp = try fields.decode(DiscordTimestamp?.self, forKey: .editedTimestamp)?.value
        type = try fields.decode(Int.self, forKey: .type)
        isPinned = try fields.decode(Bool.self, forKey: .isPinned)
        isTTS = try fields.decode(Bool.self, forKey: .isTTS)
        mentionsEveryone = try fields.decode(Bool.self, forKey: .mentionsEveryone)
        embeds = try fields.decodeIfPresent([DiscordEmbed].self, forKey: .embeds) ?? []
        attachments = try fields.decodeIfPresent([DiscordAttachment].self, forKey: .attachments) ?? []
        flags = try fields.decodeIfPresent(DiscordMessageFlags.self, forKey: .flags)

        let authorFields = try fields.nestedContainer(keyedBy: AuthorKeys.self, forKey: .author)
        let webhookID = try fields.decodeIfPresent(WebhookID.self, forKey: .webhookID)
        let authorID: Author.ID = if webhookID != nil {
            .webhook(try authorFields.decode(WebhookID.self, forKey: .id))
        } else {
            .user(try authorFields.decode(UserID.self, forKey: .id))
        }
        author = Author(
            id: authorID,
            username: try authorFields.decode(String.self, forKey: .username),
            avatar: try authorFields.decode(String?.self, forKey: .avatar),
            isBot: try authorFields.decodeIfPresent(Bool.self, forKey: .isBot)
        )
    }

    func containsText(where matches: (String) -> Bool) -> Bool {
        matches(content) || matches(author.username) || (author.avatar.map(matches) ?? false)
            || embeds.contains { $0.containsText(where: matches) }
            || attachments.contains { $0.containsText(where: matches) }
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordMessage" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

struct DiscordTimestamp: Decodable, Equatable, Sendable {
    let text: String
    let value: Date

    init?(_ text: String) {
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        guard let date = (try? fractional.parse(text)) ?? (try? Date.ISO8601FormatStyle().parse(text)) else {
            return nil
        }
        self.text = text
        value = date
    }

    init(from decoder: any Decoder) throws {
        let field = try decoder.singleValueContainer()
        let text = try field.decode(String.self)
        guard let timestamp = Self(text) else {
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Expected an ISO 8601 timestamp.")
        }
        self = timestamp
    }
}
