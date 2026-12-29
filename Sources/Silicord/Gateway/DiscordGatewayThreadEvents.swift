/// A THREAD_CREATE dispatch, also sent when the bot is added to an existing thread.
public struct DiscordGatewayThreadCreate: Decodable, Equatable, Sendable {
    /// The channel, including the bot's thread membership if supplied.
    public let channel: DiscordChannel
    /// Discord supplies this flag for a newly created thread. Nil means it was omitted.
    public let newlyCreated: Bool?

    private enum CodingKeys: String, CodingKey { case newlyCreated = "newly_created" }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        channel = try DiscordChannel(from: decoder)
        newlyCreated = try fields.decodeIfSupplied(.newlyCreated)
    }
}

/// A THREAD_DELETE dispatch, containing only identifiers and the numeric channel type.
public struct DiscordGatewayThreadDelete: Decodable, Equatable, Sendable {
    public let id: ChannelID
    public let guildID: GuildID
    public let parentID: ChannelID
    /// The channel type, including unrecognized values.
    public let kind: DiscordChannelType

    private enum CodingKeys: String, CodingKey {
        case id
        case guildID = "guild_id"
        case parentID = "parent_id"
        case kind = "type"
    }
}
