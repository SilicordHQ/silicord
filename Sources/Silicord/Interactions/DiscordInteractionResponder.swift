/// Visibility requested when sending or deferring an interaction message.
public enum DiscordInteractionVisibility: Equatable, Sendable {
    /// Request a normal message. Discord can enforce ephemeral visibility in some contexts.
    case channel
    /// Request a message visible only to the invoking user.
    case ephemeral

    var flags: UInt64? { self == .ephemeral ? 1 << 6 : nil }
}

/// A message returned by an interaction callback or webhook.
public struct DiscordInteractionResponseMessage: Equatable, Sendable {
    /// The received message, including its embeds, attachments, and typed flags.
    public let message: DiscordMessage
    /// Discord's actual message flags, including unknown bits, when supplied.
    public var flags: UInt64? { message.flags?.rawValue }
    /// Whether Discord made the message ephemeral. Nil means flags were omitted.
    public var isEphemeral: Bool? { message.flags?.contains(.ephemeral) }
}

/// A response failure that does not include credentials, request URLs, or server text.
public enum DiscordInteractionResponseError: Error, Equatable, Sendable {
    /// The response owner shut down or the capability is no longer active.
    case unavailable
    /// The local response owner reached its bounded capacity.
    case overloaded
    /// No callback can be started within the local acknowledgment deadline.
    case acknowledgmentDeadlineExceeded
    /// The local interaction token lifetime elapsed.
    case tokenExpired
    /// Discord rejected the interaction or webhook credential, or the credential could not be used.
    case invalidCredential
    /// The command has not been acknowledged.
    case notAcknowledged
    /// Another initial response is in progress.
    case acknowledgmentInFlight
    /// A previous initial response received HTTP success.
    case alreadyAcknowledged
    /// An original response edit or deletion is in progress.
    case originalMutationInFlight
    /// Follow-up creation requires a known completed original response after deferral.
    case originalNotCompleted
    /// Completing a deferred response with the text API requires nonempty text.
    case deferredReplyRequiresText
    /// The text is empty or exceeds Discord's 2,000 character limit.
    case invalidText
    /// Choices did not match the focused option type or exceeded Discord's limits.
    case invalidChoices
    /// The request body could not be encoded.
    case encodingFailed
    /// Discord reported that no further follow-ups can be created.
    case followUpLimitReached
    /// Confirmed, pending, or possibly transmitted writes occupy the local follow-up budget.
    case followUpCapacityReached
    /// The request did not reach the transport's point of possible transmission.
    case notSent
    /// Discord rate-limited the request and no further retry was possible.
    case rateLimited(retryAfter: Double?, scope: DiscordRateLimitScope?)
    /// Discord definitively rejected the request.
    case rejected(statusCode: Int, code: Int?)
    /// The request may have taken effect. Do not repeat a non-idempotent operation blindly.
    case outcomeUnknown(statusCode: Int?, code: Int?)
    /// HTTP reported success, but the expected message or callback body was absent or invalid.
    case responseDecodingFailed
}

/// A response capability for a slash, user, or message command.
///
/// Copies share one acknowledgment state. Initial replies and deferrals are mutually exclusive.
/// The capability is valid only for its interaction and cannot outlive the response owner.
public struct DiscordCommandResponder: Sendable {
    private let runtime: InteractionResponseRuntime
    private let reference: InteractionResponseReference

    init(runtime: InteractionResponseRuntime, reference: InteractionResponseReference) {
        self.runtime = runtime
        self.reference = reference
    }

    /// Acknowledges the command with text and returns the resulting message.
    ///
    /// An accepted reply stays acknowledged if decoding fails. Use ``original()``
    /// to retrieve it instead of replying again.
    public func reply(
        _ text: String, visibility: DiscordInteractionVisibility = .channel, allowedMentions: Set<DiscordMentionType> = []
    ) async throws -> DiscordInteractionResponseMessage {
        let data = try InteractionTextBody(text, visibility: visibility, allowedMentions: allowedMentions)
        return try await sendReply(data)
    }

