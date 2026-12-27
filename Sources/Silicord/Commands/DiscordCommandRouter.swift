/// Validated leaf arguments keyed by their canonical names.
public struct DiscordCommandArguments: Sendable {
    private let values: [String: DiscordInteractionOption.Value]

    init(_ values: [String: DiscordInteractionOption.Value]) { self.values = values }

    /// The submitted value, or nil if the argument was omitted.
    public subscript(_ name: String) -> DiscordInteractionOption.Value? { values[name] }
}

/// The handlers on one invocable slash command path.
public struct DiscordSlashCommandRoute: Sendable {
    /// Receives the invocation and validated leaf arguments.
    public typealias Handler = @Sendable (
        DiscordSlashCommandInvocation, DiscordCommandArguments, DiscordCommandResponder
    ) async throws -> Void
    /// Receives the focused option and the partial arguments supplied so far.
    public typealias Autocomplete = @Sendable (
        DiscordAutocompleteInvocation, DiscordCommandArguments, DiscordAutocompleteResponder
    ) async throws -> Void

    let path: [String]
    let acknowledgment: DiscordCommandAcknowledgment
    let autocomplete: [String: Autocomplete]
    let handler: Handler

    /// Registers an invocable path. Use an empty path for a command with no branches,
    /// a subcommand name for a direct child, or the group and subcommand names in order.
    /// All names are canonical, not localized. Autocomplete handlers are keyed by option name.
    public init(
        path: [String] = [], acknowledgment: DiscordCommandAcknowledgment = .manual,
        autocomplete: [String: Autocomplete] = [:], handler: @escaping Handler
    ) {
        self.path = path
        self.acknowledgment = acknowledgment
        self.autocomplete = autocomplete
        self.handler = handler
    }
}

/// Connects one application command definition to its handlers.
public struct DiscordCommandRoute: Sendable {
    enum Handlers: Sendable {
        case slash([DiscordSlashCommandRoute])
        case user(DiscordCommandAcknowledgment, DiscordInteractionHandlers.User)
        case message(DiscordCommandAcknowledgment, DiscordInteractionHandlers.Message)
    }

    let definition: DiscordApplicationCommandDefinition
    let handlers: Handlers

    /// Supplies handlers for the invocable paths of a slash definition.
    public static func slash(
        _ definition: DiscordApplicationCommandDefinition, handlers: [DiscordSlashCommandRoute]
    ) -> Self {
        Self(definition: definition, handlers: .slash(handlers))
    }

    /// Supplies a handler for a user context menu definition.
    public static func user(
        _ definition: DiscordApplicationCommandDefinition, acknowledgment: DiscordCommandAcknowledgment = .manual,
        handler: @escaping DiscordInteractionHandlers.User
    ) -> Self {
        Self(definition: definition, handlers: .user(acknowledgment, handler))
    }

    /// Supplies a handler for a message context menu definition.
    public static func message(
        _ definition: DiscordApplicationCommandDefinition, acknowledgment: DiscordCommandAcknowledgment = .manual,
        handler: @escaping DiscordInteractionHandlers.Message
    ) -> Self {
        Self(definition: definition, handlers: .message(acknowledgment, handler))
    }
}

/// The identity of a command already registered with Discord.
public struct DiscordCommandRegistration: Equatable, Sendable {
    /// The owning application.
    public let applicationID: ApplicationID
    /// The ID Discord assigned to the command.
    public let commandID: ApplicationCommandID
    /// Where the command is registered, not where it was invoked.
    public let scope: DiscordApplicationCommandScope
    /// The canonical command name.
    public let name: String
    /// The registered command kind.
    public let kind: DiscordApplicationCommand.Kind

    /// Supplies IDs from previously saved registration data. No REST request verifies them.
    public init(
        applicationID: ApplicationID, commandID: ApplicationCommandID, scope: DiscordApplicationCommandScope,
        name: String, kind: DiscordApplicationCommand.Kind
    ) {
        self.applicationID = applicationID
        self.commandID = commandID
        self.scope = scope
        self.name = name
        self.kind = kind
    }

    /// Uses a command record from Discord. Returns nil for unrecognized command kinds.
    public init?(_ command: DiscordApplicationCommand) {
        guard let kind = command.kind else { return nil }
        self.init(
            applicationID: command.applicationID, commandID: command.id, scope: command.guildID.map { .guild($0) } ?? .global,
            name: command.name, kind: kind
        )
    }
}

