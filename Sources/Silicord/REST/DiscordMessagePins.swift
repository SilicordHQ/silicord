import Foundation

/// An ISO 8601 pin timestamp used to request the next page of channel pins.
public struct DiscordPinCursor: Decodable, Equatable, Sendable {
    /// The exact timestamp text, including any fractional seconds and UTC offset.
    public let timestamp: String
    /// The represented point in time.
    public let date: Date

    private init(_ timestamp: DiscordTimestamp) {
        self.timestamp = timestamp.text
        self.date = timestamp.value
    }

    /// Restores a cursor from a previously saved ISO 8601 timestamp.
    public init?(timestamp: String) {
        guard let timestamp = DiscordTimestamp(timestamp) else { return nil }
        self.init(timestamp)
    }

    /// Decodes Discord's ISO 8601 timestamp string.
    public init(from decoder: any Decoder) throws {
        try self.init(DiscordTimestamp(from: decoder))
    }
}

/// A pinned message and its pin timestamp.
public struct DiscordMessagePin: Decodable, Equatable, Sendable {
    /// The timestamp to use as a cursor, not the message's creation time.
    public let pinnedAt: DiscordPinCursor
    /// The pinned message.
    public let message: DiscordMessage

    private enum CodingKeys: String, CodingKey {
        case pinnedAt = "pinned_at"
        case message
    }
}

/// One page of pins returned by Discord's channel pins endpoint.
public struct DiscordPinnedMessagePage: Decodable, Equatable, Sendable {
    /// The pins, in the order returned by Discord.
    public let items: [DiscordMessagePin]
    /// Whether Discord reports that more pins are available.
    public let hasMore: Bool

    /// The cursor for the next page, if Discord reports more pins and supplied a last item.
    public var nextCursor: DiscordPinCursor? {
        hasMore ? items.last?.pinnedAt : nil
    }

    private enum CodingKeys: String, CodingKey {
        case items
        case hasMore = "has_more"
    }
}
