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

/// A THREAD_LIST_SYNC dispatch when the bot gains access to visible threads.
public struct DiscordGatewayThreadListSync: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    /// The parent channels covered by this sync, including those with no active
    /// threads. Nil denotes a guild-wide sync and is distinct from an empty list.
    public let channelIDs: [ChannelID]?
    /// The active, visible threads in scope.
    public let threads: [DiscordChannel]
    /// The bot's memberships in the synced threads. Match entries by thread ID.
    public let members: [DiscordThreadMember]

    private enum CodingKeys: String, CodingKey {
        case guildID = "guild_id"
        case channelIDs = "channel_ids"
        case threads, members
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        channelIDs = try fields.decodeIfSupplied(.channelIDs)
        threads = try fields.decode([DiscordChannel].self, forKey: .threads)
        members = try fields.decode([DiscordThreadMember].self, forKey: .members)
    }
}

/// A THREAD_MEMBER_UPDATE dispatch for the bot's own membership.
public struct DiscordGatewayThreadMemberUpdate: Decodable, Equatable, Sendable {
    public let guildID: GuildID
    public let membership: DiscordThreadMember

    private enum CodingKeys: String, CodingKey { case guildID = "guild_id" }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        membership = try DiscordThreadMember(from: decoder)
    }
}

/// A THREAD_MEMBERS_UPDATE dispatch for additions and removals in a visible thread.
///
/// With Guilds alone, Discord only sends updates involving the bot. Updates
/// for other users require the privileged Guild Members intent.
public struct DiscordGatewayThreadMembersUpdate: Decodable, Equatable, Sendable {
    /// The data supplied for an added thread member.
    public struct AddedMember: Decodable, Equatable, Sendable {
        /// Thread membership, with a guild profile if Discord supplied one.
        public let membership: DiscordThreadMember
        /// The nullable presence object, without a dedicated presence schema.
        public let presence: DiscordGatewayField<DiscordGatewayObject>

        private enum CodingKeys: String, CodingKey { case presence }

        public init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: CodingKeys.self)
            membership = try DiscordThreadMember(from: decoder)
            presence = try fields.decodeGatewayField(.presence)
        }
    }

    public let threadID: ChannelID
    public let guildID: GuildID
    /// Discord's approximate member count, capped at 50.
    public let memberCount: Int
    /// Nil when Discord omitted the list, not when it sent an empty list.
    public let addedMembers: [AddedMember]?
    /// Nil when Discord omitted the list, not when it sent an empty list.
    public let removedMemberIDs: [UserID]?

    private enum CodingKeys: String, CodingKey {
        case threadID = "id"
        case guildID = "guild_id"
        case memberCount = "member_count"
        case addedMembers = "added_members"
        case removedMemberIDs = "removed_member_ids"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        threadID = try fields.decode(ChannelID.self, forKey: .threadID)
        guildID = try fields.decode(GuildID.self, forKey: .guildID)
        memberCount = try fields.decode(Int.self, forKey: .memberCount)
        addedMembers = try fields.decodeIfSupplied(.addedMembers)
        removedMemberIDs = try fields.decodeIfSupplied(.removedMemberIDs)
    }
}