/// A router definition or registration mismatch found before routing.
public enum DiscordCommandRouterError: Error, Equatable, Sendable {
    /// Two definitions used the same canonical name and command kind.
    case duplicateDefinition
    /// The supplied handler kind did not match the command definition.
    case wrongHandlerKind
    /// A slash path was missing, duplicated, or not invocable in the definition.
    case invalidSlashPath
    /// An autocomplete handler did not refer to an autocomplete-enabled argument.
    case invalidAutocompleteOption
    /// A registration did not correspond to this router's application and definitions.
    case invalidRegistration
    /// A command ID or a canonical command in a registration scope was bound more than once.
    case duplicateRegistration
}

/// An explicit deploy stopped at an unsuccessful upsert or unusable REST response.
public struct DiscordCommandDeploymentError: Error {
    /// A router bound to the commands confirmed and validated before the failure.
    public let completed: DiscordPreparedCommandRouter
    /// The command whose upsert or returned record failed validation.
    public let failedDefinition: DiscordApplicationCommandDefinition
    /// The original REST, cancellation, or binding error.
    public let underlyingError: any Error
}

/// Validated command definitions and handlers, not yet bound to registered IDs.
public struct DiscordCommandRouter: Sendable {
    /// The application whose command IDs this router accepts.
    public let applicationID: ApplicationID
    /// Definitions in deployment order.
    public let definitions: [DiscordApplicationCommandDefinition]
    private let commands: [CommandRouteKey: CompiledCommandRoute]
    private let order: [CommandRouteKey]

    /// Validates definition shapes and builds the canonical path table.
    public init(applicationID: ApplicationID, routes: [DiscordCommandRoute]) throws {
        self.applicationID = applicationID
        definitions = routes.map(\.definition)
        var commands: [CommandRouteKey: CompiledCommandRoute] = [:]
        var order: [CommandRouteKey] = []
        for route in routes {
            // Registration-only installation settings are validated for the chosen scope at deploy.
            let write = try CommandWrite(route.definition, scope: nil)
            guard let type = write.type, let kind = DiscordApplicationCommand.Kind(rawValue: type) else {
                throw DiscordCommandRouterError.wrongHandlerKind
            }
            let key = CommandRouteKey(name: route.definition.name.value, kind: kind)
            guard commands[key] == nil else { throw DiscordCommandRouterError.duplicateDefinition }
            commands[key] = try CompiledCommandRoute(route.handlers, kind: kind, options: write.options ?? [])
            order.append(key)
        }
        self.commands = commands
        self.order = order
    }

    /// Binds existing registered IDs without contacting Discord. A subset is allowed.
    ///
    /// Supply only records matching the definitions used by this process. Bindings can
    /// cover multiple guilds and global commands; unwired IDs will not be routed.
    public func prepare(registrations: [DiscordCommandRegistration]) throws -> DiscordPreparedCommandRouter {
        var bindings = CommandRouteBindings()
        for registration in registrations {
            try bind(registration, to: &bindings)
        }
        return .init(applicationID: applicationID, registrations: registrations, bindings: bindings.routes)
    }

    /// Explicitly upserts each definition, in order, in exactly one registration scope.
    ///
    /// Never deletes commands or bulk-overwrites the scope. A failure stops further
    /// writes and exposes previously confirmed bindings in `DiscordCommandDeploymentError.completed`.
    /// No changes are rolled back. A failed or cancelled HTTP operation may have changed
    /// Discord's state without returning a usable record; reconcile with REST before relying on it.
    public func deploy(
        using rest: DiscordRESTClient, in scope: DiscordApplicationCommandScope
    ) async throws -> DiscordPreparedCommandRouter {
        for definition in definitions { _ = try CommandWrite(definition, scope: scope) }
        let management = rest.applicationCommands(for: applicationID)
        var registrations: [DiscordCommandRegistration] = []
        var bindings = CommandRouteBindings()
        for (key, definition) in zip(order, definitions) {
            do {
                try Task.checkCancellation()
                let record = try await management.upsert(definition, in: scope)
                guard let registration = DiscordCommandRegistration(record), registration.scope == scope,
                      registration.name == key.name, registration.kind == key.kind else {
                    throw DiscordCommandRouterError.invalidRegistration
                }
                try bind(registration, to: &bindings)
                registrations.append(registration)
            } catch {
                throw DiscordCommandDeploymentError(
                    completed: .init(applicationID: applicationID, registrations: registrations, bindings: bindings.routes),
                    failedDefinition: definition, underlyingError: error
                )
            }
        }
        return .init(applicationID: applicationID, registrations: registrations, bindings: bindings.routes)
    }

