import Foundation

/// An argument or selected branch sent with a command or autocomplete interaction.
public struct DiscordInteractionOption: Equatable, Sendable {
    /// The wire value interpreted according to the option's declared type.
    public enum Value: Equatable, Sendable {
        /// The selected subcommand's arguments.
        case subcommand([DiscordInteractionOption])
        /// The selected group and its subcommand.
        case subcommandGroup([DiscordInteractionOption])
        /// Text, which can be incomplete during autocomplete.
        case string(String)
        /// An exact integer in Discord's safe integer range.
        case integer(Int64)
        /// A finite Discord number.
        case number(Double)
        /// A Boolean.
        case boolean(Bool)
        /// A user ID, whether or not Discord resolved it.
        case user(UserID)
        /// A channel ID, whether or not Discord resolved it.
        case channel(ChannelID)
        /// A role ID, whether or not Discord resolved it.
        case role(RoleID)
        /// A user or role ID. Consult resolved data to distinguish them.
        case mentionable(MentionableID)
        /// An attachment ID, whether or not Discord resolved it.
        case attachment(AttachmentID)
        /// An unrecognized type code. The value is not interpreted or retained.
        case unsupported(type: Int)
    }

    /// The canonical parameter, subcommand, or group name.
    public let name: String
    /// The original numeric option type, including unknown values.
    public let type: Int
    /// The known option type, if recognized.
    public var kind: DiscordApplicationCommandOption.Kind? { .init(rawValue: type) }
    /// The supplied argument or selected branch.
    public let value: Value
    /// Whether this option is the currently edited autocomplete argument.
    public let isFocused: Bool

    private enum Key: String, CodingKey { case name, type, value, options, focused }

    private enum Position {
        case root, group, subcommand
    }

    static func decodeList<Key: CodingKey>(
        from fields: KeyedDecodingContainer<Key>, forKey key: Key
    ) throws -> [Self] {
        guard fields.contains(key) else { return [] }
        return try decodeList(fields.nestedUnkeyedContainer(forKey: key), position: .root)
    }

    private static func decodeList(_ container: any UnkeyedDecodingContainer, position: Position) throws -> [Self] {
        var container = container
        var options: [Self] = []
        while !container.isAtEnd {
            options.append(try Self(from: container.superDecoder(), position: position))
        }
        return options
    }

    private init(from decoder: any Decoder, position: Position) throws {
        let fields = try decoder.container(keyedBy: Key.self)
        name = try fields.decode(String.self, forKey: .name)
        type = try fields.decode(InteractionInteger.self, forKey: .type).code
        isFocused = fields.contains(.focused) ? try fields.decode(Bool.self, forKey: .focused) : false
        let hasValue = fields.contains(.value)
        let hasOptions = fields.contains(.options)
        guard !(hasValue && hasOptions) else { throw InteractionBodyError.malformed }

        guard let kind = DiscordApplicationCommandOption.Kind(rawValue: type) else {
            value = .unsupported(type: type)
            return
        }
        let isBranch = kind == .subcommand || kind == .subcommandGroup
        if !isBranch {
            guard !hasOptions, position != .group,
                  !isFocused || kind == .string || kind == .integer || kind == .number else {
                throw InteractionBodyError.malformed
            }
        }

        switch kind {
        case .subcommand, .subcommandGroup:
            let isGroup = kind == .subcommandGroup
            guard !hasValue, !isFocused, position != .subcommand, !isGroup || position == .root else {
                throw InteractionBodyError.malformed
            }
            let children: [Self] = hasOptions
                ? try Self.decodeList(fields.nestedUnkeyedContainer(forKey: .options), position: isGroup ? .group : .subcommand)
                : []
            value = isGroup ? .subcommandGroup(children) : .subcommand(children)
        case .string: value = .string(try fields.decode(String.self, forKey: .value))
        case .integer:
            let integer = try fields.decode(InteractionInteger.self, forKey: .value).value
            guard CommandOptionRange.integer.contains(integer) else {
                throw InteractionBodyError.malformed
            }
            value = .integer(integer)
        case .number:
            let number = try fields.decode(Double.self, forKey: .value)
            guard CommandOptionRange.number.contains(number) else {
                throw InteractionBodyError.malformed
            }
            value = .number(number)
        case .boolean: value = .boolean(try fields.decode(Bool.self, forKey: .value))
        case .user: value = .user(try fields.decode(UserID.self, forKey: .value))
        case .channel: value = .channel(try fields.decode(ChannelID.self, forKey: .value))
        case .role: value = .role(try fields.decode(RoleID.self, forKey: .value))
        case .mentionable: value = .mentionable(try fields.decode(MentionableID.self, forKey: .value))
        case .attachment: value = .attachment(try fields.decode(AttachmentID.self, forKey: .value))
        }
    }

    static func findFocused(in options: [Self], result: inout Self?) throws {
        for option in options {
            if option.isFocused {
                guard result == nil else { throw InteractionBodyError.malformed }
                result = option
            }
            switch option.value {
            case .subcommand(let children), .subcommandGroup(let children):
                try findFocused(in: children, result: &result)
            default:
                break
            }
        }
    }
}

enum InteractionBodyError: Error {
    case malformed
}

struct InteractionInteger: Decodable {
    let value: Int64
    var code: Int { Int(value) }

    init(from decoder: any Decoder) throws {
        let field = try decoder.singleValueContainer()
        let integer = try field.decode(Int64.self)
        // Foundation's integer decoder can round fractional JSON numbers before converting them.
        guard try field.decode(Decimal.self) == Decimal(integer) else {
            throw InteractionBodyError.malformed
        }
        value = integer
    }
}
