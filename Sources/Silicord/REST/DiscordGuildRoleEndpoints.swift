extension DiscordRESTClient {
    /// Lists the guild's roles, including @everyone.
    public func guildRoles(_ guild: GuildID) async throws -> [DiscordRole] {
        try await decode([DiscordRole].self, method: .get, from: guildRoute(guild, resource: "roles"))
    }

    /// Fetches one role in the guild.
    public func guildRole(_ role: RoleID, in guild: GuildID) async throws -> DiscordRole {
        try await decode(DiscordRole.self, method: .get, from: guildRoleRoute(guild, role))
    }

    /// Creates a new role. Requires Manage Roles; a bot can only grant permissions it has.
    public func createGuildRole(
        in guild: GuildID, with settings: DiscordGuildRoleSettings = .init(), auditLogReason: String? = nil
    ) async throws -> DiscordRole {
        try settings.validate()
        return try await decode(
            DiscordRole.self, method: .post, from: guildRoute(guild, resource: "roles"),
            body: .json(settings), auditLogReason: auditLogReason
        )
    }

    /// Edits a role, which can change permissions for all members who hold it.
    ///
    /// Requires Manage Roles. Discord checks hierarchy, managed roles, and which permissions the bot can grant.
    public func modifyGuildRole(
        _ role: RoleID, in guild: GuildID, with settings: DiscordGuildRoleSettings, auditLogReason: String? = nil
    ) async throws -> DiscordRole {
        try settings.validate()
        return try await decode(
            DiscordRole.self, method: .patch, from: guildRoleRoute(guild, role),
            body: .json(settings), auditLogReason: auditLogReason
        )
    }

    /// Reorders roles below the bot's highest role and returns the guild's roles.
    /// Requires Manage Roles. This does not wait for the corresponding Gateway events.
    public func modifyGuildRolePositions(
        in guild: GuildID, with edits: [DiscordGuildRolePositionEdit], auditLogReason: String? = nil
    ) async throws -> [DiscordRole] {
        try await decode(
            [DiscordRole].self, method: .patch, from: guildRoute(guild, resource: "roles"),
            body: .json(edits), auditLogReason: auditLogReason
        )
    }

    /// Permanently deletes a role and removes its assignments. Requires Manage Roles and authority over the role.
    public func deleteGuildRole(
        _ role: RoleID, in guild: GuildID, auditLogReason: String? = nil
    ) async throws {
        _ = try await send(.delete, to: guildRoleRoute(guild, role), auditLogReason: auditLogReason)
    }

    private func guildRoleRoute(_ guild: GuildID, _ role: RoleID) throws -> DiscordRoute {
        try DiscordRoute(guildPath(guild) + [.literal("roles"), .parameter(role.description)])
    }
}
