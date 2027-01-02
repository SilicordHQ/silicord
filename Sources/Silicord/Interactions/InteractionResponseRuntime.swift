import Foundation

let interactionAcknowledgmentBudget = Duration.milliseconds(2_250)

struct InteractionResponseReference: Equatable, Sendable {
    private let generation = UUID()
    let key: InteractionResponseKey
    let acknowledgmentDeadline: RESTClock.Instant
    let expiresAt: RESTClock.Instant

    init(_ key: InteractionResponseKey, receivedAt: RESTClock.Instant, clock: RESTClock) {
        self.key = key
        let now = clock.now()
        // Allow modest wall-clock skew; it can only shorten a receipt-based budget.
        let age = max(0, clock.wallNow().timeIntervalSince(key.interactionID.creationDate) - 0.25)
        acknowledgmentDeadline = min(
            receivedAt.advanced(by: interactionAcknowledgmentBudget),
            now.advanced(by: max(.zero, interactionAcknowledgmentBudget - .seconds(age)))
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

    enum ReservationError: Error {
        case duplicate
    }

    enum Status {
        case unsent, deferred, acknowledged, unconfirmed, unavailable
    }

    enum OperationKind {
        case commands, priority, webhook
    }

    struct OperationBudget {
        let commands: Int
        let priority: Int
        let webhook: Int

        subscript(kind: OperationKind) -> Int {
            switch kind {
            case .commands: commands
            case .priority: priority
            case .webhook: webhook
            }
        }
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
        let transient: Bool
        let callbackLane: OperationKind
        var skipDeferredFallback = false
        var acknowledgment = Acknowledgment.unsent
        var original = Original.notCompleted
        var mutatingOriginal = false
        var followUpSlots = 0
        var serverFollowUpLimit = false
    }

    private struct ActiveOperation {
        let reference: InteractionResponseReference
        let kind: OperationKind
        let task: Task<InteractionHTTPResult, Never>
    }

    private let clock: RESTClock
    private let transport: InteractionHTTPTransport
    private let capacity: Int
    private let maximumOperations: Int
    private let operationBudget: OperationBudget?
    private let transientCapacity: Int
    private var transientCount = 0
    private var entries: [InteractionResponseKey: Entry] = [:]
    private var operations: [UUID: ActiveOperation] = [:]
    private var cleanupTask: Task<Void, Never>?
    private var cleanupDeadline: RESTClock.Instant?
    private var closed = false

    init(
        clock: RESTClock = RESTClock(), transport: InteractionHTTPTransport? = nil, capacity: Int = 4_096,
        maximumOperations: Int = 128, transientCapacity: Int = 0, operationBudget: OperationBudget? = nil
    ) {
        precondition(capacity > 0 && maximumOperations > 0)
        self.clock = clock
        self.transport = transport ?? .live(clock: clock)
        self.capacity = capacity
        self.maximumOperations = maximumOperations
        self.transientCapacity = transientCapacity
        self.operationBudget = operationBudget
    }

    deinit {
        cleanupTask?.cancel()
        if !closed { transport.shutdown() }
    }

    nonisolated var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .class) }

    func capability(for receipt: GatewayInteractionReceipt) throws -> InteractionResponseCapability {
        guard let identity = receipt.identity else { throw DiscordInteractionResponseError.unavailable }
        let key = InteractionResponseKey(applicationID: identity.metadata.applicationID, interactionID: identity.metadata.id)
        if let existing = entries[key] { return capability(existing) }
        let reference = InteractionResponseReference(key, receivedAt: receipt.receivedAt, clock: clock)
        return try reserve(receipt, reference: reference, transient: false, priority: false)
    }

    /// Unlike capability lookup, dispatch never hands an existing identity to another handler.
    func reserve(
        _ receipt: GatewayInteractionReceipt, reference: InteractionResponseReference, transient: Bool, priority: Bool
    ) throws -> InteractionResponseCapability {
        try Task.checkCancellation()
        guard !closed, let identity = receipt.identity else { throw DiscordInteractionResponseError.unavailable }
        let key = reference.key
        guard entries[key] == nil else { throw ReservationError.duplicate }
        let now = clock.now()
        guard reference.expiresAt > now else { throw DiscordInteractionResponseError.tokenExpired }
        guard reference.acknowledgmentDeadline > now else { throw DiscordInteractionResponseError.acknowledgmentDeadlineExceeded }
        guard transient ? transientCount < transientCapacity : entries.count - transientCount < capacity else {
            throw DiscordInteractionResponseError.overloaded
        }
        guard let token = receipt.takeToken() else { throw DiscordInteractionResponseError.invalidCredential }
        let credential = try InteractionCredential(token, applicationID: key.applicationID)
        let kind: Kind
        if case .autocomplete(let invocation) = receipt.observation {
            kind = .autocomplete(invocation.focusedOption.kind)
        } else {
            kind = .command(userInstallOnly: Self.isUserInstallOnly(identity.metadata))
        }
        let entry = Entry(
            reference: reference, kind: kind, credential: credential, transient: transient,
            callbackLane: priority ? .priority : .commands
        )
        entries[key] = entry
        if transient { transientCount += 1 }
        scheduleCleanup(at: reference.acknowledgmentDeadline)
        return capability(entry)
    }

