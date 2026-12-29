import Foundation

/// Data reported for a one-to-one or group direct-message channel.
public struct DiscordDirectMessageChannel: Decodable, Equatable, Sendable {
    public let recipients: [DiscordUser]?
    public let lastMessageID: MessageID?
    public var lastPinTimestamp: Date? { lastPin?.value }
    /// The group icon hash, when set.
    public let icon: String?
    /// The group owner, when reported.
    public let ownerID: UserID?
    /// The application that created the group, when reported.
    public let applicationID: ApplicationID?
    /// Whether the group is managed by an application, when reported.
    public let isManaged: Bool?

    private let lastPin: DiscordTimestamp?

    private enum CodingKeys: String, CodingKey {
        case recipients, icon
        case lastMessageID = "last_message_id"
        case lastPin = "last_pin_timestamp"
        case ownerID = "owner_id"
        case applicationID = "application_id"
        case isManaged = "managed"
    }

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        recipients = try fields.decodeIfPresent([Recipient].self, forKey: .recipients)?.map(\.user)
        lastMessageID = try fields.decodeIfPresent(MessageID.self, forKey: .lastMessageID)
        lastPin = try fields.decodeIfPresent(DiscordTimestamp.self, forKey: .lastPin)
        icon = try fields.decodeIfPresent(String.self, forKey: .icon)
        ownerID = try fields.decodeIfPresent(UserID.self, forKey: .ownerID)
        applicationID = try fields.decodeIfPresent(ApplicationID.self, forKey: .applicationID)
        isManaged = try fields.decodeIfPresent(Bool.self, forKey: .isManaged)
    }

    private struct Recipient: Decodable {
        let user: DiscordUser

        init(from decoder: any Decoder) throws {
            user = try DiscordUser(from: decoder, allowOmittedNullableFields: true)
        }
    }
}

/// Data reported for announcement, public, and private threads.
public struct DiscordThreadChannel: Decodable, Equatable, Sendable {
    /// The channel in which the thread was created.
    public let parentID: ChannelID?
    public let ownerID: UserID?
    public let lastMessageID: MessageID?
    public var lastPinTimestamp: Date? { lastPin?.value }
    public let rateLimitPerUser: Int?
    public let metadata: DiscordThreadMetadata?
    /// The number of messages, excluding deleted messages and the initial message.
    public let messageCount: Int?
    /// The approximate member count. Discord stops counting at 50.
    public let memberCount: Int?
    /// The lifetime message count, including deleted messages.
    public let totalMessagesSent: Int?
    public let appliedTags: [ForumTagID]?
    /// Membership for the current user, when provided by Discord.
    public let member: DiscordThreadMember?
    public let permissions: DiscordPermissionBits?
    public let appPermissions: DiscordPermissionBits?

    private let lastPin: DiscordTimestamp?

    private enum CodingKeys: String, CodingKey {
        case member, permissions
        case parentID = "parent_id"
        case ownerID = "owner_id"
        case lastMessageID = "last_message_id"
        case lastPin = "last_pin_timestamp"
        case rateLimitPerUser = "rate_limit_per_user"
        case metadata = "thread_metadata"
        case messageCount = "message_count"
        case memberCount = "member_count"
        case totalMessagesSent = "total_message_sent"
        case appliedTags = "applied_tags"
        case appPermissions = "app_permissions"
    }
}

/// Archive and invitation settings reported in a thread payload.
public struct DiscordThreadMetadata: Decodable, Equatable, Sendable {
    public let archived: Bool?
    /// Inactivity timeout in minutes.
    public let autoArchiveDuration: Int?
    public var archiveTimestamp: Date? { archiveTime?.value }
    public let locked: Bool?
    /// Whether non-moderators can invite other users to a private thread.
    public let invitable: Bool?
    public var creationTimestamp: Date? { creationTime?.value }

    private let archiveTime: DiscordTimestamp?
    private let creationTime: DiscordTimestamp?

    private enum CodingKeys: String, CodingKey {
        case archived, locked, invitable
        case autoArchiveDuration = "auto_archive_duration"
        case archiveTime = "archive_timestamp"
        case creationTime = "create_timestamp"
    }
}

/// The thread membership included in a channel response.
public struct DiscordThreadMember: Decodable, Equatable, Sendable {
    public let threadID: ChannelID?
    public let userID: UserID?
    public var joinTimestamp: Date { joinTime.value }
    public let flags: UInt64

    private let joinTime: DiscordTimestamp

    private enum CodingKeys: String, CodingKey {
        case threadID = "id"
        case userID = "user_id"
        case joinTime = "join_timestamp"
        case flags
    }
}
