import Foundation

/// The wire states of a Gateway field that can be both omitted and null.
public enum DiscordGatewayField<Value: Equatable & Sendable>: Equatable, Sendable {
    /// Discord did not supply this field.
    case omitted
    /// Discord supplied an explicit JSON null.
    case null
    /// Discord supplied a non-null value, which may be empty.
    case value(Value)
}

/// A partial MESSAGE_UPDATE dispatch. Only the message and channel IDs are required.
///
/// Omission does not indicate a change. Non-nullable fields use nil for omission;
/// nullable fields use ``DiscordGatewayField`` to distinguish omission from null.
/// Empty content or collections are preserved even when Discord withholds content.
public struct DiscordGatewayMessageUpdate: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// A message author as supplied in an update.
    public struct Author: Decodable, Equatable, Sendable {
        /// The author Snowflake. It may identify a user or a webhook; the update
        /// can omit the separate webhook ID that disambiguates them.
        public let id: Snowflake<Author>
        /// The username or webhook name shown on the message.
        public let username: String
        /// The avatar hash, if set.
        public let avatar: String?
        /// Whether Discord marks the author as a bot, when supplied.
        public let isBot: Bool?

        private enum CodingKeys: String, CodingKey {
            case id, username, avatar
            case isBot = "bot"
        }
    }

    /// The nonce Discord supplied to correlate the message with a send request.
    public enum Nonce: Decodable, Equatable, Sendable {
        /// An integer nonce.
        case integer(Int64)
        /// A string nonce, even when it contains only digits.
        case string(String)

        /// Decodes either documented representation without converting between them.
        public init(from decoder: any Decoder) throws {
            let field = try decoder.singleValueContainer()
            if let value = try? field.decode(String.self) {
                self = .string(value)
            } else {
                self = .integer(try field.decode(Int64.self))
            }
        }
    }

    /// The message identifier.
    public let id: MessageID
    /// The channel containing the message.
    public let channelID: ChannelID
    /// The guild, when supplied.
    public let guildID: GuildID?
    /// Discord's numeric channel type, including unknown values.
    public let channelType: Int?
    /// The author, when supplied.
    public let author: Author?
    /// The author's guild member information, when supplied.
    public let member: DiscordGatewayMember?
    /// The webhook that generated the message, when supplied.
    public let webhookID: WebhookID?
    /// Text as supplied, including the empty string.
    public let content: String?
    /// When the message was sent, when supplied.
    public let timestamp: Date?
    /// When the message was edited. Null means Discord reports no edit timestamp.
    public let editedTimestamp: DiscordGatewayField<Date>
    /// Discord's numeric message type, including unknown values.
    public let type: Int?
    /// The message's flag bits, including unknown bits.
    public let flags: UInt64?
    /// Whether the message is pinned, when supplied.
    public let isPinned: Bool?
    /// The supplied TTS flag. Discord documents it as false in message updates.
    public let isTTS: Bool?
    /// Whether the message mentions everyone, when supplied.
    public let mentionsEveryone: Bool?
    /// Mentioned user identifiers in the supplied order.
    public let mentionedUserIDs: [UserID]?
    /// Mentioned role identifiers in the supplied order.
    public let mentionedRoleIDs: [RoleID]?
    /// Channel mention objects, when supplied.
    public let mentionChannels: [DiscordGatewayObject]?
    /// Attachment objects, when supplied.
    public let attachments: [DiscordGatewayObject]?
    /// Embed objects, when supplied.
    public let embeds: [DiscordGatewayObject]?
    /// Reaction summaries, when supplied.
    public let reactions: [DiscordGatewayReactionSummary]?
    /// The message nonce, when supplied.
    public let nonce: Nonce?
    /// The application associated with the message, when supplied.
    public let applicationID: ApplicationID?
    /// The message activity object, when supplied.
    public let activity: DiscordGatewayObject?
    /// The partial application object, when supplied.
    public let application: DiscordGatewayObject?
    /// The source message reference, when supplied.
    public let messageReference: DiscordGatewayObject?
    /// Forwarded message snapshots, when supplied.
    public let messageSnapshots: [DiscordGatewayObject]?
    /// The referenced message. Null means it was deleted or, for a thread starter,
    /// that it is unavailable to the bot.
    public let referencedMessage: DiscordGatewayField<DiscordMessage>
    /// The interaction metadata, when supplied.
    public let interactionMetadata: DiscordGatewayObject?
    /// The deprecated interaction object, when supplied.
    public let interaction: DiscordGatewayObject?
    /// The thread started from the message, when supplied.
    public let thread: DiscordGatewayObject?
    /// Message components, when supplied.
    public let components: [DiscordGatewayObject]?
    /// Partial sticker items, when supplied.
    public let stickerItems: [DiscordGatewayObject]?
    /// The deprecated sticker objects, when supplied.
    public let stickers: [DiscordGatewayObject]?
    /// Approximate position in a thread, when supplied.
    public let position: Int?
    /// Role subscription data, when supplied.
    public let roleSubscriptionData: DiscordGatewayObject?
    /// Resolved entities referenced by the message, when supplied.
    public let resolved: DiscordGatewayObject?
    /// The poll, when supplied.
    public let poll: DiscordGatewayObject?
    /// The call, when supplied.
    public let call: DiscordGatewayObject?
    /// The shared client theme, when supplied.
    public let sharedClientTheme: DiscordGatewayObject?
    /// The user who triggered the message when different from the author.
    public let actor: DiscordUser?

    private struct Mention: Decodable { let id: UserID }

    private enum CodingKeys: String, CodingKey {
        case id, author, member, content, timestamp, type, flags, mentions
        case attachments, embeds, reactions, nonce, activity, application, interaction, thread
        case components, stickers, position, resolved, poll, call, actor
        case channelID = "channel_id"
        case guildID = "guild_id"
        case channelType = "channel_type"
        case webhookID = "webhook_id"
        case editedTimestamp = "edited_timestamp"
        case isPinned = "pinned"
        case isTTS = "tts"
        case mentionsEveryone = "mention_everyone"
        case mentionedRoleIDs = "mention_roles"
        case mentionChannels = "mention_channels"
        case applicationID = "application_id"
        case messageReference = "message_reference"
        case messageSnapshots = "message_snapshots"
        case referencedMessage = "referenced_message"
        case interactionMetadata = "interaction_metadata"
        case stickerItems = "sticker_items"
        case roleSubscriptionData = "role_subscription_data"
        case sharedClientTheme = "shared_client_theme"
    }

    /// Decodes a partial message without supplying defaults for missing fields.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(MessageID.self, forKey: .id)
        channelID = try fields.decode(ChannelID.self, forKey: .channelID)
        guildID = try fields.decodeIfSupplied(.guildID)
        channelType = try fields.decodeIfSupplied(.channelType)
        author = try fields.decodeIfSupplied(.author)
        member = try fields.decodeIfSupplied(.member)
        webhookID = try fields.decodeIfSupplied(.webhookID)
        content = try fields.decodeIfSupplied(.content)
        let sent: DiscordTimestamp? = try fields.decodeIfSupplied(.timestamp)
        timestamp = sent?.value
        editedTimestamp = try fields.decodeGatewayField(.editedTimestamp) { (stamp: DiscordTimestamp) in stamp.value }
        type = try fields.decodeIfSupplied(.type)
        flags = try fields.decodeIfSupplied(.flags)
        isPinned = try fields.decodeIfSupplied(.isPinned)
        isTTS = try fields.decodeIfSupplied(.isTTS)
        mentionsEveryone = try fields.decodeIfSupplied(.mentionsEveryone)
        let mentions: [Mention]? = try fields.decodeIfSupplied(.mentions)
        mentionedUserIDs = mentions?.map(\.id)
        mentionedRoleIDs = try fields.decodeIfSupplied(.mentionedRoleIDs)
        mentionChannels = try fields.decodeIfSupplied(.mentionChannels)
        attachments = try fields.decodeIfSupplied(.attachments)
        embeds = try fields.decodeIfSupplied(.embeds)
        reactions = try fields.decodeIfSupplied(.reactions)
        nonce = try fields.decodeIfSupplied(.nonce)
        applicationID = try fields.decodeIfSupplied(.applicationID)
        activity = try fields.decodeIfSupplied(.activity)
        application = try fields.decodeIfSupplied(.application)
        messageReference = try fields.decodeIfSupplied(.messageReference)
        messageSnapshots = try fields.decodeIfSupplied(.messageSnapshots)
        referencedMessage = try fields.decodeGatewayField(.referencedMessage) { $0 }
        interactionMetadata = try fields.decodeIfSupplied(.interactionMetadata)
        interaction = try fields.decodeIfSupplied(.interaction)
        thread = try fields.decodeIfSupplied(.thread)
        components = try fields.decodeIfSupplied(.components)
        stickerItems = try fields.decodeIfSupplied(.stickerItems)
        stickers = try fields.decodeIfSupplied(.stickers)
        position = try fields.decodeIfSupplied(.position)
        roleSubscriptionData = try fields.decodeIfSupplied(.roleSubscriptionData)
        resolved = try fields.decodeIfSupplied(.resolved)
        poll = try fields.decodeIfSupplied(.poll)
        call = try fields.decodeIfSupplied(.call)
        sharedClientTheme = try fields.decodeIfSupplied(.sharedClientTheme)
        actor = if fields.contains(.actor) {
            try DiscordUser(from: fields.superDecoder(forKey: .actor), allowOmittedNullableFields: true)
        } else {
            nil
        }
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayMessageUpdate" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A MESSAGE_DELETE dispatch.
public struct DiscordGatewayMessageDelete: Decodable, Equatable, Sendable {
    /// The deleted message.
    public let id: MessageID
    /// The channel that contained the message.
    public let channelID: ChannelID
    /// The guild, when supplied.
    public let guildID: GuildID?

