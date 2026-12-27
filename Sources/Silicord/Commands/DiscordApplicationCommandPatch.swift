/// The wire states of an optional and nullable application command field.
public enum DiscordCommandField<Value: Equatable & Sendable>: Equatable, Sendable {
    /// Do not send the key, or Discord did not return it.
    case omitted
    /// Send or represent explicit JSON null.
    case null
    /// Send or represent the supplied value, including an empty collection.
    case value(Value)

    var suppliedValue: Value? {
        if case .value(let value) = self { return value }
        return nil
    }

    func encode<Key: CodingKey>(into fields: inout KeyedEncodingContainer<Key>, forKey key: Key) throws
    where Value: Encodable {
        switch self {
        case .omitted: break
        case .null: try fields.encodeNil(forKey: key)
        case .value(let value): try fields.encode(value, forKey: key)
        }
    }

    init<Key: CodingKey>(from fields: KeyedDecodingContainer<Key>, forKey key: Key) throws where Value: Decodable {
        if !fields.contains(key) {
            self = .omitted
        } else if try fields.decodeNil(forKey: key) {
            self = .null
        } else {
            self = .value(try fields.decode(Value.self, forKey: key))
        }
    }
}

/// A lossless decimal Discord permission bitset, without a fixed numeric width.
public struct DiscordPermissionBits: LosslessStringConvertible, Codable, Hashable, Sendable {
    /// The decimal digits exactly as supplied, without conversion to a fixed-width integer.
    public let description: String

    /// Accepts nonempty ASCII decimal digits. Rejects signs, whitespace, and non-decimal characters.
    public init?(_ description: String) {
        guard !description.isEmpty, description.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        self.description = description
    }

    /// Decodes the decimal string representation used by Discord.
    public init(from decoder: any Decoder) throws {
        let field = try decoder.singleValueContainer()
        guard let bits = Self(try field.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Expected a decimal permission bitset.")
        }
        self = bits
    }

    /// Encodes the bitset as a decimal string, not a JSON number.
    public func encode(to encoder: any Encoder) throws {
        var field = encoder.singleValueContainer()
        try field.encode(description)
    }
}

/// A partial edit to an existing command. Supply its current kind, not a new kind.
///
/// Nil leaves a non-nullable field unchanged. Nullable fields distinguish omission,
/// clearing with null, and supplying a replacement. Discord validates the result
/// against fields not included here; editing does not fetch the command first.
public struct DiscordApplicationCommandPatch: Sendable {
    /// The existing command kind and the kind-specific fields to edit.
    public enum Kind: Sendable {
        /// Changes to slash-only fields. `.arguments([])` clears the options.
        case chatInput(
            description: String? = nil, descriptionLocalizations: DiscordCommandField<[String: String]> = .omitted,
            options: DiscordCommandOptions? = nil
        )
        /// A user context menu command; only shared fields may change.
        case user
        /// A message context menu command; only shared fields may change.
        case message
    }

    /// The existing command kind and any changes specific to it.
    public let kind: Kind
    /// The replacement canonical name, if supplied.
    public let name: String?
    /// The entire replacement localization dictionary, or null to clear it.
    public let nameLocalizations: DiscordCommandField<[String: String]>
    /// The default member permissions, or null to clear the requirement.
    public let defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits>
    /// The replacement supported installations. Only sent on global writes.
    public let installationTypes: [DiscordCommandInstallation]?
    /// The replacement supported invocation surfaces. Only sent on global writes.
    public let contexts: [DiscordCommandContext]?
    /// The replacement age-restriction setting.
    public let isAgeRestricted: Bool?

    /// Creates a partial edit. The command's kind is not sent to Discord.
    public init(
        _ kind: Kind, name: String? = nil, nameLocalizations: DiscordCommandField<[String: String]> = .omitted,
        defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits> = .omitted,
        installationTypes: [DiscordCommandInstallation]? = nil, contexts: [DiscordCommandContext]? = nil,
        isAgeRestricted: Bool? = nil
    ) {
        self.kind = kind
        self.name = name
        self.nameLocalizations = nameLocalizations
        self.defaultMemberPermissions = defaultMemberPermissions
        self.installationTypes = installationTypes
        self.contexts = contexts
        self.isAgeRestricted = isAgeRestricted
    }
}
