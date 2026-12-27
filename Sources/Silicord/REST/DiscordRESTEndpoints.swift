/// Which categories of mentions Discord may parse in a new message.
public enum DiscordMentionType: String, Hashable, Sendable, Encodable {
    /// Allow user mentions.
    case users
    /// Allow role mentions.
    case roles
    /// Allow `@everyone` and `@here` mentions.
    case everyone
}

/// A plain-text message failed local validation.
public enum DiscordMessageContentError: Error, Equatable, Sendable {
    /// Plain-text messages must contain content.
    case empty
    /// Plain-text messages may contain at most 2,000 Unicode scalars.
    case tooLong
}

extension DiscordRESTClient {
    /// Fetches the user authenticated by this client's bot token.
    public func currentUser() async throws -> DiscordUser {
        let route = try DiscordRoute([.literal("users"), .literal("@me")])
        return try await decode(DiscordUser.self, method: .get, from: route)
    }

    /// Fetches a channel by ID.
    public func channel(_ id: ChannelID) async throws -> DiscordChannel {
        let route = try DiscordRoute(channelPath(id))
        return try await decode(DiscordChannel.self, method: .get, from: route)
    }

    /// Fetches one message from the given channel.
    public func message(_ id: MessageID, in channel: ChannelID) async throws -> DiscordMessage {
        let route = try DiscordRoute(channelPath(channel) + [.literal("messages"), .parameter(id.description)])
        return try await decode(DiscordMessage.self, method: .get, from: route)
    }

    /// Deletes one message by ID, accepting Discord's empty success response.
    ///
    /// Deleting another author's message in a guild channel requires Manage Messages.
    /// Non-successful responses, including Unknown Message, throw ``DiscordAPIError``.
    public func deleteMessage(_ id: MessageID, in channel: ChannelID) async throws {
        let route = try DiscordRoute(channelPath(channel) + [.literal("messages"), .parameter(id.description)])
        _ = try await send(.delete, to: route)
    }

    /// Creates a plain-text message without altering the supplied content.
    ///
    /// By default Discord is told not to parse any mention categories. Opt in only
    /// to categories you want Discord to parse. Discord still applies permissions.
    public func createMessage(
        _ content: String, in channel: ChannelID, allowedMentions: Set<DiscordMentionType> = []
    ) async throws -> DiscordMessage {
        guard !content.isEmpty else { throw DiscordMessageContentError.empty }
        guard content.unicodeScalars.dropFirst(2_000).isEmpty else { throw DiscordMessageContentError.tooLong }

        let route = try DiscordRoute(channelPath(channel) + [.literal("messages")])
        let payload = CreateMessagePayload(
            content: content,
            allowedMentions: .init(parse: allowedMentions.sorted { $0.rawValue < $1.rawValue })
        )
        return try await decode(DiscordMessage.self, method: .post, from: route, body: .json(payload))
    }

    private func channelPath(_ id: ChannelID) -> [DiscordRoute.Segment] {
        [.literal("channels"), .majorParameter(id.description)]
    }
}

private struct CreateMessagePayload: Encodable {
    struct Mentions: Encodable {
        let parse: [DiscordMentionType]
    }

    let content: String
    let allowedMentions: Mentions

    enum CodingKeys: String, CodingKey {
        case content
        case allowedMentions = "allowed_mentions"
    }
}
