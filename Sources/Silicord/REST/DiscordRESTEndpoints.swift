import Foundation

/// Which categories of mentions Discord may parse in a message.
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
        let route = try DiscordRoute(messagesPath(channel) + [.parameter(id.description)])
        return try await decode(DiscordMessage.self, method: .get, from: route)
    }

    /// Deletes one message by ID, accepting Discord's empty success response.
    ///
    /// Deleting another author's message in a guild channel requires Manage Messages.
    /// Non-successful responses, including Unknown Message, throw ``DiscordAPIError``.
    public func deleteMessage(_ id: MessageID, in channel: ChannelID) async throws {
        let route = try DiscordRoute(messagesPath(channel) + [.parameter(id.description)])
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

        let route = try DiscordRoute(messagesPath(channel))
        let payload = CreateMessagePayload(
            content: content,
            allowedMentions: DiscordMentionPolicy(allowedMentions)
        )
        return try await decode(DiscordMessage.self, method: .post, from: route, body: .json(payload))
    }

    /// Lists one page of messages, newest first. Discord defaults to 50 messages.
    ///
    /// For older history, pass the last message's ID as a `.before` cursor on
    /// the next call. For newer messages, use the first ID as an `.after` cursor.
    public func messages(
        in channel: ChannelID, cursor: DiscordMessageCursor? = nil, limit: Int? = nil
    ) async throws -> [DiscordMessage] {
        var query = cursor.map { [$0.queryItem] } ?? []
        if let limit {
            guard (1...100).contains(limit) else { throw DiscordMessageRequestError.invalidMessageLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        let route = try DiscordRoute(messagesPath(channel), query: query)
        return try await decode([DiscordMessage].self, method: .get, from: route)
    }

    /// Edits a message's text, mention policy, or retained attachments.
    ///
    /// Discord determines whether the bot can edit the message and whether the
    /// resulting message is valid. New file uploads are not supported here.
    public func editMessage(
        _ id: MessageID, in channel: ChannelID, with edit: DiscordMessageEdit
    ) async throws -> DiscordMessage {
        if case .value(let content) = edit.content, !content.unicodeScalars.dropFirst(2_000).isEmpty {
            throw DiscordMessageContentError.tooLong
        }

        let route = try DiscordRoute(messagesPath(channel) + [.parameter(id.description)])
        return try await decode(DiscordMessage.self, method: .patch, from: route, body: .json(edit))
    }

    /// Deletes 2...100 distinct messages in a guild channel.
    ///
    /// IDs older than two weeks by the local clock are rejected before sending.
    /// Discord enforces its own cutoff and the Manage Messages permission.
    public func bulkDeleteMessages(
        _ ids: [MessageID], in channel: ChannelID, auditLogReason: String? = nil
    ) async throws {
        let payload = try BulkDeleteMessagesPayload(ids, now: limiter.clock.wallNow())
        let route = try DiscordRoute(messagesPath(channel) + [.literal("bulk-delete")])
        _ = try await send(.post, to: route, body: .json(payload), auditLogReason: auditLogReason)
    }

    /// Pins a message. Discord enforces the Pin Messages permission.
    public func pinMessage(_ id: MessageID, in channel: ChannelID, auditLogReason: String? = nil) async throws {
        let route = try DiscordRoute(pinsPath(channel) + [.parameter(id.description)])
        _ = try await send(.put, to: route, auditLogReason: auditLogReason)
    }

    /// Unpins a message. Discord enforces the Pin Messages permission.
    public func unpinMessage(_ id: MessageID, in channel: ChannelID, auditLogReason: String? = nil) async throws {
        let route = try DiscordRoute(pinsPath(channel) + [.parameter(id.description)])
        _ = try await send(.delete, to: route, auditLogReason: auditLogReason)
    }

    /// Lists a page of pins using Discord's current channel pins endpoint.
    ///
    /// Pass the page's next cursor as `before` to fetch the next page.
    /// Discord defaults to 50 pins.
    public func pinnedMessages(
        in channel: ChannelID, before: DiscordPinCursor? = nil, limit: Int? = nil
    ) async throws -> DiscordPinnedMessagePage {
        var query = before.map { [URLQueryItem(name: "before", value: $0.timestamp)] } ?? []
        if let limit {
            guard (1...50).contains(limit) else { throw DiscordMessageRequestError.invalidPinLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        let route = try DiscordRoute(pinsPath(channel), query: query)
        return try await decode(DiscordPinnedMessagePage.self, method: .get, from: route)
    }

    private func pinsPath(_ id: ChannelID) -> [DiscordRoute.Segment] {
        messagesPath(id) + [.literal("pins")]
    }

    private func messagesPath(_ id: ChannelID) -> [DiscordRoute.Segment] {
        channelPath(id) + [.literal("messages")]
    }

    private func channelPath(_ id: ChannelID) -> [DiscordRoute.Segment] {
        [.literal("channels"), .majorParameter(id.description)]
    }
}

private struct CreateMessagePayload: Encodable {
    let content: String
    let allowedMentions: DiscordMentionPolicy

    enum CodingKeys: String, CodingKey {
        case content
        case allowedMentions = "allowed_mentions"
    }
}
