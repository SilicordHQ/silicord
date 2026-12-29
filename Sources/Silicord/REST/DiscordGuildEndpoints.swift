import Foundation

extension DiscordRESTClient {
    /// Fetches a full guild snapshot. Request approximate counts with `withCounts: true`.
    public func guild(_ id: GuildID, withCounts: Bool? = nil) async throws -> DiscordGuild {
        let query = withCounts.map { [URLQueryItem(name: "with_counts", value: String($0))] } ?? []
        return try await decode(DiscordGuild.self, method: .get, from: guildRoute(id, query: query))
    }

    /// Lists one page of the bot's guilds. Discord defaults to 200 entries.
    ///
    /// Pass guild IDs as pagination bounds and choose a limit in 1...200. For
    /// large-bot sharding, query each partition in `0..<max_concurrency` separately.
    /// This shard index is not the Gateway connection's shard ID.
    public func currentUserGuilds(
        before: GuildID? = nil, after: GuildID? = nil, limit: Int? = nil,
        shard: Int? = nil, withCounts: Bool? = nil
    ) async throws -> [DiscordPartialGuild] {
        var query: [URLQueryItem] = []
        if let before { query.append(URLQueryItem(name: "before", value: before.description)) }
        if let after { query.append(URLQueryItem(name: "after", value: after.description)) }
        if let limit {
            guard (1...200).contains(limit) else { throw DiscordGuildRequestError.invalidLimit }
            query.append(URLQueryItem(name: "limit", value: String(limit)))
        }
        if let shard {
            guard shard >= 0 else { throw DiscordGuildRequestError.invalidShard }
            query.append(URLQueryItem(name: "shard", value: String(shard)))
        }
        if let withCounts { query.append(URLQueryItem(name: "with_counts", value: String(withCounts))) }

        let route = try DiscordRoute([.literal("users"), .literal("@me"), .literal("guilds")], query: query)
        return try await decode([DiscordPartialGuild]?.self, method: .get, from: route) ?? []
    }

    /// Changes guild settings and returns the updated guild.
    ///
    /// Requires Manage Guild. Some feature changes, including Community and
    /// Discoverable, require Administrator. Discord checks these permissions.
    public func modifyGuild(
        _ id: GuildID, with edit: DiscordGuildEdit, auditLogReason: String? = nil
    ) async throws -> DiscordGuild {
        try edit.validate()
        return try await decode(
            DiscordGuild.self, method: .patch, from: guildRoute(id), body: .json(edit), auditLogReason: auditLogReason
        )
    }

    /// Removes the authenticated bot from the guild.
    public func leaveGuild(_ id: GuildID) async throws {
        let route = try DiscordRoute([.literal("users"), .literal("@me")] + guildPath(id))
        _ = try await send(.delete, to: route)
    }

    /// Fetches a guild preview. Outside the bot's guilds, the guild must be discoverable.
    public func guildPreview(_ id: GuildID) async throws -> DiscordGuildPreview {
        try await decode(DiscordGuildPreview.self, method: .get, from: guildRoute(id, resource: "preview"))
    }

    /// Fetches widget settings. Requires Manage Guild.
    public func guildWidgetSettings(_ id: GuildID) async throws -> DiscordGuildWidgetSettings {
        try await decode(DiscordGuildWidgetSettings.self, method: .get, from: guildRoute(id, resource: "widget"))
    }

    /// Fetches the enabled public widget. Discord may generate an invite for its configured channel.
    public func guildWidget(_ id: GuildID) async throws -> DiscordGuildWidget {
        try await decode(DiscordGuildWidget.self, method: .get, from: guildRoute(id, resource: "widget.json"))
    }

    /// Fetches the widget as PNG data. Discord defaults to the shield style.
    public func guildWidgetImage(_ id: GuildID, style: DiscordGuildWidgetImageStyle? = nil) async throws -> Data {
        let query = style.map { [URLQueryItem(name: "style", value: $0.rawValue)] } ?? []
        return try await send(
            .get, to: guildRoute(id, resource: "widget.png", query: query), auditLogReason: nil, accept: "image/png"
        )
    }

    /// Fetches the vanity invite code and its use count. Requires Manage Guild.
    public func guildVanityURL(_ id: GuildID) async throws -> DiscordGuildVanityURL {
        try await decode(DiscordGuildVanityURL.self, method: .get, from: guildRoute(id, resource: "vanity-url"))
    }

    /// Fetches the welcome screen. Requires Manage Guild if the screen is disabled.
    public func guildWelcomeScreen(_ id: GuildID) async throws -> DiscordGuildWelcomeScreen {
        try await decode(DiscordGuildWelcomeScreen.self, method: .get, from: guildRoute(id, resource: "welcome-screen"))
    }

    /// Fetches the guild's onboarding configuration.
    public func guildOnboarding(_ id: GuildID) async throws -> DiscordGuildOnboarding {
        try await decode(DiscordGuildOnboarding.self, method: .get, from: guildRoute(id, resource: "onboarding"))
    }

    private func guildPath(_ id: GuildID) -> [DiscordRoute.Segment] {
        [.literal("guilds"), .majorParameter(id.description)]
    }

    private func guildRoute(_ id: GuildID, resource: String? = nil, query: [URLQueryItem] = []) throws -> DiscordRoute {
        var path = guildPath(id)
        if let resource { path.append(.literal(resource)) }
        return try DiscordRoute(path, query: query)
    }
}