    /// Acknowledges the command with text, rich embeds, or both. Does not upload files.
    ///
    /// Mentions are disabled by default. An accepted reply stays acknowledged if decoding fails.
    public func replyWithMessage(
        _ message: DiscordMessageCreate, visibility: DiscordInteractionVisibility = .channel
    ) async throws -> DiscordInteractionResponseMessage {
        let data = message.payload(flags: visibility.flags)
        try data.validate()
        return try await sendReply(data)
    }

    private func sendReply(_ data: some Encodable) async throws -> DiscordInteractionResponseMessage {
        let body = try interactionJSON(InteractionCallback(type: 4, data: data))
        return try await runtime.acknowledge(reference, kind: .reply, body: body).decodedMessage()
    }

    /// Acknowledges the command with a loading state. Complete it by editing the original.
    public func deferReply(visibility: DiscordInteractionVisibility = .channel) async throws {
        let data = visibility.flags.map(InteractionDeferBody.init(flags:))
        let body = try interactionJSON(InteractionCallback(type: 5, data: data))
        _ = try await runtime.acknowledge(reference, kind: .deferReply, body: body)
    }

    /// Retrieves the original response, including when the initial reply's outcome is unknown.
    ///
    /// A successful lookup does not prove which initial payload Discord accepted.
    public func original() async throws -> DiscordInteractionResponseMessage {
        try await runtime.webhook(reference, route: .original(.get)).decodedMessage()
    }

    /// Edits the original response without changing its visibility.
    ///
    /// After deferral, supply nonempty text to complete the loading message before creating follow-ups.
    public func editOriginal(_ edit: DiscordMessageEdit) async throws -> DiscordInteractionResponseMessage {
        try await sendOriginalEdit(.init(edit: edit, embeds: .omitted))
    }

    /// Edits the original response and its complete embed list without changing visibility.
    ///
    /// Use `.omitted` to leave embeds unchanged or `.value([])` to clear them. After deferral,
    /// the edit must supply nonempty text or at least one embed before follow-ups can be created.
    /// Discord determines whether the resulting message is valid.
    public func editOriginalMessage(
        _ edit: DiscordMessageEdit = .init(), embeds: DiscordMessageEditField<[DiscordOutboundEmbed]>
    ) async throws -> DiscordInteractionResponseMessage {
        do {
            return try await sendOriginalEdit(.init(edit: edit, embeds: embeds))
        } catch DiscordInteractionResponseError.deferredReplyRequiresText {
            throw DiscordMessageContentError.empty
        }
    }

    private func sendOriginalEdit(_ payload: DiscordMessageEdit.Payload) async throws -> DiscordInteractionResponseMessage {
        try payload.validate()
        return try await runtime.webhook(
            reference, route: .original(.edit), body: try interactionJSON(payload),
            suppliesMessageContent: payload.suppliesMessageContent
        ).decodedMessage()
    }

    /// Deletes the original response, including an ephemeral original.
    public func deleteOriginal() async throws {
        _ = try await runtime.webhook(reference, route: .original(.delete))
    }

    /// Sends a follow-up message. A deferred original must be completed first.
    ///
    /// Silicord does not retry a POST that may already have created the message.
    public func createFollowUp(
        _ text: String, visibility: DiscordInteractionVisibility = .channel, allowedMentions: Set<DiscordMentionType> = []
    ) async throws -> DiscordInteractionResponseMessage {
        let body = try interactionJSON(InteractionTextBody(text, visibility: visibility, allowedMentions: allowedMentions))
        return try await runtime.webhook(reference, route: .createFollowUp, body: body).decodedMessage()
    }

    /// Sends a follow-up with text, rich embeds, or both. Does not upload files.
    ///
    /// A deferred original must be completed first. Silicord does not retry a POST
    /// that may already have created the message.
    public func createFollowUpMessage(
        _ message: DiscordMessageCreate, visibility: DiscordInteractionVisibility = .channel
    ) async throws -> DiscordInteractionResponseMessage {
        let payload = message.payload(flags: visibility.flags)
        try payload.validate()
        return try await runtime.webhook(reference, route: .createFollowUp, body: try interactionJSON(payload)).decodedMessage()
    }

