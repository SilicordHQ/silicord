import Foundation

/// A partial update to a guild member. Leave fields omitted to avoid changing them.
///
/// Discord validates the bot's permissions, role hierarchy, and the member's current state.
public struct DiscordGuildMemberEdit: Encodable, Sendable {
    /// The new nickname (up to 32 characters), or null to clear it. Requires Manage Nicknames.
    public var nickname: DiscordGuildField<String> = .omitted
    /// Replaces assigned roles. Pass an empty array to remove all assignable roles. Requires Manage Roles.
    public var roles: DiscordGuildField<[RoleID]> = .omitted
    /// Changes server mute. Requires Mute Members and a member connected to voice.
    public var isMuted: DiscordGuildField<Bool> = .omitted
    /// Changes server deafen. Requires Deafen Members and a member connected to voice.
    public var isDeafened: DiscordGuildField<Bool> = .omitted
    /// Moves a connected member, or disconnects them with null. Requires Move Members and access to connect.
    public var voiceChannelID: DiscordGuildField<ChannelID> = .omitted
    /// Sets a timeout up to 28 days in the future, or removes it with null. Requires Moderate Members.
    public var communicationDisabledUntil: DiscordGuildField<Date> = .omitted
    /// Sets editable member flags. Discord determines which bits and permissions apply.
    public var flags: DiscordGuildField<DiscordGuildMemberFlags> = .omitted

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case nickname = "nick"
        case roles
        case isMuted = "mute"
        case isDeafened = "deaf"
        case voiceChannelID = "channel_id"
        case communicationDisabledUntil = "communication_disabled_until"
        case flags
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try nickname.encode(into: &fields, forKey: .nickname)
        try roles.encode(into: &fields, forKey: .roles)
        try isMuted.encode(into: &fields, forKey: .isMuted)
        try isDeafened.encode(into: &fields, forKey: .isDeafened)
        try voiceChannelID.encode(into: &fields, forKey: .voiceChannelID)
        switch communicationDisabledUntil {
        case .omitted: break
        case .null: try fields.encodeNil(forKey: .communicationDisabledUntil)
        case .value(let date):
            let timestamp = date.formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
            try fields.encode(timestamp, forKey: .communicationDisabledUntil)
        }
        try flags.encode(into: &fields, forKey: .flags)
    }

    func validate(now: Date = .now) throws {
        if let nickname = nickname.suppliedValue, !nickname.unicodeScalars.dropFirst(32).isEmpty {
            throw DiscordGuildMemberRequestError.invalidNickname
        }
        if let roles = roles.suppliedValue, roles.count > 350 || Set(roles).count != roles.count {
            throw DiscordGuildMemberRequestError.invalidRoles
        }
        if let date = communicationDisabledUntil.suppliedValue {
            let interval = date.timeIntervalSince(now)
            guard interval.isFinite, interval <= 28 * 86_400 else {
                throw DiscordGuildMemberRequestError.invalidTimeout
            }
        }
    }
}

/// Local validation failures for guild member requests.
public enum DiscordGuildMemberRequestError: Error, Equatable, Sendable {
    /// Member list and search limits must be in 1...1000.
    case invalidLimit
    /// A search query must have 1...100 characters.
    case invalidQuery
    /// A nickname cannot exceed 32 characters.
    case invalidNickname
    /// A replacement role list must have at most 350 distinct role IDs.
    case invalidRoles
    /// A timeout must be finite and no more than 28 days beyond the local clock.
    case invalidTimeout
}
