import Foundation

struct InteractionResponseReference: Sendable {
    let key: InteractionResponseKey
    let acknowledgmentDeadline: RESTClock.Instant
    let expiresAt: RESTClock.Instant

    init(_ key: InteractionResponseKey, receivedAt: RESTClock.Instant, clock: RESTClock) {
        self.key = key
        let now = clock.now()
        // Allow modest wall-clock skew; it can only shorten a receipt-based budget.
        let age = max(0, clock.wallNow().timeIntervalSince(key.interactionID.creationDate) - 0.25)
        acknowledgmentDeadline = min(
            receivedAt.advanced(by: .milliseconds(2_250)),
            now.advanced(by: .seconds(max(0, 2.25 - age)))
        )
        expiresAt = min(
            receivedAt.advanced(by: .milliseconds(899_500)),
            now.advanced(by: .seconds(max(0, 899.5 - age)))
        )
    }
}

enum InteractionResponseCapability: Sendable {
    case command(DiscordCommandResponder)
    case autocomplete(DiscordAutocompleteResponder)
}

/// One owner for a Gateway run, retained across transient reconnects.
actor InteractionResponseRuntime: CustomReflectable {
    enum InitialResponse: Equatable {
        case reply, deferReply, autocomplete
    }

    private enum Kind {
        case command(userInstallOnly: Bool)
        case autocomplete(DiscordApplicationCommandOption.Kind?)

        var isCommand: Bool {
            if case .command = self { return true }
            return false
        }
    }

    private enum Acknowledgment {
        case unsent
        case inFlight
        case acknowledged
        case outcomeUnknown(DiscordInteractionResponseError)
        case terminal(DiscordInteractionResponseError)
    }

    private enum Original {
        case notCompleted
        case completed
    }

    private struct Entry {
        let reference: InteractionResponseReference
        let kind: Kind
        let credential: InteractionCredential
        var acknowledgment = Acknowledgment.unsent
        var original = Original.notCompleted
        var mutatingOriginal = false
        var followUpSlots = 0
        var serverFollowUpLimit = false
    }

    private struct ActiveOperation {
        let key: InteractionResponseKey
        let task: Task<InteractionHTTPResult, Never>
    }

    private let clock: RESTClock
    private let transport: InteractionHTTPTransport
    private let capacity: Int
    private let maximumOperations: Int
    private var entries: [InteractionResponseKey: Entry] = [:]
    private var operations: [UUID: ActiveOperation] = [:]
    private var cleanupTask: Task<Void, Never>?
    private var cleanupDeadline: RESTClock.Instant?
    private var closed = false

    init(
        clock: RESTClock = RESTClock(), transport: InteractionHTTPTransport? = nil, capacity: Int = 4_096,
        maximumOperations: Int = 128
    ) {
        precondition(capacity > 0 && maximumOperations > 0)
        self.clock = clock
        self.transport = transport ?? .live(clock: clock)
        self.capacity = capacity
        self.maximumOperations = maximumOperations
    }

    deinit {
        cleanupTask?.cancel()
        if !closed { transport.shutdown() }
    }

    nonisolated var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .class) }

    func capability(for receipt: GatewayInteractionReceipt) throws -> InteractionResponseCapability {
        guard !closed else { throw DiscordInteractionResponseError.unavailable }
        let metadata: DiscordInteractionMetadata
        let kind: Kind
        switch receipt.observation {
        case .slashCommand(let command):
            metadata = command.interaction
            kind = .command(userInstallOnly: Self.isUserInstallOnly(metadata))
        case .userCommand(let command):
            metadata = command.interaction
            kind = .command(userInstallOnly: Self.isUserInstallOnly(metadata))
        case .messageCommand(let command):
            metadata = command.interaction
            kind = .command(userInstallOnly: Self.isUserInstallOnly(metadata))
        case .autocomplete(let invocation):
            metadata = invocation.interaction
            kind = .autocomplete(invocation.focusedOption.kind)
        case .malformed, .unsupported:
            throw DiscordInteractionResponseError.unavailable
        }
        let key = InteractionResponseKey(applicationID: metadata.applicationID, interactionID: metadata.id)
        if let existing = entries[key] { return capability(existing) }

        let reference = InteractionResponseReference(key, receivedAt: receipt.receivedAt, clock: clock)
        let now = clock.now()
        guard reference.expiresAt > now else { throw DiscordInteractionResponseError.tokenExpired }
        guard reference.acknowledgmentDeadline > now else { throw DiscordInteractionResponseError.acknowledgmentDeadlineExceeded }
        guard entries.count < capacity else { throw DiscordInteractionResponseError.overloaded }
        let credential = try InteractionCredential(receipt.token, applicationID: key.applicationID)
        let entry = Entry(reference: reference, kind: kind, credential: credential)
        entries[key] = entry
        scheduleCleanup(at: reference.acknowledgmentDeadline)
        return capability(entry)
    }

    func acknowledge(
        _ reference: InteractionResponseReference, kind: InitialResponse, body: DiscordRequestBody
    ) async throws -> InteractionHTTPSuccess {
        try Task.checkCancellation()
        let key = reference.key
        var entry = try activeEntry(reference)
        guard entry.kind.isCommand == (kind != .autocomplete) else { throw DiscordInteractionResponseError.unavailable }
        switch entry.acknowledgment {
        case .unsent: break
        case .inFlight: throw DiscordInteractionResponseError.acknowledgmentInFlight
        case .acknowledged: throw DiscordInteractionResponseError.alreadyAcknowledged
        case .outcomeUnknown(let error), .terminal(let error): throw error
        }
        guard clock.now() < reference.acknowledgmentDeadline else {
            await invalidate(key, reason: .acknowledgmentDeadlineExceeded)
            throw DiscordInteractionResponseError.acknowledgmentDeadlineExceeded
        }

        entry.acknowledgment = .inFlight
        entries[key] = entry
        let result = await send(
            .callback(withMessage: kind == .reply), entry: entry, body: body, deadline: reference.acknowledgmentDeadline
        )
        if var current = entries[key] {
            switch result {
            case .accepted:
                current.acknowledgment = .acknowledged
                current.original = kind == .reply ? .completed : .notCompleted
            case .ambiguous(let error):
                current.acknowledgment = .outcomeUnknown(error)
            case .rejected, .notSent:
                current.acknowledgment = .unsent
            }
            entries[key] = current
            if result.credentialRejected {
                await invalidate(key, reason: .invalidCredential)
            } else if kind == .autocomplete, result.mayHaveTakenEffect {
                await retire(current.credential)
            } else if case .unsent = current.acknowledgment {
                if clock.now() >= reference.acknowledgmentDeadline {
                    await invalidate(key, reason: .acknowledgmentDeadlineExceeded)
                } else {
                    scheduleCleanup(at: reference.acknowledgmentDeadline)
                }
            }
        }
        return try result.value()
    }

    func webhook(
        _ reference: InteractionResponseReference, route: InteractionRoute, body: DiscordRequestBody? = nil, hasText: Bool = false
    ) async throws -> InteractionHTTPSuccess {
        try Task.checkCancellation()
        let key = reference.key
        var entry = try activeEntry(reference)
        guard case .command(let userInstallOnly) = entry.kind, !route.isCallback else {
            throw DiscordInteractionResponseError.unavailable
        }
        switch entry.acknowledgment {
        case .acknowledged: break
        case .outcomeUnknown where route == .original(.get): break
        case .outcomeUnknown(let error), .terminal(let error): throw error
        case .unsent: throw DiscordInteractionResponseError.notAcknowledged
        case .inFlight: throw DiscordInteractionResponseError.acknowledgmentInFlight
        }

        switch route {
        case .createFollowUp:
            if entry.original == .notCompleted { throw DiscordInteractionResponseError.originalNotCompleted }
            if entry.serverFollowUpLimit { throw DiscordInteractionResponseError.followUpLimitReached }
            if userInstallOnly {
                guard entry.followUpSlots < 5 else { throw DiscordInteractionResponseError.followUpCapacityReached }
                entry.followUpSlots += 1
            }
        case .original(.edit), .original(.delete):
            guard !entry.mutatingOriginal else { throw DiscordInteractionResponseError.originalMutationInFlight }
            if route == .original(.edit), entry.original == .notCompleted, !hasText {
                throw DiscordInteractionResponseError.deferredReplyRequiresText
            }
            entry.mutatingOriginal = true
        default:
            break
        }
        entries[key] = entry

        let result = await send(route, entry: entry, body: body, deadline: reference.expiresAt)
        if var current = entries[key] {
            switch route {
            case .createFollowUp:
                if userInstallOnly, !result.mayHaveTakenEffect { current.followUpSlots -= 1 }
                if case .rejected(.rejected(_, 40094)) = result {
                    current.serverFollowUpLimit = true
                    entries[key] = current
                    throw DiscordInteractionResponseError.followUpLimitReached
                }
            case .original(.edit), .original(.delete):
                current.mutatingOriginal = false
                // A successful PATCH completes the defer even if the message body could not be read.
                if route == .original(.edit), case .accepted = result { current.original = .completed }
            default:
                break
            }
            entries[key] = current
            if result.credentialRejected { await invalidate(key, reason: .invalidCredential) }
        }
        return try result.value()
    }

    func shutdown() async {
        if !closed {
            closed = true
            cleanupTask?.cancel()
            cleanupTask = nil
            cleanupDeadline = nil
            let credentials = entries.values.map(\.credential)
            entries.removeAll()
            for credential in credentials { credential.invalidate() }
            for operation in operations.values { operation.task.cancel() }
            transport.shutdown()
            await transport.limiter.retire(majors: Set(credentials.map(\.major)))
        }
        for operation in operations.values {
            _ = await operation.task.value
        }
    }

    private func capability(_ entry: Entry) -> InteractionResponseCapability {
        switch entry.kind {
        case .command: .command(DiscordCommandResponder(runtime: self, reference: entry.reference))
        case .autocomplete(let focused):
            .autocomplete(DiscordAutocompleteResponder(runtime: self, reference: entry.reference, focused: focused))
        }
    }

    private func activeEntry(_ reference: InteractionResponseReference) throws -> Entry {
        guard !closed else { throw DiscordInteractionResponseError.unavailable }
        guard reference.expiresAt > clock.now() else { throw DiscordInteractionResponseError.tokenExpired }
        guard let entry = entries[reference.key] else { throw DiscordInteractionResponseError.unavailable }
        if case .terminal(let error) = entry.acknowledgment { throw error }
        return entry
    }

    private func send(
        _ route: InteractionRoute, entry: Entry, body: DiscordRequestBody?, deadline: RESTClock.Instant
    ) async -> InteractionHTTPResult {
        guard !Task.isCancelled else { return .notSent(.cancelled) }
        guard operations.count < maximumOperations else { return .notSent(.failed(.overloaded)) }
        let key = entry.reference.key
        let credential = entry.credential
        let id = UUID()
        // Keep a cancellable handle so shutdown can stop and join even operations whose callers are still alive.
        let task = Task { [transport] in
            await transport.send(route, for: key, credential: credential, body: body, deadline: deadline)
        }
        operations[id] = ActiveOperation(key: key, task: task)
        let result = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        operations.removeValue(forKey: id)
        return result
    }

    private func invalidate(_ key: InteractionResponseKey, reason: DiscordInteractionResponseError) async {
        guard let credential = markTerminal(key, reason: reason) else { return }
        await retire(credential)
    }

    private func markTerminal(_ key: InteractionResponseKey, reason: DiscordInteractionResponseError) -> InteractionCredential? {
        guard var entry = entries[key] else { return nil }
        entry.acknowledgment = .terminal(reason)
        entries[key] = entry
        entry.credential.invalidate()
        for operation in operations.values where operation.key == key { operation.task.cancel() }
        return entry.credential
    }

    private func retire(_ credential: InteractionCredential) async {
        credential.invalidate()
        await transport.limiter.retire(majors: [credential.major])
    }

    private func scheduleCleanup(at deadline: RESTClock.Instant) {
        if let cleanupDeadline, cleanupDeadline <= deadline { return }
        cleanupTask?.cancel()
        cleanupDeadline = deadline
        cleanupTask = Task { [weak self, clock] in
            do {
                try await clock.sleep(deadline)
                try Task.checkCancellation()
                await self?.cleanup(at: deadline)
            } catch {}
        }
    }

    private func cleanup(at deadline: RESTClock.Instant) async {
        guard !closed, cleanupDeadline == deadline else { return }
        cleanupDeadline = nil
        cleanupTask = nil
        let now = clock.now()
        var retired: Set<[String]> = []
        var next: RESTClock.Instant?
        for (key, entry) in entries {
            let reference = entry.reference
            if reference.expiresAt <= now {
                entries.removeValue(forKey: key)
                entry.credential.invalidate()
                retired.insert(entry.credential.major)
                for operation in operations.values where operation.key == key { operation.task.cancel() }
            } else {
                var candidate = reference.expiresAt
                if case .unsent = entry.acknowledgment {
                    if reference.acknowledgmentDeadline <= now {
                        _ = markTerminal(key, reason: .acknowledgmentDeadlineExceeded)
                        retired.insert(entry.credential.major)
                    } else {
                        candidate = reference.acknowledgmentDeadline
                    }
                }
                next = min(next ?? candidate, candidate)
            }
        }
        if let next { scheduleCleanup(at: next) }
        if !retired.isEmpty { await transport.limiter.retire(majors: retired) }
    }

    private static func isUserInstallOnly(_ metadata: DiscordInteractionMetadata) -> Bool {
        guard let owners = metadata.authorizingInstallationOwners else { return false }
        return owners.guild == nil && owners.user != nil && owners.unrecognized.isEmpty
    }
}

private extension InteractionHTTPResult {
    var credentialRejected: Bool {
        switch self {
        case .rejected(.invalidCredential), .notSent(.failed(.invalidCredential)): true
        default: false
        }
    }

    var mayHaveTakenEffect: Bool {
        switch self {
        case .accepted, .ambiguous: true
        case .notSent, .rejected: false
        }
    }

    func value() throws -> InteractionHTTPSuccess {
        switch self {
        case .accepted(let success): success
        case .notSent(.cancelled): throw CancellationError()
        case .notSent(.failed(let error)), .rejected(let error), .ambiguous(let error): throw error
        }
    }
}
