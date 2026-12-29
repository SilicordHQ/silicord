/// A guild member profile that may omit the embedded user, roles, or other fields.
public typealias DiscordPartialGuildMember = DiscordGatewayMember

/// A member with a user and role IDs, as returned by guild member REST endpoints and member add dispatches.
public struct DiscordGuildMember: Decodable, Equatable, Sendable {
    /// The account this member represents.
    public let user: DiscordUser
    /// The assigned role IDs, excluding the implicit @everyone role.
    public let roles: [RoleID]
    /// The supplied guild profile, including nickname, avatar, and membership state.
    public let profile: DiscordPartialGuildMember

    public init(from decoder: any Decoder) throws {
        let profile = try DiscordPartialGuildMember(from: decoder)
        guard let user = profile.user, let roles = profile.roles else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath, debugDescription: "Expected a guild member with a user and roles."
            ))
        }
        self.profile = profile
        self.user = user
        self.roles = roles
    }
}

/// Guild member flag bits. Unknown bits are preserved.
public struct DiscordGuildMemberFlags: OptionSet, Codable, Sendable {
    public let rawValue: UInt64

    public init(rawValue: UInt64) { self.rawValue = rawValue }

    public static let didRejoin = Self(rawValue: 1 << 0)
    public static let completedOnboarding = Self(rawValue: 1 << 1)
    /// Exempts a member from guild verification requirements. Currently the only editable flag.
    public static let bypassesVerification = Self(rawValue: 1 << 2)
    public static let startedOnboarding = Self(rawValue: 1 << 3)
    public static let isGuest = Self(rawValue: 1 << 4)
    public static let startedHomeActions = Self(rawValue: 1 << 5)
    public static let completedHomeActions = Self(rawValue: 1 << 6)
    public static let automodQuarantinedUsername = Self(rawValue: 1 << 7)
    public static let dmSettingsUpsellAcknowledged = Self(rawValue: 1 << 9)
    public static let automodQuarantinedGuildTag = Self(rawValue: 1 << 10)

    public init(from decoder: any Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(UInt64.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(rawValue)
    }
}
