extension DiscordRESTClient {
    /// Lists the custom emojis owned by a guild.
    public func guildEmojis(in guild: GuildID) async throws -> [DiscordCustomEmoji] {
        try await decode([DiscordCustomEmoji].self, method: .get, from: guildEmojiRoute(guild))
    }

    /// Fetches a guild emoji. Discord may withhold creator details depending on permissions.
    public func guildEmoji(_ id: EmojiID, in guild: GuildID) async throws -> DiscordCustomEmoji {
        try await decode(DiscordCustomEmoji.self, method: .get, from: guildEmojiRoute(guild, emoji: id))
    }

    /// Uploads a guild emoji. An empty role list permits use without role restrictions.
    public func createGuildEmoji(
        named name: String, image: DiscordEmojiImage, in guild: GuildID, roles: [RoleID] = [],
        auditLogReason: String? = nil
    ) async throws -> DiscordCustomEmoji {
        try validateEmojiName(name)
        return try await decode(
            DiscordCustomEmoji.self, method: .post, from: guildEmojiRoute(guild),
            body: .json(CreateEmoji(name: name, image: image, roles: roles)), auditLogReason: auditLogReason
        )
    }

    /// Updates a guild emoji. A nil argument omits that field; `.null` sends a null role list.
    public func modifyGuildEmoji(
        _ id: EmojiID, in guild: GuildID, name: String? = nil, roles: DiscordGuildEmojiRoles? = nil,
        auditLogReason: String? = nil
    ) async throws -> DiscordCustomEmoji {
        if let name { try validateEmojiName(name) }
        return try await decode(
            DiscordCustomEmoji.self, method: .patch, from: guildEmojiRoute(guild, emoji: id),
            body: .json(ModifyEmoji(name: name, roles: roles)), auditLogReason: auditLogReason
        )
    }

    /// Deletes a guild emoji, optionally recording an audit-log reason.
    public func deleteGuildEmoji(_ id: EmojiID, in guild: GuildID, auditLogReason: String? = nil) async throws {
        _ = try await send(.delete, to: guildEmojiRoute(guild, emoji: id), auditLogReason: auditLogReason)
    }

    /// Lists the custom emojis owned by the application.
    public func applicationEmojis(in application: ApplicationID) async throws -> [DiscordCustomEmoji] {
        let response = try await decode(
            ApplicationEmojis.self, method: .get, from: applicationEmojiRoute(application)
        )
        return response.items
    }

    /// Fetches a custom emoji owned by the application.
    public func applicationEmoji(_ id: EmojiID, in application: ApplicationID) async throws -> DiscordCustomEmoji {
        try await decode(DiscordCustomEmoji.self, method: .get, from: applicationEmojiRoute(application, emoji: id))
    }

    /// Uploads a custom emoji that only the owning application may use.
    public func createApplicationEmoji(
        named name: String, image: DiscordEmojiImage, in application: ApplicationID
    ) async throws -> DiscordCustomEmoji {
        try validateEmojiName(name)
        return try await decode(
            DiscordCustomEmoji.self, method: .post, from: applicationEmojiRoute(application),
            body: .json(CreateEmoji(name: name, image: image, roles: nil))
        )
    }

    /// Renames an application emoji. Application emojis do not support role restrictions.
    public func modifyApplicationEmoji(
        _ id: EmojiID, in application: ApplicationID, name: String
    ) async throws -> DiscordCustomEmoji {
        try validateEmojiName(name)
        return try await decode(
            DiscordCustomEmoji.self, method: .patch, from: applicationEmojiRoute(application, emoji: id),
            body: .json(ModifyEmoji(name: name, roles: nil))
        )
    }

    /// Deletes a custom emoji owned by the application.
    public func deleteApplicationEmoji(_ id: EmojiID, in application: ApplicationID) async throws {
        _ = try await send(.delete, to: applicationEmojiRoute(application, emoji: id))
    }

    private func guildEmojiRoute(_ guild: GuildID, emoji: EmojiID? = nil) throws -> DiscordRoute {
        try emojiRoute([.literal("guilds"), .majorParameter(guild.description)], emoji: emoji)
    }

    private func applicationEmojiRoute(_ application: ApplicationID, emoji: EmojiID? = nil) throws -> DiscordRoute {
        try emojiRoute([.literal("applications"), .parameter(application.description)], emoji: emoji)
    }

    private func emojiRoute(_ owner: [DiscordRoute.Segment], emoji: EmojiID?) throws -> DiscordRoute {
        var path = owner + [.literal("emojis")]
        if let emoji { path.append(.parameter(emoji.description)) }
        return try DiscordRoute(path)
    }
}

private struct ApplicationEmojis: Decodable {
    let items: [DiscordCustomEmoji]
}

private struct CreateEmoji: Encodable {
    let name: String
    let image: DiscordEmojiImage
    let roles: [RoleID]?
}

private struct ModifyEmoji: Encodable {
    let name: String?
    let roles: DiscordGuildEmojiRoles?

    private enum CodingKeys: String, CodingKey {
        case name, roles
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(name, forKey: .name)
        switch roles {
        case nil: break
        case .null: try fields.encodeNil(forKey: .roles)
        case .replace(let roles): try fields.encode(roles, forKey: .roles)
        }
    }
}
