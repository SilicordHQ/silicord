/// How a command is acknowledged before calling its handler.
public enum DiscordCommandAcknowledgment: Sendable {
    /// The handler must reply or defer within the acknowledgment deadline.
    case manual
    /// Send a loading response first. The handler runs only after a confirmed defer.
    case deferReply(visibility: DiscordInteractionVisibility)
}

/// Optional handlers for the supported Gateway interaction kinds.
public struct DiscordInteractionHandlers: Sendable {
    /// Receives a slash command before router-level argument validation.
    public typealias Slash = @Sendable (DiscordSlashCommandInvocation, DiscordCommandResponder) async throws -> Void
    /// Receives a user context menu command.
    public typealias User = @Sendable (DiscordUserCommandInvocation, DiscordCommandResponder) async throws -> Void
    /// Receives a message context menu command.
    public typealias Message = @Sendable (DiscordMessageCommandInvocation, DiscordCommandResponder) async throws -> Void
    /// Receives an autocomplete request, which can omit required arguments.
    public typealias Autocomplete = @Sendable (DiscordAutocompleteInvocation, DiscordAutocompleteResponder) async throws -> Void

    let acknowledgment: DiscordCommandAcknowledgment
    let slash: Slash?
    let user: User?
    let message: Message?
    let autocomplete: Autocomplete?

    /// Supplies only the handlers the application needs. Unhandled commands receive a best-effort error.
    /// The acknowledgment policy applies to commands only, never to autocomplete.
    public init(
        acknowledgment: DiscordCommandAcknowledgment = .manual,
        slash: Slash? = nil, user: User? = nil, message: Message? = nil, autocomplete: Autocomplete? = nil
    ) {
        self.acknowledgment = acknowledgment
        self.slash = slash
        self.user = user
        self.message = message
        self.autocomplete = autocomplete
    }

    func plan(for observation: DiscordInteractionObservation) throws(DiscordInteractionRejection) -> InteractionExecutionPlan {
        switch observation {
        case .slashCommand(let invocation):
            if let slash { return .command(acknowledgment) { try await slash(invocation, $0) } }
        case .userCommand(let invocation):
            if let user { return .command(acknowledgment) { try await user(invocation, $0) } }
        case .messageCommand(let invocation):
            if let message { return .command(acknowledgment) { try await message(invocation, $0) } }
        case .autocomplete(let invocation):
            if let autocomplete { return .autocomplete { try await autocomplete(invocation, $0) } }
        case .malformed, .unsupported:
            break
        }
        throw .unhandled
    }
}

enum InteractionExecutionPlan: Sendable {
    case command(DiscordCommandAcknowledgment, @Sendable (DiscordCommandResponder) async throws -> Void)
    case autocomplete(@Sendable (DiscordAutocompleteResponder) async throws -> Void)
}

/// Per-run limits for interaction execution. The pending queues never block the Gateway.
public struct DiscordInteractionConfiguration: Sendable {
    /// Queued commands, excluding active workers. Default: 32.
    public let pendingCommands: Int
    /// Queued autocomplete requests. Default: 8.
    public let pendingAutocomplete: Int
    /// Queued best-effort rejection responses, serviced by one dedicated worker. Default: 8.
    public let pendingRejections: Int
    /// Concurrent command handlers. Default: 4.
    public let commandWorkers: Int
    /// Concurrent autocomplete handlers, separate from commands. Default: 2.
    public let autocompleteWorkers: Int
    /// Concurrent original and follow-up webhook operations, apart from initial callbacks. Default: 8.
    public let webhookOperations: Int
    /// Command response states retained for original and follow-up operations. Default: 1,024.
    public let retainedCommands: Int
    /// Recently seen application and interaction ID pairs. Default: 4,096.
    public let deduplicationCapacity: Int
    /// How long to track a receipt after it enters the private ingress. Default: 30 seconds.
    public let deduplicationWindow: Duration
    /// Minimum local acknowledgment budget remaining before starting a handler. Default: 750 ms.
    public let minimumAcknowledgmentBudget: Duration