    private func bind(_ registration: DiscordCommandRegistration, to bindings: inout CommandRouteBindings) throws {
        let key = CommandRouteKey(name: registration.name, kind: registration.kind)
        guard registration.applicationID == applicationID, let command = commands[key] else {
            throw DiscordCommandRouterError.invalidRegistration
        }
        guard bindings.routes[registration.commandID] == nil,
              bindings.scopes.insert(.init(command: key, scope: registration.scope)).inserted else {
            throw DiscordCommandRouterError.duplicateRegistration
        }
        bindings.routes[registration.commandID] = .init(registration: registration, command: command)
    }
}

/// An immutable snapshot of command handlers bound to Discord's registered IDs.
public struct DiscordPreparedCommandRouter: Sendable {
    /// The application whose command IDs this router accepts.
    public let applicationID: ApplicationID
    /// The registered identities in this snapshot.
    public let registrations: [DiscordCommandRegistration]
    private let bindings: [ApplicationCommandID: CommandRouteBindings.Binding]

    fileprivate init(
        applicationID: ApplicationID, registrations: [DiscordCommandRegistration],
        bindings: [ApplicationCommandID: CommandRouteBindings.Binding]
    ) {
        self.applicationID = applicationID
        self.registrations = registrations
        self.bindings = bindings
    }

    func plan(for observation: DiscordInteractionObservation) throws(DiscordInteractionRejection) -> InteractionExecutionPlan {
        switch observation {
        case .slashCommand(let invocation):
            let route = try find(invocation.interaction, invocation.command)
            guard case .slash(let paths) = route else { throw .commandMismatch }
            let (leaf, options) = try paths.select(invocation.options)
            let arguments = try leaf.validate(options, autocomplete: false)
            return .command(leaf.route.acknowledgment) { try await leaf.route.handler(invocation, arguments, $0) }
        case .autocomplete(let invocation):
            let route = try find(invocation.interaction, invocation.command)
            guard case .slash(let paths) = route else { throw .commandMismatch }
            let (leaf, options) = try paths.select(invocation.options)
            let arguments = try leaf.validate(options, autocomplete: true)
            guard options.contains(invocation.focusedOption), let handler = leaf.route.autocomplete[invocation.focusedOption.name] else {
                throw .unhandledAutocomplete
            }
            return .autocomplete { try await handler(invocation, arguments, $0) }
        case .userCommand(let invocation):
            guard case .user(let policy, let handler) = try find(invocation.interaction, invocation.command) else {
                throw .commandMismatch
            }
            return .command(policy) { try await handler(invocation, $0) }
        case .messageCommand(let invocation):
            guard case .message(let policy, let handler) = try find(invocation.interaction, invocation.command) else {
                throw .commandMismatch
            }
            return .command(policy) { try await handler(invocation, $0) }
        case .malformed, .unsupported:
            throw .unhandled
        }
    }

    private func find(
        _ metadata: DiscordInteractionMetadata, _ invocation: DiscordInvokedCommand
    ) throws(DiscordInteractionRejection) -> CompiledCommandRoute {
        guard metadata.applicationID == applicationID else { throw .wrongApplication }
        guard let binding = bindings[invocation.id] else { throw .unknownCommand }
        let registration = binding.registration
        guard registration.kind == invocation.kind, registration.scope == invocation.registrationScope,
              registration.name == invocation.name else { throw .commandMismatch }
        return binding.command
    }
}

private struct CommandRouteKey: Hashable {
    let name: String
    let kind: DiscordApplicationCommand.Kind
}

private struct CommandRouteBindings {
    struct Binding: Sendable {
        let registration: DiscordCommandRegistration
        let command: CompiledCommandRoute
    }

    struct ScopeKey: Hashable {
        let command: CommandRouteKey
        let scope: DiscordApplicationCommandScope
    }

    var scopes: Set<ScopeKey> = []
    var routes: [ApplicationCommandID: Binding] = [:]
}
