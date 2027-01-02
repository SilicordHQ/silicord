import Foundation

/// A single position in a channel's message history.
public enum DiscordMessageCursor: Sendable {
    /// Fetch messages older than this ID.
    case before(MessageID)
    /// Fetch messages newer than this ID.
    case after(MessageID)
    /// Fetch messages around this ID.
    case around(MessageID)

    var queryItem: URLQueryItem {
        switch self {
        case .before(let id): URLQueryItem(name: "before", value: id.description)
        case .after(let id): URLQueryItem(name: "after", value: id.description)
        case .around(let id): URLQueryItem(name: "around", value: id.description)
        }
    }
}

/// The three wire states of an optional, nullable message edit field.
public enum DiscordMessageEditField<Value: Sendable>: Sendable {
    /// Do not send this key. Discord applies the field's omission behavior.
    case omitted
    /// Send a JSON null.
    case null
    /// Send the supplied value, including an empty string or array.
    case value(Value)

    fileprivate func encode<Key: CodingKey, Encoded: Encodable>(
        into fields: inout KeyedEncodingContainer<Key>, forKey key: Key, transform: (Value) -> Encoded
    ) throws {
        switch self {
        case .omitted: break
        case .null: try fields.encodeNil(forKey: key)
        case .value(let value): try fields.encode(transform(value), forKey: key)
        }
    }
}

/// A JSON message edit for text and existing attachments.
public struct DiscordMessageEdit: Encodable, Sendable {
    /// Text to replace or clear. Omission leaves the text unchanged.
    public let content: DiscordMessageEditField<String>
    /// Mention categories Discord may parse. An empty set disables all parsing.
    ///
    /// Use omission or null only if you intend to defer to Discord's defaults.
    /// Discord does not inherit the mention policy used to create the message.
    public let allowedMentions: DiscordMessageEditField<Set<DiscordMentionType>>
    /// The complete list of attachment IDs to retain. Omit to leave attachments
    /// unchanged; send an empty array to explicitly remove them all.
    public let retainedAttachments: DiscordMessageEditField<[AttachmentID]>

    /// Creates an edit that leaves text and attachments unchanged unless supplied.
    /// Mention parsing is disabled by default.
    public init(
        content: DiscordMessageEditField<String> = .omitted,
        allowedMentions: DiscordMessageEditField<Set<DiscordMentionType>> = .value([]),
        retainedAttachments: DiscordMessageEditField<[AttachmentID]> = .omitted
    ) {
        self.content = content
        self.allowedMentions = allowedMentions
        self.retainedAttachments = retainedAttachments
    }

    private enum CodingKeys: String, CodingKey {
        case content, embeds, attachments
        case allowedMentions = "allowed_mentions"
    }

    private struct RetainedAttachment: Encodable {
        let id: AttachmentID
    }

    /// Encodes the supplied fields using Discord's JSON edit format.
    public func encode(to encoder: any Encoder) throws {
        try Payload(edit: self, embeds: .omitted).encode(to: encoder)
    }

    struct Payload: Encodable {
        let edit: DiscordMessageEdit
        let embeds: DiscordMessageEditField<[DiscordOutboundEmbed]>

        var suppliesMessageContent: Bool {
            if case .value(let content) = edit.content, !content.isEmpty { return true }
            if case .value(let embeds) = embeds, !embeds.isEmpty { return true }
            return false
        }

        func encode(to encoder: any Encoder) throws {
            var fields = encoder.container(keyedBy: CodingKeys.self)
            try edit.content.encode(into: &fields, forKey: .content) { $0 }
            try edit.allowedMentions.encode(into: &fields, forKey: .allowedMentions, transform: DiscordMentionPolicy.init)
            try edit.retainedAttachments.encode(into: &fields, forKey: .attachments) { ids in
                ids.map { RetainedAttachment(id: $0) }
            }
            try embeds.encode(into: &fields, forKey: .embeds) { $0 }
        }

