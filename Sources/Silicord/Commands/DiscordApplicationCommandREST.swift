import Foundation

/// The registration scope of a Discord application command.
public enum DiscordApplicationCommandScope: Equatable, Sendable {
    /// Global commands, including those usable outside a guild when configured.
    case global
    /// Commands registered only in the specified guild.
    case guild(GuildID)
}

extension DiscordRESTClient {
    /// Accesses command management for the supplied application, using this client's bot credentials.
    public func applicationCommands(for application: ApplicationID) -> DiscordApplicationCommandREST {
        DiscordApplicationCommandREST(rest: self, applicationID: application)
    }
}

/// Bot-authenticated application command operations. All writes are explicit.
public struct DiscordApplicationCommandREST: Sendable {
    private let rest: DiscordRESTClient

    /// The application these operations manage. This is not inferred from the bot user.
    public let applicationID: ApplicationID

    init(rest: DiscordRESTClient, applicationID: ApplicationID) {
        self.rest = rest
        self.applicationID = applicationID
    }

    /// Lists commands in one registration scope.
    ///
    /// Requests full localization dictionaries by default. Pass false to let
    /// Discord return localized display fields instead.
    public func list(
        in scope: DiscordApplicationCommandScope, withLocalizations: Bool = true
    ) async throws -> [DiscordApplicationCommand] {
        let query = withLocalizations ? [URLQueryItem(name: "with_localizations", value: "true")] : []
        return try await rest.decode([DiscordApplicationCommand].self, method: .get, from: route(scope, query: query))
    }

    /// Fetches one registered command by its ID and registration scope.
    public func get(
        _ id: ApplicationCommandID, in scope: DiscordApplicationCommandScope
    ) async throws -> DiscordApplicationCommand {
        try await rest.decode(DiscordApplicationCommand.self, method: .get, from: route(scope, command: id))
    }

    /// Creates a new command or replaces the command with the same name and type in this scope.
    ///
    /// Guild commands become available immediately; global updates can take time to reach clients.
    public func upsert(
        _ definition: DiscordApplicationCommandDefinition, in scope: DiscordApplicationCommandScope
    ) async throws -> DiscordApplicationCommand {
        let write = try CommandWrite(definition, scope: scope)
        return try await rest.decode(
            DiscordApplicationCommand.self, method: .post, from: route(scope), body: .json(write)
        )
    }

    /// Edits the supplied fields of an existing command. Renaming can delete its permission overrides.
    public func edit(
        _ id: ApplicationCommandID, in scope: DiscordApplicationCommandScope, with patch: DiscordApplicationCommandPatch
    ) async throws -> DiscordApplicationCommand {
        let write = try CommandWrite(patch, scope: scope)
        return try await rest.decode(
            DiscordApplicationCommand.self, method: .patch, from: route(scope, command: id), body: .json(write)
        )
    }

    /// Deletes a registered command and its permission overrides.
    public func delete(_ id: ApplicationCommandID, in scope: DiscordApplicationCommandScope) async throws {
        _ = try await rest.send(.delete, to: route(scope, command: id))
    }

    /// Replaces the entire selected scope, including commands of other types.
    ///
    /// An empty list deletes every command in the scope. This is not a merge;
    /// commands omitted from the list are removed, including unsupported command types.
    public func bulkOverwrite(
        in scope: DiscordApplicationCommandScope, with definitions: [DiscordApplicationCommandDefinition]
    ) async throws -> [DiscordApplicationCommand] {
        let writes = try definitions.map { try CommandWrite($0, scope: scope) }
        for (type, commands) in Dictionary(grouping: writes, by: \.type) {
            let limit = type == DiscordApplicationCommand.Kind.chatInput.rawValue ? 100 : 15
            guard commands.count <= limit else { throw DiscordApplicationCommandValidationError.tooManyCommands }
            guard Set(commands.map(\.name)).count == commands.count else {
                throw DiscordApplicationCommandValidationError.duplicateCommand
            }
        }
        return try await rest.decode(
            [DiscordApplicationCommand].self, method: .put, from: route(scope), body: .json(writes)
        )
    }

    /// Lists this application's command permission sets in a guild, including any application defaults.
    public func permissions(in guild: GuildID) async throws -> [DiscordApplicationCommandPermissions] {
        try await rest.decode(
            [DiscordApplicationCommandPermissions].self, method: .get,
            from: route(.guild(guild), permissions: true)
        )
    }

    /// Fetches a specific command's permission overrides in a guild.
    ///
    /// The command can be registered globally or in this guild.
    public func permissions(
        for command: ApplicationCommandID, in guild: GuildID
    ) async throws -> DiscordApplicationCommandPermissions {
        try await rest.decode(
            DiscordApplicationCommandPermissions.self, method: .get,
            from: route(.guild(guild), command: command, permissions: true)
        )
    }

    private func route(
        _ scope: DiscordApplicationCommandScope, command: ApplicationCommandID? = nil,
        permissions: Bool = false, query: [URLQueryItem] = []
    ) throws -> DiscordRoute {
        var path: [DiscordRoute.Segment] = [.literal("applications"), .parameter(applicationID.description)]
        if case .guild(let guild) = scope {
            path += [.literal("guilds"), .majorParameter(guild.description)]
        }
        path.append(.literal("commands"))
        if let command { path.append(.parameter(command.description)) }
        if permissions { path.append(.literal("permissions")) }
        return try DiscordRoute(path, query: query)
    }
}
