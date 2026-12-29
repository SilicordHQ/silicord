/// A request to create a non-thread guild channel. Omit `kind` for Discord's text channel default.
public struct DiscordGuildChannelCreate: Encodable, Sendable {
    public var name: String
    public var kind: DiscordGuildField<DiscordChannelType>
    public var settings: DiscordGuildChannelSettings

    public init(
        name: String, kind: DiscordGuildField<DiscordChannelType> = .omitted,
        settings: DiscordGuildChannelSettings = .init()
    ) {
        self.name = name
        self.kind = kind
        self.settings = settings
    }

    public func encode(to encoder: any Encoder) throws {
        try settings.encode(to: encoder, name: name, kind: kind)
    }

    func validate() throws {
        let kind = kind.suppliedValue ?? .guildText
        guard !kind.isDirectMessage, !kind.isThread else { throw DiscordChannelRequestError.invalidChannelType }
        try validateChannelName(name)
        try settings.validate(kind: kind, creating: true)
    }
}

/// Changes to a non-thread guild channel, including categories.
public struct DiscordGuildChannelEdit: Encodable, Sendable {
    public var name: String?
    /// A conversion between text and announcement channels, where supported by the guild.
    public var convertTo: DiscordChannelType?
    public var settings: DiscordGuildChannelSettings

    public init(
        name: String? = nil, convertTo: DiscordChannelType? = nil, settings: DiscordGuildChannelSettings = .init()
    ) {
        self.name = name
        self.convertTo = convertTo
        self.settings = settings
    }

    public func encode(to encoder: any Encoder) throws {
        try settings.encode(to: encoder, name: name, kind: convertTo.map(DiscordGuildField.value) ?? .omitted)
    }

    func validate(currentType: DiscordChannelType?) throws {
        if let currentType, currentType.isDirectMessage || currentType.isThread {
            throw DiscordChannelRequestError.invalidChannelType
        }
        if let convertTo {
            let invalidDestination = convertTo.isDirectMessage || convertTo.isThread
                || (convertTo.isGuildChannel && !convertTo.isTextOrAnnouncement)
            let invalidSource = currentType.map { $0.isGuildChannel && !$0.isTextOrAnnouncement } ?? false
            if invalidDestination || invalidSource {
                throw DiscordChannelRequestError.invalidConversion
            }
        }
        try validateChannelName(name)
        try settings.validate(kind: convertTo ?? currentType, creating: false)
    }
}

