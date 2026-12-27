import Foundation

extension DiscordRESTClient {
    /// Adds the current bot's reaction to a message.
    ///
    /// Discord requires Read Message History, and Add Reactions if the emoji is not already present.
    public func createReaction(_ emoji: DiscordReactionEmoji, to message: MessageID, in channel: ChannelID) async throws {
        let route = try reactionRoute(message, in: channel, emoji: emoji, user: .literal("@me"))
        _ = try await send(.put, to: route)
    }

    /// Removes the current bot's reaction from a message.
    public func deleteOwnReaction(
        _ emoji: DiscordReactionEmoji, from message: MessageID, in channel: ChannelID
    ) async throws {
        let route = try reactionRoute(message, in: channel, emoji: emoji, user: .literal("@me"))
        _ = try await send(.delete, to: route)
    }

    /// Removes the specified user's reaction. Discord enforces Manage Messages.
    public func deleteUserReaction(
        _ emoji: DiscordReactionEmoji, by user: UserID, from message: MessageID, in channel: ChannelID
    ) async throws {
        let route = try reactionRoute(message, in: channel, emoji: emoji, user: .parameter(user.description))
        _ = try await send(.delete, to: route)
    }

    /// Lists one page of users who reacted with the given emoji and reaction type.
    ///
    /// Pass the last user's ID as `after` to fetch the next page.
    /// Discord defaults to 25 users who reacted normally.
    public func reactionUsers(
        for emoji: DiscordReactionEmoji, on message: MessageID, in channel: ChannelID,
        type: DiscordReactionType? = nil, after: UserID? = nil, limit: Int? = nil
    ) async throws -> [DiscordUser] {
        var query: [URLQueryItem] = []
        if let type { query.append(URLQueryItem(name: "type", value: String(type.rawValue))) }
        if let after { query.append(URLQueryItem(name: "after", value: after.description)) }
        if let limit {
            guard (1...100).contains(limit) else { throw DiscordEmojiRequestError.invalidReactionLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        let route = try reactionRoute(message, in: channel, emoji: emoji, query: query)
        return try await decode([DiscordUser].self, method: .get, from: route)
    }

    /// Removes every reaction from the message. Discord enforces Manage Messages.
    public func deleteAllReactions(from message: MessageID, in channel: ChannelID) async throws {
        let route = try reactionRoute(message, in: channel)
        _ = try await send(.delete, to: route)
    }

    /// Removes every reaction for the given emoji. Discord enforces Manage Messages.
    public func deleteAllReactions(
        for emoji: DiscordReactionEmoji, from message: MessageID, in channel: ChannelID
    ) async throws {
        let route = try reactionRoute(message, in: channel, emoji: emoji)
        _ = try await send(.delete, to: route)
    }

    private func reactionRoute(
        _ message: MessageID, in channel: ChannelID, emoji: DiscordReactionEmoji? = nil,
        user: DiscordRoute.Segment? = nil, query: [URLQueryItem] = []
    ) throws -> DiscordRoute {
        var path = messagesPath(channel) + [.parameter(message.description), .literal("reactions")]
        if let emoji { try path.append(emoji.pathComponent()) }
        if let user { path.append(user) }
        return try DiscordRoute(path, query: query, allowingEmojiFormatScalars: emoji != nil)
    }
}
