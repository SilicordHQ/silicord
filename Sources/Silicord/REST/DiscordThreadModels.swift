import Foundation

/// An exact ISO 8601 archive timestamp for public and private archive queries.
public struct DiscordThreadArchiveCursor: Decodable, Equatable, Sendable {
    /// Discord's timestamp text, including all fractional digits and the offset.
    public var timestamp: String { value.text }
    /// The point in time for display or comparison, not for cursor serialization.
    public var date: Date { value.value }

    private let value: DiscordTimestamp

    init(_ value: DiscordTimestamp) { self.value = value }

    /// Restores a cursor from saved timestamp text.
    public init?(timestamp: String) {
        guard let value = DiscordTimestamp(timestamp) else { return nil }
        self.init(value)
    }

    public init(from decoder: any Decoder) throws {
        try self.init(DiscordTimestamp(from: decoder))
    }
}

/// The active threads visible to the bot in a guild. This listing is not paginated.
public struct DiscordActiveThreadList: Decodable, Equatable, Sendable {
    /// Visible public and private threads, in descending thread ID order.
    public let threads: [DiscordChannel]
    /// The bot's memberships. Match entries by thread ID, not array position.
    public let members: [DiscordThreadMember]
}

/// One page of archived threads and the bot's memberships in those threads.
public struct DiscordArchivedThreadPage: Decodable, Equatable, Sendable {
    /// Threads in server order. The archive endpoint determines the sort key.
    public let threads: [DiscordChannel]
    /// The bot's memberships. Match entries by thread ID, not array position.
    public let members: [DiscordThreadMember]
    /// Whether additional results might be available.
    public let hasMore: Bool

    private enum CodingKeys: String, CodingKey {
        case threads, members
        case hasMore = "has_more"
    }
}

/// The created forum or media thread and its first message.
public struct DiscordForumPost: Decodable, Equatable, Sendable {
    public let channel: DiscordChannel
    public let message: DiscordMessage

    private enum CodingKeys: String, CodingKey { case message }

    public init(from decoder: any Decoder) throws {
        channel = try DiscordChannel(from: decoder)
        message = try decoder.container(keyedBy: CodingKeys.self).decode(DiscordMessage.self, forKey: .message)
    }
}