/// Settings shared by create and modify guild channel requests.
///
/// Fields default to omission. Use explicit null only where Discord permits it for
/// the operation and channel type. Discord validates channel applicability, guild
/// features, effective permissions, and existing state.
public struct DiscordGuildChannelSettings: Sendable {
    public var position: DiscordGuildField<Int> = .omitted
    public var topic: DiscordGuildField<String> = .omitted
    public var isNSFW: DiscordGuildField<Bool> = .omitted
    /// Slowmode interval in seconds.
    public var rateLimitPerUser: DiscordGuildField<Int> = .omitted
    /// Voice or stage bitrate in bits per second.
    public var bitrate: DiscordGuildField<Int> = .omitted
    public var userLimit: DiscordGuildField<Int> = .omitted
    /// A replacement list of overwrites, not a per-target patch.
    public var permissionOverwrites: DiscordGuildField<[DiscordChannelOverwriteEdit]> = .omitted
    /// The parent category. Null removes the existing parent on edit.
    public var parentID: DiscordGuildField<ChannelID> = .omitted
    /// The voice region. Null restores automatic region selection.
    public var rtcRegion: DiscordGuildField<String> = .omitted
    public var videoQualityMode: DiscordGuildField<Int> = .omitted
    /// Default thread auto-archive duration in minutes.
    public var defaultAutoArchiveDuration: DiscordGuildField<Int> = .omitted
    public var flags: DiscordGuildField<DiscordChannelFlags> = .omitted
    public var availableTags: DiscordGuildField<[DiscordForumTagEdit]> = .omitted
    public var defaultReactionEmoji: DiscordGuildField<DiscordDefaultReaction> = .omitted
    /// Slowmode in seconds copied into newly created threads.
    public var defaultThreadRateLimitPerUser: DiscordGuildField<Int> = .omitted
    public var defaultSortOrder: DiscordGuildField<Int> = .omitted
    public var defaultForumLayout: DiscordGuildField<Int> = .omitted

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case name, type, position, topic, bitrate, flags
        case isNSFW = "nsfw"
        case rateLimitPerUser = "rate_limit_per_user"
        case userLimit = "user_limit"
        case permissionOverwrites = "permission_overwrites"
        case parentID = "parent_id"
        case rtcRegion = "rtc_region"
        case videoQualityMode = "video_quality_mode"
        case defaultAutoArchiveDuration = "default_auto_archive_duration"
        case availableTags = "available_tags"
        case defaultReactionEmoji = "default_reaction_emoji"
        case defaultThreadRateLimitPerUser = "default_thread_rate_limit_per_user"
        case defaultSortOrder = "default_sort_order"
        case defaultForumLayout = "default_forum_layout"
    }

    fileprivate func encode(
        to encoder: any Encoder, name: String?, kind: DiscordGuildField<DiscordChannelType>
    ) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(name, forKey: .name)
        try kind.encode(into: &fields, forKey: .type)
        try position.encode(into: &fields, forKey: .position)
        try topic.encode(into: &fields, forKey: .topic)
        try isNSFW.encode(into: &fields, forKey: .isNSFW)
        try rateLimitPerUser.encode(into: &fields, forKey: .rateLimitPerUser)
        try bitrate.encode(into: &fields, forKey: .bitrate)
        try userLimit.encode(into: &fields, forKey: .userLimit)
        try permissionOverwrites.encode(into: &fields, forKey: .permissionOverwrites)
        try parentID.encode(into: &fields, forKey: .parentID)
        try rtcRegion.encode(into: &fields, forKey: .rtcRegion)
        try videoQualityMode.encode(into: &fields, forKey: .videoQualityMode)
        try defaultAutoArchiveDuration.encode(into: &fields, forKey: .defaultAutoArchiveDuration)
        try flags.encode(into: &fields, forKey: .flags)
        try availableTags.encode(into: &fields, forKey: .availableTags)
        try defaultReactionEmoji.encode(into: &fields, forKey: .defaultReactionEmoji)
        try defaultThreadRateLimitPerUser.encode(into: &fields, forKey: .defaultThreadRateLimitPerUser)
        try defaultSortOrder.encode(into: &fields, forKey: .defaultSortOrder)
        try defaultForumLayout.encode(into: &fields, forKey: .defaultForumLayout)
    }

    fileprivate func validate(kind: DiscordChannelType?, creating: Bool) throws {
        if let position = position.suppliedValue, !(0...Int(Int32.max)).contains(position) {
            throw DiscordChannelRequestError.invalidPosition
        }
        let topicLimit = switch kind {
        case .guildText, .guildAnnouncement: 1_024
        case .guildForum, .guildMedia: creating ? 1_024 : 4_096
        default: 4_096
        }
        if let topic = topic.suppliedValue, !topic.unicodeScalars.dropFirst(topicLimit).isEmpty {
            throw DiscordChannelRequestError.invalidTopic
        }
        try validateChannelSlowmode(rateLimitPerUser.suppliedValue)
        try validateChannelSlowmode(defaultThreadRateLimitPerUser.suppliedValue)
        try validateAutoArchiveDuration(defaultAutoArchiveDuration.suppliedValue)
        let bitrateLimit = kind == .guildStageVoice ? 64_000 : Int(Int32.max)
        if let bitrate = bitrate.suppliedValue, !(8_000...bitrateLimit).contains(bitrate) {
            throw DiscordChannelRequestError.invalidBitrate
        }
        let userLimitMaximum: Int
        switch kind {
        case .guildVoice: userLimitMaximum = 99
        case .guildStageVoice: userLimitMaximum = 10_000
        default: userLimitMaximum = Int(Int32.max)
        }
        if let limit = userLimit.suppliedValue, !(0...userLimitMaximum).contains(limit) {
            throw DiscordChannelRequestError.invalidUserLimit
        }
        if kind == .guildCategory, parentID.suppliedValue != nil {
            throw DiscordChannelRequestError.invalidParent
        }
        if let overwrites = permissionOverwrites.suppliedValue, overwrites.count > 100 {
            throw DiscordChannelRequestError.tooManyOverwrites
        }
        if let tags = availableTags.suppliedValue {
            guard tags.count <= 20 else { throw DiscordChannelRequestError.tooManyAvailableTags }
            for tag in tags { try tag.validate() }
        }
        if let reaction = defaultReactionEmoji.suppliedValue { try reaction.validate() }
    }
}