    private enum CodingKeys: String, CodingKey {
        case id
        case channelID = "channel_id"
        case guildID = "guild_id"
    }
}

/// A MESSAGE_DELETE_BULK dispatch.
public struct DiscordGatewayMessageDeleteBulk: Decodable, Equatable, Sendable {
    /// The deleted messages, in the order supplied by Discord.
    public let ids: [MessageID]
    /// The channel that contained the messages.
    public let channelID: ChannelID
    /// The guild, when supplied.
    public let guildID: GuildID?

    private enum CodingKeys: String, CodingKey {
        case ids
        case channelID = "channel_id"
        case guildID = "guild_id"
    }
}

/// A CHANNEL_PINS_UPDATE dispatch, sent for pinning or unpinning, not deletion.
public struct DiscordGatewayChannelPinsUpdate: Decodable, Equatable, Sendable {
    /// The channel whose pins changed.
    public let channelID: ChannelID
    /// The guild, when supplied.
    public let guildID: GuildID?
    /// When the most recent pin was added. Null means there are no pins.
    public let lastPinTimestamp: DiscordGatewayField<Date>

    private enum CodingKeys: String, CodingKey {
        case channelID = "channel_id"
        case guildID = "guild_id"
        case lastPinTimestamp = "last_pin_timestamp"
    }

    /// Decodes the channel and the optional, nullable pin timestamp.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        channelID = try fields.decode(ChannelID.self, forKey: .channelID)
        guildID = try fields.decodeIfPresent(GuildID.self, forKey: .guildID)
        lastPinTimestamp = try fields.decodeGatewayField(.lastPinTimestamp) { (stamp: DiscordTimestamp) in stamp.value }
    }
}

extension KeyedDecodingContainer {
    func decodeIfSupplied<Value: Decodable>(_ key: Key) throws -> Value? {
        guard contains(key) else { return nil }
        return try decode(Value.self, forKey: key)
    }

    func decodeGatewayField<Wire: Decodable, Value>(
        _ key: Key, transform: (Wire) -> Value
    ) throws -> DiscordGatewayField<Value> {
        guard contains(key) else { return .omitted }
        guard let wire = try decode(Wire?.self, forKey: key) else { return .null }
        return .value(transform(wire))
    }

    func decodeGatewayField<Value: Decodable>(_ key: Key) throws -> DiscordGatewayField<Value> {
        try decodeGatewayField(key) { $0 }
    }
}
