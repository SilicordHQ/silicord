extension DiscordRESTClient {
    /// Fetches a channel and its typed details by ID.
    public func channel(_ id: ChannelID) async throws -> DiscordChannel {
        try await decode(DiscordChannel.self, method: .get, from: DiscordRoute(channelPath(id)))
    }

    /// Lists guild channels visible to the bot. Discord does not include threads.
    public func guildChannels(_ guild: GuildID) async throws -> [DiscordChannel] {
        try await decode([DiscordChannel]?.self, method: .get, from: guildRoute(guild, resource: "channels")) ?? []
    }

    /// Creates a non-thread guild channel. Requires Manage Channels.
    ///
    /// When creating overwrites, the bot can only allow or deny permissions it has
    /// in the guild. Setting Manage Roles in an overwrite requires Administrator.
    public func createGuildChannel(
        in guild: GuildID, with create: DiscordGuildChannelCreate, auditLogReason: String? = nil
    ) async throws -> DiscordChannel {
        try create.validate()
        return try await decode(
            DiscordChannel.self, method: .post, from: guildRoute(guild, resource: "channels"),
            body: .json(create), auditLogReason: auditLogReason
        )
    }

    /// Changes a non-thread guild channel. Requires Manage Channels and, when
    /// changing permission overwrites, Manage Roles.
    ///
    /// Supply the current type for type-specific range checks without a REST lookup.
    /// Discord checks permissions, feature requirements, and field applicability.
    public func modifyChannel(
        _ id: ChannelID, with edit: DiscordGuildChannelEdit, currentType: DiscordChannelType? = nil,
        auditLogReason: String? = nil
    ) async throws -> DiscordChannel {
        try edit.validate(currentType: currentType)
        if edit.settings.parentID.suppliedValue == id { throw DiscordChannelRequestError.invalidParent }
        return try await decode(
            DiscordChannel.self, method: .patch, from: DiscordRoute(channelPath(id)),
            body: .json(edit), auditLogReason: auditLogReason
        )
    }

    /// Changes settings on an existing thread through Modify Channel.
    ///
    /// Discord normally requires Manage Threads. Unarchiving an unlocked thread
    /// can use Send Messages in Threads. Other edits require an active thread or
    /// unarchiving it in the same request.
    public func modifyThreadChannel(
        _ id: ChannelID, with edit: DiscordThreadEdit, auditLogReason: String? = nil
    ) async throws -> DiscordChannel {
        try edit.validate()
        return try await decode(
            DiscordChannel.self, method: .patch, from: DiscordRoute(channelPath(id)),
            body: .json(edit), auditLogReason: auditLogReason
        )
    }

    /// Permanently deletes a guild channel or thread, or closes a direct message.
    ///
    /// Deleting a category detaches its child channels instead of deleting them.
    /// Requires Manage Channels in a guild or Manage Threads for a thread.
    /// Discord returns the deleted or closed channel. A transport failure or
    /// cancellation after sending does not prove the deletion did not happen.
    @discardableResult
    public func deleteChannel(_ id: ChannelID, auditLogReason: String? = nil) async throws -> DiscordChannel {
        try await decode(
            DiscordChannel.self, method: .delete, from: DiscordRoute(channelPath(id)), auditLogReason: auditLogReason
        )
    }

    /// Reorders guild channels and optionally moves one to or from a category.
    ///
    /// Discord checks Manage Channels per entry. A move requires access to the
    /// channel and Manage Channels on the channel and destination. Syncing
    /// overwrites additionally requires Manage Roles.
    public func modifyGuildChannelPositions(
        in guild: GuildID, with edits: [DiscordGuildChannelPositionEdit], auditLogReason: String? = nil
    ) async throws {
        var hasParentChange = false
        for edit in edits {
            try edit.validate()
            if case .omitted = edit.parentID { continue }
            guard !hasParentChange else { throw DiscordChannelRequestError.multipleParentChanges }
            hasParentChange = true
        }
        _ = try await send(.patch, to: guildRoute(guild, resource: "channels"), body: .json(edits),
                           auditLogReason: auditLogReason)
    }

    /// Creates or replaces one guild channel permission overwrite.
    ///
    /// Requires Manage Roles. Threads inherit their parent's overwrites.
    /// Discord restricts which permission bits the bot can set or clear.
    public func setChannelPermissionOverwrite(
        _ overwrite: DiscordChannelOverwriteEdit, in channel: ChannelID, auditLogReason: String? = nil
    ) async throws {
        let route = try channelOverwriteRoute(channel, target: overwrite.target)
        _ = try await send(.put, to: route, body: .json(DiscordChannelOverwriteEdit.RouteBody(overwrite: overwrite)),
                           auditLogReason: auditLogReason)
    }

    /// Deletes one guild channel permission overwrite. Requires Manage Roles.
    public func deleteChannelPermissionOverwrite(
        for target: DiscordChannelOverwriteTarget, in channel: ChannelID, auditLogReason: String? = nil
    ) async throws {
        let route = try channelOverwriteRoute(channel, target: target)
        _ = try await send(.delete, to: route, auditLogReason: auditLogReason)
    }

    func channelPath(_ id: ChannelID) -> [DiscordRoute.Segment] {
        [.literal("channels"), .majorParameter(id.description)]
    }

    private func channelOverwriteRoute(_ channel: ChannelID, target: DiscordChannelOverwriteTarget) throws -> DiscordRoute {
        try DiscordRoute(channelPath(channel) + [.literal("permissions"), .parameter(String(target.rawID))])
    }
}