/// A tag to add or update in a replacement `available_tags` list.
public struct DiscordForumTagEdit: Encodable, Sendable {
    /// Omit for a new tag. Keep the existing ID to update that tag on edit.
    public var id: ForumTagID?
    public var name: String
    public var moderated: DiscordGuildField<Bool>
    /// Null clears the tag emoji. A replacement clears the other emoji field.
    public var emoji: DiscordGuildField<DiscordDefaultReaction>

    public init(
        id: ForumTagID? = nil, name: String, moderated: DiscordGuildField<Bool> = .omitted,
        emoji: DiscordGuildField<DiscordDefaultReaction> = .omitted
    ) {
        self.id = id
        self.name = name
        self.moderated = moderated
        self.emoji = emoji
    }

    public init(_ tag: DiscordForumTag) {
        id = tag.id
        name = tag.name
        moderated = .value(tag.moderated)
        if let emojiID = tag.emojiID {
            emoji = .value(.init(emojiID: emojiID))
        } else if let emojiName = tag.emojiName {
            emoji = .value(.init(emojiName: emojiName))
        } else {
            emoji = .null
        }
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, moderated
        case emojiID = "emoji_id"
        case emojiName = "emoji_name"
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(id, forKey: .id)
        try fields.encode(name, forKey: .name)
        try moderated.encode(into: &fields, forKey: .moderated)
        switch emoji {
        case .omitted: break
        case .null, .value:
            try fields.encode(emoji.suppliedValue?.emojiID, forKey: .emojiID)
            try fields.encode(emoji.suppliedValue?.emojiName, forKey: .emojiName)
        }
    }

    fileprivate func validate() throws {
        guard name.unicodeScalars.dropFirst(20).isEmpty else { throw DiscordChannelRequestError.invalidTagName }
        if let reaction = emoji.suppliedValue { try reaction.validate() }
    }
}

extension DiscordDefaultReaction {
    fileprivate func validate() throws {
        let validName = emojiName.map { (1...100).contains($0.unicodeScalars.count) } ?? true
        guard (emojiID != nil) != (emojiName != nil), validName else {
            throw DiscordChannelRequestError.invalidReactionEmoji
        }
    }
}

/// A position change or move for one guild channel.
public struct DiscordGuildChannelPositionEdit: Encodable, Sendable {
    public let id: ChannelID
    public var position: DiscordGuildField<Int>
    /// Null moves the channel out of its parent category.
    public var parentID: DiscordGuildField<ChannelID>
    /// When moving to a category, syncs the channel's overwrites with the new parent.
    public var lockPermissions: DiscordGuildField<Bool>

    public init(
        id: ChannelID, position: DiscordGuildField<Int> = .omitted,
        parentID: DiscordGuildField<ChannelID> = .omitted, lockPermissions: DiscordGuildField<Bool> = .omitted
    ) {
        self.id = id
        self.position = position
        self.parentID = parentID
        self.lockPermissions = lockPermissions
    }

    private enum CodingKeys: String, CodingKey {
        case id, position
        case parentID = "parent_id"
        case lockPermissions = "lock_permissions"
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try position.encode(into: &fields, forKey: .position)
        try parentID.encode(into: &fields, forKey: .parentID)
        try lockPermissions.encode(into: &fields, forKey: .lockPermissions)
    }

    func validate() throws {
        if let position = position.suppliedValue, !(0...Int(Int32.max)).contains(position) {
            throw DiscordChannelRequestError.invalidPosition
        }
        if parentID.suppliedValue == id { throw DiscordChannelRequestError.invalidParent }
    }
}

/// A channel request failed local validation before transport.
public enum DiscordChannelRequestError: Error, Equatable, Sendable {
    case invalidName
    case invalidChannelType
    case invalidConversion
    case invalidPosition
    case invalidParent
    case multipleParentChanges
    case invalidTopic
    case invalidSlowmode
    case invalidAutoArchiveDuration
    case invalidBitrate
    case invalidUserLimit
    case tooManyOverwrites
    case tooManyAvailableTags
    case tooManyAppliedTags
    case invalidTagName
    case invalidReactionEmoji
}

func validateChannelName(_ name: String?) throws {
    if let name, !(1...100).contains(name.unicodeScalars.count) {
        throw DiscordChannelRequestError.invalidName
    }
}

func validateChannelSlowmode(_ seconds: Int?) throws {
    if let seconds, !(0...21_600).contains(seconds) { throw DiscordChannelRequestError.invalidSlowmode }
}

func validateAutoArchiveDuration(_ minutes: Int?) throws {
    if let minutes, ![60, 1_440, 4_320, 10_080].contains(minutes) {
        throw DiscordChannelRequestError.invalidAutoArchiveDuration
    }
}
