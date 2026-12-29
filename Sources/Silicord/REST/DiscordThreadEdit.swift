/// Settings that can be changed through Modify Channel for an existing thread.
public struct DiscordThreadEdit: Encodable, Sendable {
    public var name: String?
    public var archived: Bool?
    /// Inactivity timeout in minutes.
    public var autoArchiveDuration: Int?
    public var locked: Bool?
    /// Only applies to private threads.
    public var invitable: Bool?
    public var rateLimitPerUser: DiscordGuildField<Int> = .omitted
    public var flags: DiscordChannelFlags?
    /// A replacement tag list for a forum or media thread. An empty list removes all tags.
    public var appliedTags: [ForumTagID]?

    public init(name: String? = nil) { self.name = name }

    private enum CodingKeys: String, CodingKey {
        case name, archived, locked, invitable, flags
        case autoArchiveDuration = "auto_archive_duration"
        case rateLimitPerUser = "rate_limit_per_user"
        case appliedTags = "applied_tags"
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(name, forKey: .name)
        try fields.encodeIfPresent(archived, forKey: .archived)
        try fields.encodeIfPresent(autoArchiveDuration, forKey: .autoArchiveDuration)
        try fields.encodeIfPresent(locked, forKey: .locked)
        try fields.encodeIfPresent(invitable, forKey: .invitable)
        try rateLimitPerUser.encode(into: &fields, forKey: .rateLimitPerUser)
        try fields.encodeIfPresent(flags, forKey: .flags)
        try fields.encodeIfPresent(appliedTags, forKey: .appliedTags)
    }

    func validate() throws {
        try validateChannelName(name)
        try validateAutoArchiveDuration(autoArchiveDuration)
        try validateChannelSlowmode(rateLimitPerUser.suppliedValue)
        if let appliedTags, appliedTags.count > 5 { throw DiscordChannelRequestError.tooManyAppliedTags }
    }
}