    /// Creates limits. Queue sizes must be in 1...256, state capacities in 1...65,536,
    /// and the deduplication window must be between 3 seconds and 15 minutes. Workers and webhook operations must be positive and,
    /// including one rejection worker, sum to at most 16 to reserve callback capacity.
    /// The minimum handler budget must be less than the 2.25 second local callback ceiling.
    public init(
        pendingCommands: Int = 32, pendingAutocomplete: Int = 8, pendingRejections: Int = 8,
        commandWorkers: Int = 4, autocompleteWorkers: Int = 2, webhookOperations: Int = 8,
        retainedCommands: Int = 1_024, deduplicationCapacity: Int = 4_096,
        deduplicationWindow: Duration = .seconds(30), minimumAcknowledgmentBudget: Duration = .milliseconds(750)
    ) {
        self.pendingCommands = pendingCommands
        self.pendingAutocomplete = pendingAutocomplete
        self.pendingRejections = pendingRejections
        self.commandWorkers = commandWorkers
        self.autocompleteWorkers = autocompleteWorkers
        self.webhookOperations = webhookOperations
        self.retainedCommands = retainedCommands
        self.deduplicationCapacity = deduplicationCapacity
        self.deduplicationWindow = deduplicationWindow
        self.minimumAcknowledgmentBudget = minimumAcknowledgmentBudget
    }

    var isValid: Bool {
        [pendingCommands, pendingAutocomplete, pendingRejections].allSatisfy { (1...256).contains($0) }
            && [retainedCommands, deduplicationCapacity].allSatisfy { (1...65_536).contains($0) }
            && [commandWorkers, autocompleteWorkers, webhookOperations].allSatisfy { (1...16).contains($0) }
            && commandWorkers + autocompleteWorkers + webhookOperations + 1 <= 16
            && deduplicationWindow >= .seconds(3) && deduplicationWindow <= .seconds(900)
            && minimumAcknowledgmentBudget > .zero && minimumAcknowledgmentBudget < interactionAcknowledgmentBudget
    }
}

/// A failure to configure an interaction execution scope.
public enum DiscordInteractionExecutionError: Error, Equatable, Sendable {
    /// The supplied limits are outside the supported ranges.
    case invalidConfiguration
}

/// Why an identifiable interaction could not be routed to a handler.
public enum DiscordInteractionRejection: Error, Equatable, Sendable {
    /// No handler was configured for this kind of interaction.
    case unhandled
    /// The prepared router belongs to a different application.
    case wrongApplication
    /// The registered command ID is not in the prepared router.
    case unknownCommand
    /// The canonical name, kind, or registration scope did not match the binding.
    case commandMismatch
    /// There was no invocable canonical path matching the supplied branch structure.
    case invalidCommandPath
    /// An argument was unknown, duplicated, unsupported, or had the wrong type or value.
    case invalidArguments
    /// A submitted command omitted a required argument.
    case missingRequiredArguments
    /// The focus did not identify a configured autocomplete handler on this path.
    case unhandledAutocomplete
}

/// A token-free diagnostic. Does not include user errors, argument values, or server text.
public struct DiscordInteractionDiagnostic: Equatable, Sendable {
    /// The stage and result of the failed or rejected operation.
    public enum Kind: Equatable, Sendable {
        /// The decoded interaction could not be executed.
        case malformed
        /// A replay matched a tracked identity.
        case duplicate
        /// No more identities could be tracked without evicting an unexpired identity.
        case deduplicationFull
        /// An execution queue or response-state limit was reached.
        case overloaded
        /// There was too little time to start a handler safely.
        case expired
        /// The invocation failed routing or argument validation.
        case rejected(DiscordInteractionRejection)
        /// The handler threw. The error itself is deliberately omitted.
        case handlerFailed
        /// The handler threw cancellation while the interaction scope was still running.
        case handlerCancelled
        /// A handler returned without starting a response.
        case handlerDidNotAcknowledge
        /// An automatic defer was not confirmed. The command handler was not started.
        case deferralFailed
        /// No fallback was possible or an attempted fallback did not receive confirmation.
        case missed
    }

    /// The sanitized result.
    public let kind: Kind
    /// The receiving application, if known.
    public let applicationID: ApplicationID?
    /// The interaction, if known.
    public let interactionID: InteractionID?
    /// The registered command, if known.
    public let commandID: ApplicationCommandID?
    /// The Gateway sequence of this receipt.
    public let sequence: Int64
}

/// Optional observation streams for one interaction execution scope.
public struct DiscordInteractionSession: Sendable {
    /// The ordinary, single-consumer Gateway stream. Never drives interaction execution.
    public let events: AsyncThrowingStream<DiscordGatewayEvent, any Error>
    /// Single-consumer diagnostics, keeping the newest 128 when the observer falls behind.
    public let diagnostics: AsyncStream<DiscordInteractionDiagnostic>
}
