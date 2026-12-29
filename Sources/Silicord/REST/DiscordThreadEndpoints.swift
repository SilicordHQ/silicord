import Foundation

extension DiscordRESTClient {
    /// Starts a public thread from a guild text message or an announcement
    /// thread from an announcement message. Requires Create Public Threads.
    ///
    /// Discord uses the source message ID as the thread ID. Pass a known
    /// parent type to validate it locally without fetching the channel.
    public func startThread(
        from message: MessageID, in parent: ChannelID, with create: DiscordThreadCreate,
        parentType: DiscordChannelType? = nil, auditLogReason: String? = nil
    ) async throws -> DiscordChannel {
        if let parentType, !parentType.isTextOrAnnouncement { throw DiscordThreadRequestError.invalidParentType }
        try create.validate()
        let route = try DiscordRoute(messagesPath(parent) + [.parameter(message.description), .literal("threads")])
        return try await decode(
            DiscordChannel.self, method: .post, from: route, body: .json(create), auditLogReason: auditLogReason
        )
    }

    /// Starts a thread without a source message. Requires Create Public Threads
    /// for public or announcement threads, or Create Private Threads for private threads.
    ///
    /// The kind is sent explicitly. If the parent type is known, supply it to
    /// reject incompatible types without fetching the channel.
    public func startThread(
        in parent: ChannelID, kind: DiscordStandaloneThreadKind, with create: DiscordThreadCreate,
        parentType: DiscordChannelType? = nil, auditLogReason: String? = nil
    ) async throws -> DiscordChannel {
        if let parentType, parentType != kind.parentType { throw DiscordThreadRequestError.invalidParentType }
        try create.validate()
        let route = try DiscordRoute(channelPath(parent) + [.literal("threads")])
        return try await decode(
            DiscordChannel.self, method: .post, from: route,
            body: .json(ThreadCreationPayload(thread: create, kind: kind)), auditLogReason: auditLogReason
        )
    }

    /// Creates a public thread with its initial plain-text message in a forum or
    /// media channel. Requires Send Messages, not Create Public Threads.
    ///
    /// Pass a known parent type to validate it locally. Discord checks whether
    /// the supplied tags are allowed and whether at least one is required.
    /// This API sends JSON only and cannot upload media or other files.
    public func createForumPost(
        in parent: ChannelID, with create: DiscordForumPostCreate,
        parentType: DiscordChannelType? = nil, auditLogReason: String? = nil
    ) async throws -> DiscordForumPost {
        if let parentType, !parentType.isForumOrMedia { throw DiscordThreadRequestError.invalidParentType }
        try create.validate()
        let route = try DiscordRoute(channelPath(parent) + [.literal("threads")])
        return try await decode(
            DiscordForumPost.self, method: .post, from: route, body: .json(create), auditLogReason: auditLogReason
        )
    }

    /// Lists all active threads in the guild that the bot can access.
    public func activeGuildThreads(in guild: GuildID) async throws -> DiscordActiveThreadList {
        let route = try DiscordRoute(guildPath(guild) + [.literal("threads"), .literal("active")])
        return try await decode(DiscordActiveThreadList.self, method: .get, from: route)
    }

    /// Lists public archives in descending archive timestamp order.
    ///
    /// Requires Read Message History. If more results are available, use the
    /// last thread's `metadata.archiveCursor` as `before`. Limits are 2...100.
    public func publicArchivedThreads(
        in parent: ChannelID, before: DiscordThreadArchiveCursor? = nil, limit: Int? = nil
    ) async throws -> DiscordArchivedThreadPage {
        try await archivedThreads(
            in: parent, path: [.literal("public")], before: before?.timestamp, limit: limit
        )
    }

    /// Lists private archives in descending archive timestamp order.
    ///
    /// Requires Read Message History and Manage Threads. If more results are
    /// available, use the last thread's `metadata.archiveCursor` as `before`.
    /// Limits are 2...100.
    public func privateArchivedThreads(
        in parent: ChannelID, before: DiscordThreadArchiveCursor? = nil, limit: Int? = nil
    ) async throws -> DiscordArchivedThreadPage {
        try await archivedThreads(
            in: parent, path: [.literal("private")], before: before?.timestamp, limit: limit
        )
    }

