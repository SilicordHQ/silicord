import Foundation

extension DiscordRESTClient {
    /// Fetches one guild member. To fetch the bot's own membership, pass its user ID.
    public func guildMember(_ user: UserID, in guild: GuildID) async throws -> DiscordGuildMember {
        try await decode(DiscordGuildMember.self, method: .get, from: DiscordRoute(guildMemberPath(guild, user)))
    }

    /// Lists one page of members. Pass the highest user ID in the last page as `after`.
    ///
    /// Discord defaults to a limit of 1 and a cursor of 0. A limit must be in 1...1000.
    /// The application must have access to the privileged Guild Members intent,
    /// regardless of the intents passed when identifying a Gateway connection.
    public func guildMembers(
        in guild: GuildID, after: UserID? = nil, limit: Int? = nil
    ) async throws -> [DiscordGuildMember] {
        var query = try memberLimitQuery(limit)
        if let after { query.append(URLQueryItem(name: "after", value: after.description)) }
        return try await decode(
            [DiscordGuildMember].self, method: .get, from: guildRoute(guild, resource: "members", query: query)
        )
    }

    /// Finds members whose username or nickname starts with the query. Discord defaults to a limit of 1.
    public func searchGuildMembers(
        in guild: GuildID, query: String, limit: Int? = nil
    ) async throws -> [DiscordGuildMember] {
        guard (1...100).contains(query.unicodeScalars.count) else {
            throw DiscordGuildMemberRequestError.invalidQuery
        }
        let items = [URLQueryItem(name: "query", value: query)] + (try memberLimitQuery(limit))
        let route = try DiscordRoute(guildPath(guild) + [.literal("members"), .literal("search")], query: items)
        return try await decode([DiscordGuildMember].self, method: .get, from: route)
    }

    /// Changes a member's settings, including real changes to role assignments and timeouts.
    ///
    /// Discord rejects timeouts on the guild owner and members with Administrator.
    /// A successful no-content response returns nil. Success does not wait for Gateway delivery.
    @discardableResult
    public func modifyGuildMember(
        _ user: UserID, in guild: GuildID, with edit: DiscordGuildMemberEdit, auditLogReason: String? = nil
    ) async throws -> DiscordGuildMember? {
        try edit.validate()
        do {
            return try await decode(
                DiscordGuildMember.self, method: .patch, from: DiscordRoute(guildMemberPath(guild, user)),
                body: .json(edit), auditLogReason: auditLogReason
            )
        } catch DiscordRESTError.emptyResponse {
            return nil
        }
    }

    /// Assigns one role to a member. Requires Manage Roles and authority over the role.
    public func addGuildMemberRole(
        _ role: RoleID, to user: UserID, in guild: GuildID, auditLogReason: String? = nil
    ) async throws {
        _ = try await send(.put, to: guildMemberRoleRoute(guild, user, role), auditLogReason: auditLogReason)
    }

    /// Removes one role from a member. Requires Manage Roles and authority over the role.
    public func removeGuildMemberRole(
        _ role: RoleID, from user: UserID, in guild: GuildID, auditLogReason: String? = nil
    ) async throws {
        _ = try await send(.delete, to: guildMemberRoleRoute(guild, user, role), auditLogReason: auditLogReason)
    }

    /// Kicks a member from the guild. Requires Kick Members and authority over the target.
    public func removeGuildMember(
        _ user: UserID, from guild: GuildID, auditLogReason: String? = nil
    ) async throws {
        _ = try await send(.delete, to: DiscordRoute(guildMemberPath(guild, user)), auditLogReason: auditLogReason)
    }

    private func memberLimitQuery(_ limit: Int?) throws -> [URLQueryItem] {
        guard let limit else { return [] }
        guard (1...1_000).contains(limit) else { throw DiscordGuildMemberRequestError.invalidLimit }
        return [URLQueryItem(name: "limit", value: String(limit))]
    }

    private func guildMemberPath(_ guild: GuildID, _ user: UserID) -> [DiscordRoute.Segment] {
        guildPath(guild) + [.literal("members"), .parameter(user.description)]
    }

    private func guildMemberRoleRoute(_ guild: GuildID, _ user: UserID, _ role: RoleID) throws -> DiscordRoute {
        try DiscordRoute(guildMemberPath(guild, user) + [.literal("roles"), .parameter(role.description)])
    }
}