    func status(_ reference: InteractionResponseReference) -> Status {
        guard let entry = entries[reference.key], entry.reference == reference else { return .unavailable }
        switch entry.acknowledgment {
        case .unsent: return .unsent
        case .inFlight, .outcomeUnknown: return .unconfirmed
        case .terminal: return .unavailable
        case .acknowledged:
            return entry.kind.isCommand && entry.original == .notCompleted && !entry.skipDeferredFallback
                ? .deferred : .acknowledged
        }
    }

    func finish(_ reference: InteractionResponseReference, discard: Bool = false) async {
        guard let entry = entries[reference.key], entry.reference == reference else { return }
        if !discard, !entry.transient {
            switch entry.acknowledgment {
            case .acknowledged, .outcomeUnknown: return
            default: break
            }
        }
        remove(entry)
        await retire(entry.credential)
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
        if var current = entries[key], current.reference == reference {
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
        _ reference: InteractionResponseReference, route: InteractionRoute, body: DiscordRequestBody? = nil,
        suppliesMessageContent: Bool = false, onlyIfDeferred: Bool = false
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

        if onlyIfDeferred, entry.original != .notCompleted || entry.skipDeferredFallback {
            throw DiscordInteractionResponseError.alreadyAcknowledged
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
            if route == .original(.edit), entry.original == .notCompleted, !suppliesMessageContent {
                throw DiscordInteractionResponseError.deferredReplyRequiresText
            }
            entry.mutatingOriginal = true
        default:
            break
        }
        entries[key] = entry

        let result = await send(route, entry: entry, body: body, deadline: reference.expiresAt)
        if var current = entries[key], current.reference == reference {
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
                if result.mayHaveTakenEffect { current.skipDeferredFallback = true }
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
            let cleanup = cleanupTask
            cleanup?.cancel()
            cleanupTask = nil
            cleanupDeadline = nil
            let credentials = entries.values.map(\.credential)
            entries.removeAll()
            transientCount = 0
            for credential in credentials { credential.invalidate() }
            for operation in operations.values { operation.task.cancel() }
            transport.shutdown()
            await transport.limiter.retire(majors: Set(credentials.map(\.major)))
            await cleanup?.value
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
        guard let entry = entries[reference.key], entry.reference == reference else { throw DiscordInteractionResponseError.unavailable }
        if case .terminal(let error) = entry.acknowledgment { throw error }
        return entry
    }

    private func send(
        _ route: InteractionRoute, entry: Entry, body: DiscordRequestBody?, deadline: RESTClock.Instant
    ) async -> InteractionHTTPResult {
        guard !Task.isCancelled else { return .notSent(.cancelled) }
        guard operations.count < maximumOperations else { return .notSent(.failed(.overloaded)) }
        let operationKind = route.isCallback ? entry.callbackLane : .webhook
        if let operationBudget {
            let occupied = operations.values.count { $0.kind == operationKind }
            guard occupied < operationBudget[operationKind] else { return .notSent(.failed(.overloaded)) }
        }
        let key = entry.reference.key
        let credential = entry.credential
        let id = UUID()
        // Shutdown must cancel and join these operations independently of their callers.
        let task = Task { [transport] in
            await transport.send(route, for: key, credential: credential, body: body, deadline: deadline)
        }
        operations[id] = ActiveOperation(reference: entry.reference, kind: operationKind, task: task)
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
        for operation in operations.values where operation.reference == entry.reference { operation.task.cancel() }
        return entry.credential
    }

    private func remove(_ entry: Entry) {
        entries.removeValue(forKey: entry.reference.key)
        if entry.transient { transientCount -= 1 }
        entry.credential.invalidate()
        for operation in operations.values where operation.reference == entry.reference { operation.task.cancel() }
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
                remove(entry)
                retired.insert(entry.credential.major)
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
