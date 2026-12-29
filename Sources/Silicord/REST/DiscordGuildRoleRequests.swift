/// The settings shared by guild role creation and editing.
///
/// Omit fields to use Discord's defaults on creation or leave them unchanged on edit.
/// If omitted on creation, permissions default to those of @everyone.
public struct DiscordGuildRoleSettings: Encodable, Sendable {
    public var name: DiscordGuildField<String>
    public var permissions: DiscordGuildField<DiscordPermissionBits> = .omitted
    /// The legacy RGB integer. Prefer ``colors`` for new requests.
    public var color: DiscordGuildField<Int> = .omitted
    public var colors: DiscordGuildField<DiscordGuildRoleColors> = .omitted
    public var isHoisted: DiscordGuildField<Bool> = .omitted
    /// The role's image icon, or null to clear it. Requires the Role Icons guild feature.
    public var icon: DiscordGuildField<DiscordGuildImage> = .omitted
    /// The role's standard emoji icon, or null to clear it. Requires the Role Icons guild feature.
    public var unicodeEmoji: DiscordGuildField<String> = .omitted
    public var isMentionable: DiscordGuildField<Bool> = .omitted

    public init(name: DiscordGuildField<String> = .omitted) {
        self.name = name
    }

    private enum CodingKeys: String, CodingKey {
        case name, permissions, color, colors, icon
        case isHoisted = "hoist"
        case unicodeEmoji = "unicode_emoji"
        case isMentionable = "mentionable"
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try name.encode(into: &fields, forKey: .name)
        try permissions.encode(into: &fields, forKey: .permissions)
        try color.encode(into: &fields, forKey: .color)
        try colors.encode(into: &fields, forKey: .colors)
        try isHoisted.encode(into: &fields, forKey: .isHoisted)
        try icon.encode(into: &fields, forKey: .icon)
        try unicodeEmoji.encode(into: &fields, forKey: .unicodeEmoji)
        try isMentionable.encode(into: &fields, forKey: .isMentionable)
    }

    func validate() throws {
        if let name = name.suppliedValue, !(1...100).contains(name.unicodeScalars.count) {
            throw DiscordGuildRoleRequestError.invalidName
        }
        if let emoji = unicodeEmoji.suppliedValue, !emoji.unicodeScalars.dropFirst(100).isEmpty {
            throw DiscordGuildRoleRequestError.invalidUnicodeEmoji
        }
        try DiscordGuildRoleColors.validateRGB(color)
        try colors.suppliedValue?.validate()
    }
}

/// RGB settings for a solid, gradient, or holographic role color.
///
/// Non-null secondary and tertiary colors require the Enhanced Role Colors guild feature.
public struct DiscordGuildRoleColors: Encodable, Sendable {
    public var primary: DiscordGuildField<Int>
    public var secondary: DiscordGuildField<Int>
    /// Discord's holographic palette uses primary 11127295, secondary 16759788, and tertiary 16761760.
    public var tertiary: DiscordGuildField<Int>

    public init(
        primary: DiscordGuildField<Int> = .omitted,
        secondary: DiscordGuildField<Int> = .omitted,
        tertiary: DiscordGuildField<Int> = .omitted
    ) {
        self.primary = primary
        self.secondary = secondary
        self.tertiary = tertiary
    }

    private enum CodingKeys: String, CodingKey {
        case primary = "primary_color"
        case secondary = "secondary_color"
        case tertiary = "tertiary_color"
    }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try primary.encode(into: &fields, forKey: .primary)
        try secondary.encode(into: &fields, forKey: .secondary)
        try tertiary.encode(into: &fields, forKey: .tertiary)
    }

    func validate() throws {
        for field in [primary, secondary, tertiary] { try Self.validateRGB(field) }
        if let tertiary = tertiary.suppliedValue,
           tertiary != 16_761_760 || primary.suppliedValue.map({ $0 != 11_127_295 }) == true
               || secondary.suppliedValue.map({ $0 != 16_759_788 }) == true {
            throw DiscordGuildRoleRequestError.invalidHolographicColors
        }
    }

    static func validateRGB(_ field: DiscordGuildField<Int>) throws {
        if let rgb = field.suppliedValue, !(0...0xFF_FF_FF).contains(rgb) {
            throw DiscordGuildRoleRequestError.invalidColor
        }
    }
}

/// A position change in a guild role reorder request.
public struct DiscordGuildRolePositionEdit: Encodable, Sendable {
    public let id: RoleID
    /// The new sorting position. Discord breaks ties by role ID.
    public let position: DiscordGuildField<Int>

    public init(id: RoleID, position: DiscordGuildField<Int> = .omitted) {
        self.id = id
        self.position = position
    }

    private enum CodingKeys: String, CodingKey { case id, position }

    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(id, forKey: .id)
        try position.encode(into: &fields, forKey: .position)
    }
}

/// Local validation failures for guild role settings.
public enum DiscordGuildRoleRequestError: Error, Equatable, Sendable {
    /// A role name must have 1...100 characters.
    case invalidName
    /// A Unicode icon value cannot exceed 100 characters.
    case invalidUnicodeEmoji
    /// An RGB value must be in 0...0xFFFFFF.
    case invalidColor
    /// Supplied holographic colors must match Discord's fixed palette.
    case invalidHolographicColors
}
