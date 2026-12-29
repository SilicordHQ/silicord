/// Creation settings shared by message threads, standalone threads, and posts.
public struct DiscordThreadCreate: Encodable, Sendable {
    public var name: String
    /// Optional archive duration in minutes: 60, 1440, 4320, or 10080.
    public var autoArchiveDuration: Int?
    /// Slowmode in seconds (0...21600). Omission lets Discord apply its default.
    public var rateLimitPerUser: DiscordGuildField<Int>

    public init(
        name: String, autoArchiveDuration: Int? = nil, rateLimitPerUser: DiscordGuildField<Int> = .omitted
    ) {
        self.name = name
        self.autoArchiveDuration = autoArchiveDuration
        self.rateLimitPerUser = rateLimitPerUser
    }

    public func encode(to encoder: any Encoder) throws {
        try ThreadCreationPayload(thread: self).encode(to: encoder)
    }

    func validate() throws {
        try validateChannelName(name)
        try validateAutoArchiveDuration(autoArchiveDuration)
        try validateChannelSlowmode(rateLimitPerUser.suppliedValue)
    }
}

/// The type to create when a thread has no source message.
public enum DiscordStandaloneThreadKind: Sendable {
    /// A public thread in a guild text channel.
    case publicThread
    /// A thread in a guild announcement channel.
    case announcementThread
    /// A private thread in a guild text channel.
    ///
    /// Set `invitable` to control whether non-moderators can invite other
    /// non-moderators. Nil leaves the decision to Discord's default.
    case privateThread(invitable: Bool? = nil)

    var channelType: DiscordChannelType {
        switch self {
        case .publicThread: .publicThread
        case .announcementThread: .announcementThread
        case .privateThread: .privateThread
        }
    }

    var parentType: DiscordChannelType {
        channelType == .announcementThread ? .guildAnnouncement : .guildText
    }
}

/// A forum or media post and its plain-text initial message.
public struct DiscordForumPostCreate: Encodable, Sendable {
    public var thread: DiscordThreadCreate
    /// Nonempty text of at most 2,000 Unicode scalars.
    public var content: String
    /// Mention categories Discord may parse. An empty set disables all parsing.
    public var allowedMentions: Set<DiscordMentionType>
    /// Up to five tags from the parent channel. Discord checks tag eligibility.
    public var appliedTags: [ForumTagID]?

    public init(
        thread: DiscordThreadCreate, content: String,
        allowedMentions: Set<DiscordMentionType> = [], appliedTags: [ForumTagID]? = nil
    ) {
        self.thread = thread
        self.content = content
        self.allowedMentions = allowedMentions
        self.appliedTags = appliedTags
    }

    public func encode(to encoder: any Encoder) throws {
        try ThreadCreationPayload(thread: thread, message: message, appliedTags: appliedTags).encode(to: encoder)
    }

    private var message: CreateMessagePayload {
        CreateMessagePayload(content: content, allowedMentions: allowedMentions)
    }

    func validate() throws {
        try thread.validate()
        try message.validate()
        if let appliedTags, appliedTags.count > 5 { throw DiscordChannelRequestError.tooManyAppliedTags }
    }
}

/// Local validation failures specific to thread operations.
public enum DiscordThreadRequestError: Error, Equatable, Sendable {
    /// The supplied parent channel type does not support this creation operation.
    case invalidParentType
    /// Archived thread page limits must be in 2...100.
    case invalidArchiveLimit
    /// Thread member page limits must be in 1...100.
    case invalidMemberLimit
    /// Discord v10 does not paginate members unless guild member expansion is enabled.
    case memberPaginationRequiresExpansion
}

struct ThreadCreationPayload: Encodable {
    let thread: DiscordThreadCreate
    var kind: DiscordStandaloneThreadKind?
    var message: CreateMessagePayload?
    var appliedTags: [ForumTagID]?

    private enum CodingKeys: String, CodingKey {
        case name, type, invitable, message
        case autoArchiveDuration = "auto_archive_duration"
        case rateLimitPerUser = "rate_limit_per_user"
        case appliedTags = "applied_tags"
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(thread.name, forKey: .name)
        try fields.encodeIfPresent(thread.autoArchiveDuration, forKey: .autoArchiveDuration)
        try thread.rateLimitPerUser.encode(into: &fields, forKey: .rateLimitPerUser)
        try fields.encodeIfPresent(kind?.channelType, forKey: .type)
        if case .privateThread(let invitable)? = kind {
            try fields.encodeIfPresent(invitable, forKey: .invitable)
        }
        try fields.encodeIfPresent(message, forKey: .message)
        try fields.encodeIfPresent(appliedTags, forKey: .appliedTags)
    }
}