        func validate() throws {
            if case .value(let content) = edit.content {
                try validateMessageContentLength(content)
            }
            if case .value(let embeds) = embeds {
                try DiscordOutboundEmbed.validate(embeds)
            }
        }
    }
}

struct DiscordMentionPolicy: Encodable, Sendable {
    let parse: [DiscordMentionType]

    init(_ categories: Set<DiscordMentionType>) {
        parse = categories.sorted { $0.rawValue < $1.rawValue }
    }
}

/// A JSON request to create a message with text, rich embeds, or both.
public struct DiscordMessageCreate: Encodable, Sendable {
    /// Optional text of at most 2,000 Unicode scalars. Omit for an embed-only message.
    public let content: String?
    /// Rich embeds to display, subject to Discord's per-message limits. An empty array is omitted.
    public let embeds: [DiscordOutboundEmbed]
    /// Mention categories Discord may parse. An empty set disables all parsing.
    public let allowedMentions: Set<DiscordMentionType>

    /// Supplies the message text and embeds. Mention parsing is disabled by default.
    public init(content: String? = nil, embeds: [DiscordOutboundEmbed] = [], allowedMentions: Set<DiscordMentionType> = []) {
        self.content = content
        self.embeds = embeds
        self.allowedMentions = allowedMentions
    }

    /// Validates and encodes the supplied fields using Discord's JSON create format.
    public func encode(to encoder: any Encoder) throws {
        let payload = payload()
        try payload.validate()
        try payload.encode(to: encoder)
    }

    func payload(flags: UInt64? = nil) -> CreateMessagePayload {
        CreateMessagePayload(content: content, embeds: embeds, allowedMentions: allowedMentions, flags: flags)
    }
}

struct CreateMessagePayload: Encodable, Sendable {
    private let content: String?
    private let embeds: [DiscordOutboundEmbed]?
    private let allowedMentions: DiscordMentionPolicy
    private let flags: UInt64?

    init(content: String?, embeds: [DiscordOutboundEmbed] = [], allowedMentions: Set<DiscordMentionType>, flags: UInt64? = nil) {
        self.content = content
        self.embeds = embeds.isEmpty ? nil : embeds
        self.allowedMentions = DiscordMentionPolicy(allowedMentions)
        self.flags = flags
    }

    private enum CodingKeys: String, CodingKey {
        case content, embeds, flags
        case allowedMentions = "allowed_mentions"
    }

    func validate() throws {
        guard content?.isEmpty == false || embeds != nil else { throw DiscordMessageContentError.empty }
        if let content {
            try validateMessageContentLength(content)
        }
        if let embeds {
            try DiscordOutboundEmbed.validate(embeds)
        }
    }
}

private func validateMessageContentLength(_ content: String) throws {
    guard content.unicodeScalars.dropFirst(2_000).isEmpty else { throw DiscordMessageContentError.tooLong }
}

/// A local validation failure for a message operation.
public enum DiscordMessageRequestError: Error, Equatable, Sendable {
    /// A message page limit must be in 1...100.
    case invalidMessageLimit
    /// A pin page limit must be in 1...50.
    case invalidPinLimit
    /// A bulk deletion must contain 2...100 message IDs.
    case invalidBulkDeleteCount
    /// A bulk deletion must not repeat any message ID.
    case duplicateMessageIDs
    /// A message was created more than two weeks before the local time.
    case messageTooOld
    /// An audit-log reason must contain 1...512 characters before URL encoding.
    case invalidAuditLogReason
}

struct BulkDeleteMessagesPayload: Encodable {
    let messages: [MessageID]

    init(_ messages: [MessageID], now: Date) throws {
        guard (2...100).contains(messages.count) else { throw DiscordMessageRequestError.invalidBulkDeleteCount }
        guard Set(messages).count == messages.count else { throw DiscordMessageRequestError.duplicateMessageIDs }
        let cutoff = now.addingTimeInterval(-14 * 24 * 60 * 60)
        guard messages.allSatisfy({ $0.creationDate >= cutoff }) else {
            throw DiscordMessageRequestError.messageTooOld
        }
        self.messages = messages
    }
}