    /// Lists private archives the bot has joined, in descending thread ID order.
    ///
    /// Requires Read Message History. If more results are available, use the
    /// last thread's ID as `before`. Limits are 2...100.
    public func joinedPrivateArchivedThreads(
        in parent: ChannelID, before: ChannelID? = nil, limit: Int? = nil
    ) async throws -> DiscordArchivedThreadPage {
        let path = channelPath(parent) + [.literal("users"), .literal("@me"), .literal("threads"),
                                          .literal("archived"), .literal("private")]
        return try await decode(
            DiscordArchivedThreadPage.self, method: .get,
            from: DiscordRoute(path, query: archiveQuery(before: before?.description, limit: limit))
        )
    }

    /// Joins a visible, unarchived thread as the bot.
    public func joinThread(_ thread: ChannelID) async throws {
        _ = try await send(.put, to: DiscordRoute(threadMembersPath(thread) + [.literal("@me")]))
    }

    /// Leaves an unarchived thread as the bot.
    public func leaveThread(_ thread: ChannelID) async throws {
        _ = try await send(.delete, to: DiscordRoute(threadMembersPath(thread) + [.literal("@me")]))
    }

    /// Adds another user to an unarchived thread.
    ///
    /// Requires the ability to send messages in the thread. Private-thread
    /// invitation rules apply. An existing membership also succeeds.
    public func addThreadMember(_ user: UserID, to thread: ChannelID) async throws {
        _ = try await send(.put, to: threadMemberRoute(user, in: thread))
    }

    /// Removes another user from an unarchived thread. Requires Manage Threads
    /// or that the bot created the private thread.
    public func removeThreadMember(_ user: UserID, from thread: ChannelID) async throws {
        _ = try await send(.delete, to: threadMemberRoute(user, in: thread))
    }

    /// Fetches a user's thread membership. Discord returns a 404 for a nonmember.
    /// Set `withMember` to request their guild member profile.
    public func threadMember(
        _ user: UserID, in thread: ChannelID, withMember: Bool = false
    ) async throws -> DiscordThreadMember {
        try await decode(
            DiscordThreadMember.self, method: .get, from: threadMemberRoute(user, in: thread, withMember: withMember)
        )
    }

    /// Lists thread memberships. Discord restricts access according to the
    /// application's privileged Guild Members intent, independently of Gateway Identify.
    ///
    /// In Discord v10, `withMember` expands the guild profile and enables
    /// pagination. Limits are 1...100 (default 100). To continue, pass the
    /// highest user ID in the previous page as `after`. Without expansion,
    /// omit both pagination arguments.
    public func threadMembers(
        in thread: ChannelID, withMember: Bool = false, after: UserID? = nil, limit: Int? = nil
    ) async throws -> [DiscordThreadMember] {
        guard withMember || (after == nil && limit == nil) else {
            throw DiscordThreadRequestError.memberPaginationRequiresExpansion
        }
        var query: [URLQueryItem] = withMember ? [URLQueryItem(name: "with_member", value: "true")] : []
        if let after { query.append(URLQueryItem(name: "after", value: after.description)) }
        if let limit {
            guard (1...100).contains(limit) else { throw DiscordThreadRequestError.invalidMemberLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return try await decode(
            [DiscordThreadMember].self, method: .get, from: DiscordRoute(threadMembersPath(thread), query: query)
        )
    }

    private func archivedThreads(
        in parent: ChannelID, path suffix: [DiscordRoute.Segment], before: String?, limit: Int?
    ) async throws -> DiscordArchivedThreadPage {
        let path = channelPath(parent) + [.literal("threads"), .literal("archived")] + suffix
        let route = try DiscordRoute(path, query: archiveQuery(before: before, limit: limit))
        return try await decode(DiscordArchivedThreadPage.self, method: .get, from: route)
    }

    private func archiveQuery(before: String?, limit: Int?) throws -> [URLQueryItem] {
        var query = before.map { [URLQueryItem(name: "before", value: $0)] } ?? []
        if let limit {
            guard (2...100).contains(limit) else { throw DiscordThreadRequestError.invalidArchiveLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        return query
    }

    private func threadMembersPath(_ thread: ChannelID) -> [DiscordRoute.Segment] {
        channelPath(thread) + [.literal("thread-members")]
    }

    private func threadMemberRoute(
        _ user: UserID, in thread: ChannelID, withMember: Bool = false
    ) throws -> DiscordRoute {
        let query = withMember ? [URLQueryItem(name: "with_member", value: "true")] : []
        return try DiscordRoute(threadMembersPath(thread) + [.parameter(user.description)], query: query)
    }
}
