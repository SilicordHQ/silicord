import Foundation

/// A change to an optional, nullable guild resource setting.
public enum DiscordGuildField<Value: Sendable>: Sendable {
    /// Leave the setting unchanged.
    case omitted
    /// Send explicit JSON null, applying Discord's behavior for that setting.
    case null
    /// Send a replacement value.
    case value(Value)

    func encode<Key: CodingKey>(into fields: inout KeyedEncodingContainer<Key>, forKey key: Key) throws
    where Value: Encodable {
        switch self {
        case .omitted: break
        case .null: try fields.encodeNil(forKey: key)
        case .value(let value): try fields.encode(value, forKey: key)
        }
    }

    var suppliedValue: Value? {
        if case .value(let value) = self { return value }
        return nil
    }
}

/// Image bytes for a guild icon, splash, banner, or role icon.
public struct DiscordGuildImage: Encodable, Sendable {
    public enum Format: String, Sendable {
        case jpeg = "image/jpeg"
        case png = "image/png"
        case gif = "image/gif"
    }

    public let format: Format
    private let data: Data

    /// Declares the image's media type without inspecting or transcoding the bytes.
    public init(_ data: Data, format: Format) throws {
        guard !data.isEmpty else { throw DiscordGuildRequestError.emptyImage }
        self.format = format
        self.data = data
    }

    /// Encodes Discord's base64 image data URI.
    public func encode(to encoder: any Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode("data:\(format.rawValue);base64,\(data.base64EncodedString())")
    }
}

/// A partial update of the settings supported by Modify Guild.
///
/// Nil omits non-nullable settings. Use ``DiscordGuildField`` to omit, send null,
/// or replace a nullable setting. Discord checks permissions and feature requirements.
public struct DiscordGuildEdit: Encodable, Sendable {
    public var name: String?
    public var verificationLevel: DiscordGuildField<DiscordGuildVerificationLevel> = .omitted
    public var defaultMessageNotifications: DiscordGuildField<DiscordGuildNotificationLevel> = .omitted
    public var explicitContentFilter: DiscordGuildField<DiscordGuildContentFilter> = .omitted
    public var afkChannelID: DiscordGuildField<ChannelID> = .omitted
    /// The AFK timeout in seconds: 60, 300, 900, 1800, or 3600.
    public var afkTimeout: Int?
    /// A 1024×1024 PNG, JPEG, or GIF. Animation requires the animated icon feature.
    public var icon: DiscordGuildField<DiscordGuildImage> = .omitted
    /// A 16:9 PNG or JPEG for a guild with the invite splash feature.
    public var splash: DiscordGuildField<DiscordGuildImage> = .omitted
    /// A 16:9 PNG or JPEG for a discoverable guild.
    public var discoverySplash: DiscordGuildField<DiscordGuildImage> = .omitted
    /// A 16:9 PNG or JPEG, or a GIF for a guild with the animated banner feature.
    public var banner: DiscordGuildField<DiscordGuildImage> = .omitted
    public var systemChannelID: DiscordGuildField<ChannelID> = .omitted
    public var systemChannelFlags: DiscordGuildSystemChannelFlags?
    public var rulesChannelID: DiscordGuildField<ChannelID> = .omitted
    public var publicUpdatesChannelID: DiscordGuildField<ChannelID> = .omitted
    public var safetyAlertsChannelID: DiscordGuildField<ChannelID> = .omitted
    public var preferredLocale: DiscordGuildField<String> = .omitted
    /// The feature list to send. Discord determines which features may change.
    public var features: [DiscordGuildFeature]?
    public var description: DiscordGuildField<String> = .omitted
    public var premiumProgressBarEnabled: Bool?

    /// Creates an edit that only changes the supplied name, if any.
    public init(name: String? = nil) { self.name = name }

    private enum CodingKeys: String, CodingKey {
        case name, icon, splash, banner, features, description
        case verificationLevel = "verification_level"
        case defaultMessageNotifications = "default_message_notifications"
        case explicitContentFilter = "explicit_content_filter"
        case afkChannelID = "afk_channel_id"
        case afkTimeout = "afk_timeout"
        case discoverySplash = "discovery_splash"
        case systemChannelID = "system_channel_id"
        case systemChannelFlags = "system_channel_flags"
        case rulesChannelID = "rules_channel_id"
        case publicUpdatesChannelID = "public_updates_channel_id"
        case safetyAlertsChannelID = "safety_alerts_channel_id"
        case preferredLocale = "preferred_locale"
        case premiumProgressBarEnabled = "premium_progress_bar_enabled"
    }

    /// Encodes only supplied settings, with explicit nulls where requested.
    public func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(name, forKey: .name)
        try verificationLevel.encode(into: &fields, forKey: .verificationLevel)
        try defaultMessageNotifications.encode(into: &fields, forKey: .defaultMessageNotifications)
        try explicitContentFilter.encode(into: &fields, forKey: .explicitContentFilter)
        try afkChannelID.encode(into: &fields, forKey: .afkChannelID)
        try fields.encodeIfPresent(afkTimeout, forKey: .afkTimeout)
        try icon.encode(into: &fields, forKey: .icon)
        try splash.encode(into: &fields, forKey: .splash)
        try discoverySplash.encode(into: &fields, forKey: .discoverySplash)
        try banner.encode(into: &fields, forKey: .banner)
        try systemChannelID.encode(into: &fields, forKey: .systemChannelID)
        try fields.encodeIfPresent(systemChannelFlags, forKey: .systemChannelFlags)
        try rulesChannelID.encode(into: &fields, forKey: .rulesChannelID)
        try publicUpdatesChannelID.encode(into: &fields, forKey: .publicUpdatesChannelID)
        try safetyAlertsChannelID.encode(into: &fields, forKey: .safetyAlertsChannelID)
        try preferredLocale.encode(into: &fields, forKey: .preferredLocale)
        try fields.encodeIfPresent(features, forKey: .features)
        try description.encode(into: &fields, forKey: .description)
        try fields.encodeIfPresent(premiumProgressBarEnabled, forKey: .premiumProgressBarEnabled)
    }

    func validate() throws {
        if let name, !(2...100).contains(name.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count) {
            throw DiscordGuildRequestError.invalidName
        }
        if case .value(let description) = description, !description.unicodeScalars.dropFirst(300).isEmpty {
            throw DiscordGuildRequestError.invalidDescription
        }
        if let afkTimeout, ![60, 300, 900, 1_800, 3_600].contains(afkTimeout) {
            throw DiscordGuildRequestError.invalidAFKTimeout
        }
        for field in [splash, discoverySplash] {
            if case .value(let image) = field, image.format == .gif {
                throw DiscordGuildRequestError.invalidSplashFormat
            }
        }
    }
}

/// Local validation failures for guild requests.
public enum DiscordGuildRequestError: Error, Equatable, Sendable {
    /// A guild page limit must be in 1...200.
    case invalidLimit
    /// A large-bot listing shard cannot be negative.
    case invalidShard
    /// A guild name must have 2...100 characters excluding surrounding whitespace.
    case invalidName
    /// A guild description must have at most 300 characters.
    case invalidDescription
    /// The timeout must be one of Discord's supported values.
    case invalidAFKTimeout
    /// An image upload cannot be empty.
    case emptyImage
    /// Guild splashes accept PNG or JPEG, not GIF.
    case invalidSplashFormat
}
