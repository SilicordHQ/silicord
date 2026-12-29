/// The role or member whose permissions are overridden in a channel.
public enum DiscordChannelOverwriteTarget: Equatable, Sendable {
    case role(RoleID)
    case member(UserID)
    /// A future overwrite type and its original snowflake value.
    case unknown(type: Int, id: UInt64)

    /// Discord's numeric overwrite type.
    public var type: Int {
        switch self {
        case .role: 0
        case .member: 1
        case .unknown(let type, _): type
        }
    }

    /// The unsigned value of the target snowflake.
    public var rawID: UInt64 {
        switch self {
        case .role(let id): id.rawValue
        case .member(let id): id.rawValue
        case .unknown(_, let id): id
        }
    }

    fileprivate init(type: Int, id: UInt64) {
        switch type {
        case 0: self = .role(.init(rawValue: id))
        case 1: self = .member(.init(rawValue: id))
        default: self = .unknown(type: type, id: id)
        }
    }
}

/// An explicit permission overwrite returned by Discord.
public struct DiscordChannelPermissionOverwrite: Decodable, Equatable, Sendable {
    public let target: DiscordChannelOverwriteTarget
    public let allow: DiscordPermissionBits
    public let deny: DiscordPermissionBits

    private enum CodingKeys: String, CodingKey { case id, type, allow, deny }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        let id = try fields.decode(MentionableID.self, forKey: .id)
        target = .init(type: try fields.decode(Int.self, forKey: .type), id: id.rawValue)
        allow = try fields.decode(DiscordPermissionBits.self, forKey: .allow)
        deny = try fields.decode(DiscordPermissionBits.self, forKey: .deny)
    }
}

/// A permission overwrite to set or include in a guild channel request.
///
/// Discord treats omitted or null permission bitsets as zero, not as an instruction
/// to keep existing bits. Supply both bitsets when replacing an existing overwrite.
public struct DiscordChannelOverwriteEdit: Encodable, Sendable {
    public var target: DiscordChannelOverwriteTarget
    public var allow: DiscordGuildField<DiscordPermissionBits>
    public var deny: DiscordGuildField<DiscordPermissionBits>

    public init(
        target: DiscordChannelOverwriteTarget,
        allow: DiscordGuildField<DiscordPermissionBits> = .omitted,
        deny: DiscordGuildField<DiscordPermissionBits> = .omitted
    ) {
        self.target = target
        self.allow = allow
        self.deny = deny
    }

    /// Copies both bitsets from an existing overwrite.
    public init(_ overwrite: DiscordChannelPermissionOverwrite) {
        self.init(target: overwrite.target, allow: .value(overwrite.allow), deny: .value(overwrite.deny))
    }

    private enum CodingKeys: String, CodingKey { case id, type, allow, deny }

    public func encode(to encoder: any Encoder) throws {
        try encode(to: encoder, includesID: true)
    }

    private func encode(to encoder: any Encoder, includesID: Bool) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        if includesID { try fields.encode(String(target.rawID), forKey: .id) }
        try fields.encode(target.type, forKey: .type)
        try allow.encode(into: &fields, forKey: .allow)
        try deny.encode(into: &fields, forKey: .deny)
    }

    struct RouteBody: Encodable {
        let overwrite: DiscordChannelOverwriteEdit

        func encode(to encoder: any Encoder) throws {
            try overwrite.encode(to: encoder, includesID: false)
        }
    }
}