    /// Retrieves a follow-up by the ID returned when Discord created it.
    public func followUp(_ id: MessageID) async throws -> DiscordInteractionResponseMessage {
        try await runtime.webhook(reference, route: .followUp(id, .get)).decodedMessage()
    }

    /// Edits a follow-up without changing its visibility.
    public func editFollowUp(_ id: MessageID, with edit: DiscordMessageEdit) async throws -> DiscordInteractionResponseMessage {
        try await editFollowUpMessage(id, with: edit, embeds: .omitted)
    }

    /// Edits a follow-up and its complete embed list without changing visibility.
    ///
    /// Use `.omitted` to leave embeds unchanged or `.value([])` to clear them.
    /// Discord determines whether the resulting message is valid.
    public func editFollowUpMessage(
        _ id: MessageID, with edit: DiscordMessageEdit = .init(), embeds: DiscordMessageEditField<[DiscordOutboundEmbed]>
    ) async throws -> DiscordInteractionResponseMessage {
        let payload = DiscordMessageEdit.Payload(edit: edit, embeds: embeds)
        try payload.validate()
        return try await runtime.webhook(reference, route: .followUp(id, .edit), body: try interactionJSON(payload)).decodedMessage()
    }

    /// Deletes a follow-up, including an ephemeral one.
    public func deleteFollowUp(_ id: MessageID) async throws {
        _ = try await runtime.webhook(reference, route: .followUp(id, .delete))
    }
}

/// Choices for the option that is currently being autocompleted.
public enum DiscordAutocompleteChoices: Sendable {
    /// Acknowledge without suggestions, including for an option whose type is unknown.
    case empty
    /// Suggestions for a string option.
    case strings([DiscordCommandChoice<String>])
    /// Exact integer suggestions for an integer option.
    case integers([DiscordCommandChoice<Int64>])
    /// Numeric suggestions for a number option.
    case numbers([DiscordCommandChoice<Double>])

    func body(for focused: DiscordApplicationCommandOption.Kind?) throws -> InteractionChoicesBody {
        switch self {
        case .empty:
            return InteractionChoicesBody(choices: [])
        case .strings(let choices) where focused == .string:
            return try Self.encode(choices, value: CommandOptionWrite.ChoiceValue.string)
        case .integers(let choices) where focused == .integer:
            return try Self.encode(choices, value: CommandOptionWrite.ChoiceValue.integer)
        case .numbers(let choices) where focused == .number:
            return try Self.encode(choices, value: CommandOptionWrite.ChoiceValue.number)
        default:
            throw DiscordInteractionResponseError.invalidChoices
        }
    }

    private static func encode<Value>(
        _ choices: [DiscordCommandChoice<Value>], value: (Value) -> CommandOptionWrite.ChoiceValue
    ) throws -> InteractionChoicesBody {
        guard choices.count <= 25 else { throw DiscordInteractionResponseError.invalidChoices }
        do {
            return InteractionChoicesBody(choices: try choices.map { try .init(name: $0.name, value: value($0.value)) })
        } catch {
            throw DiscordInteractionResponseError.invalidChoices
        }
    }
}

/// A choice-only response capability for an autocomplete interaction.
public struct DiscordAutocompleteResponder: Sendable {
    private let runtime: InteractionResponseRuntime
    private let reference: InteractionResponseReference
    private let focused: DiscordApplicationCommandOption.Kind?

    init(runtime: InteractionResponseRuntime, reference: InteractionResponseReference, focused: DiscordApplicationCommandOption.Kind?) {
        self.runtime = runtime
        self.reference = reference
        self.focused = focused
    }

    /// Acknowledges the interaction with up to 25 choices of the focused option's type.
    public func respond(with choices: DiscordAutocompleteChoices) async throws {
        let body = try interactionJSON(InteractionCallback(type: 8, data: choices.body(for: focused)))
        _ = try await runtime.acknowledge(reference, kind: .autocomplete, body: body)
    }
}
