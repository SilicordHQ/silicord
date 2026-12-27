/// A command returned by Discord, including its server-assigned identity and revision.
public struct DiscordApplicationCommand: Decodable, Equatable, Sendable {
    /// Command kinds known to the library. Activity entry points are read-only here.
    public enum Kind: Int, Sendable {
        /// A slash command.
        case chatInput = 1
        /// A user context menu command.
        case user = 2
        /// A message context menu command.
        case message = 3
        /// An Activity entry point.
        case primaryEntryPoint = 4
    }

    /// The registered command's ID.
    public let id: ApplicationCommandID
    /// The owning application.
    public let applicationID: ApplicationID
    /// The registration guild. Nil denotes global scope.
    public let guildID: GuildID?
    /// Discord's revision identifier.
    public let version: ApplicationCommandVersion
    /// The wire type, including unknown values. Omission defaults to chat input.
    public let type: Int
    /// The recognized kind, if any.
    public var kind: Kind? { Kind(rawValue: type) }
    /// The canonical command name.
    public let name: String
    /// The default description, empty for context menu commands.
    public let description: String
    /// Full name localization dictionary, when returned.
    public let nameLocalizations: DiscordCommandField<[String: String]>
    /// Full description localization dictionary, when returned.
    public let descriptionLocalizations: DiscordCommandField<[String: String]>
    /// The name localized for the request, when returned instead of the dictionary.
    public let localizedName: String?
    /// The description localized for the request, when returned instead of the dictionary.
    public let localizedDescription: String?
    /// The returned option tree, including any option types not yet recognized.
    public let options: [DiscordApplicationCommandOption]?
    /// The default member bitset as returned by Discord.
    public let defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits>
    /// Numeric installation types. Unknown codes are preserved.
    public let installationTypes: [Int]?
    /// Numeric invocation contexts. Unknown codes are preserved.
    public let contexts: DiscordCommandField<[Int]>
    /// Discord's age restriction setting, when returned.
    public let isAgeRestricted: Bool?
    /// The numeric Activity entry point handler, when returned.
    public let handler: Int?

    private enum CodingKeys: String, CodingKey {
        case id, version, type, name, description, options, contexts, handler
        case applicationID = "application_id"
        case guildID = "guild_id"
        case nameLocalizations = "name_localizations"
        case descriptionLocalizations = "description_localizations"
        case localizedName = "name_localized"
        case localizedDescription = "description_localized"
        case defaultMemberPermissions = "default_member_permissions"
        case installationTypes = "integration_types"
        case isAgeRestricted = "nsfw"
    }

    /// Decodes a command record without applying request validation to Discord's data.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(ApplicationCommandID.self, forKey: .id)
        applicationID = try fields.decode(ApplicationID.self, forKey: .applicationID)
        guildID = try fields.decodeIfPresent(GuildID.self, forKey: .guildID)
        version = try fields.decode(ApplicationCommandVersion.self, forKey: .version)
        type = if fields.contains(.type) { try fields.decode(Int.self, forKey: .type) } else { Kind.chatInput.rawValue }
        name = try fields.decode(String.self, forKey: .name)
        description = try fields.decode(String.self, forKey: .description)
        nameLocalizations = try .init(from: fields, forKey: .nameLocalizations)
        descriptionLocalizations = try .init(from: fields, forKey: .descriptionLocalizations)
        localizedName = try fields.decodeIfPresent(String.self, forKey: .localizedName)
        localizedDescription = try fields.decodeIfPresent(String.self, forKey: .localizedDescription)
        options = try fields.decodeIfPresent([DiscordApplicationCommandOption].self, forKey: .options)
        defaultMemberPermissions = try .init(from: fields, forKey: .defaultMemberPermissions)
        installationTypes = try fields.decodeIfPresent([Int].self, forKey: .installationTypes)
        contexts = try .init(from: fields, forKey: .contexts)
        isAgeRestricted = try fields.decodeIfPresent(Bool.self, forKey: .isAgeRestricted)
        handler = try fields.decodeIfPresent(Int.self, forKey: .handler)
    }
}

/// An option in a returned command's tree. Its fields are not writable definitions.
public struct DiscordApplicationCommandOption: Decodable, Equatable, Sendable {
    /// Discord's documented option types.
    public enum Kind: Int, Sendable {
        /// A subcommand.
        case subcommand = 1
        /// A group of subcommands.
        case subcommandGroup = 2
        /// A string value.
        case string = 3
        /// An integer value.
        case integer = 4
        /// A Boolean value.
        case boolean = 5
        /// A user.
        case user = 6
        /// A channel.
        case channel = 7
        /// A role.
        case role = 8
        /// A user or role.
        case mentionable = 9
        /// A number.
        case number = 10
        /// An attachment.
        case attachment = 11
    }

    /// The raw option type. Unknown values are preserved.
    public let type: Int
    /// The recognized option kind, if any.
    public var kind: Kind? { Kind(rawValue: type) }
    /// The canonical option name.
    public let name: String
    /// The canonical option description.
    public let description: String
    /// Full name localization dictionary, when returned.
    public let nameLocalizations: DiscordCommandField<[String: String]>
    /// Full description localization dictionary, when returned.
    public let descriptionLocalizations: DiscordCommandField<[String: String]>
    /// The name localized for the request, when returned.
    public let localizedName: String?
    /// The description localized for the request, when returned.
    public let localizedDescription: String?
    /// Whether the option is required, when Discord sends the field.
    public let isRequired: Bool?
    /// Static choices, when supplied.
    public let choices: [DiscordApplicationCommandChoice]?
    /// Nested options, when supplied.
    public let options: [DiscordApplicationCommandOption]?
    /// Numeric channel filters, including unrecognized codes.
    public let channelTypes: [Int]?
    /// The minimum accepted numeric value, when set.
    public let minValue: Double?
    /// The maximum accepted numeric value, when set.
    public let maxValue: Double?
    /// The minimum accepted text length, when set.
    public let minLength: Int?
    /// The maximum accepted text length, when set.
    public let maxLength: Int?
    /// Whether the option requests autocomplete, when Discord sends the field.
    public let autocomplete: Bool?
    /// The file groups and extensions returned for an attachment option.
    public let fileTypes: [String]?

    private enum CodingKeys: String, CodingKey {
        case type, name, description, choices, options, autocomplete
        case nameLocalizations = "name_localizations"
        case descriptionLocalizations = "description_localizations"
        case localizedName = "name_localized"
        case localizedDescription = "description_localized"
        case isRequired = "required"
        case channelTypes = "channel_types"
        case minValue = "min_value"
        case maxValue = "max_value"
        case minLength = "min_length"
        case maxLength = "max_length"
        case fileTypes = "file_types"
    }

    /// Decodes the supplied fields and retains the numeric type even when it is unknown.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        type = try fields.decode(Int.self, forKey: .type)
        name = try fields.decode(String.self, forKey: .name)
        description = try fields.decode(String.self, forKey: .description)
        nameLocalizations = try .init(from: fields, forKey: .nameLocalizations)
        descriptionLocalizations = try .init(from: fields, forKey: .descriptionLocalizations)
        localizedName = try fields.decodeIfPresent(String.self, forKey: .localizedName)
        localizedDescription = try fields.decodeIfPresent(String.self, forKey: .localizedDescription)
        isRequired = try fields.decodeIfPresent(Bool.self, forKey: .isRequired)
        if fields.contains(.choices), try !fields.decodeNil(forKey: .choices) {
            var choices = try fields.nestedUnkeyedContainer(forKey: .choices)
            let optionKind = Kind(rawValue: type)
            var values: [DiscordApplicationCommandChoice] = []
            while !choices.isAtEnd {
                values.append(try DiscordApplicationCommandChoice(from: choices.superDecoder(), kind: optionKind))
            }
            self.choices = values
        } else {
            choices = nil
        }
        options = try fields.decodeIfPresent([DiscordApplicationCommandOption].self, forKey: .options)
        channelTypes = try fields.decodeIfPresent([Int].self, forKey: .channelTypes)
        minValue = try fields.decodeIfPresent(Double.self, forKey: .minValue)
        maxValue = try fields.decodeIfPresent(Double.self, forKey: .maxValue)
        minLength = try fields.decodeIfPresent(Int.self, forKey: .minLength)
        maxLength = try fields.decodeIfPresent(Int.self, forKey: .maxLength)
        autocomplete = try fields.decodeIfPresent(Bool.self, forKey: .autocomplete)
        fileTypes = try fields.decodeIfPresent([String].self, forKey: .fileTypes)
    }
}

/// A static choice returned in a command option.
public struct DiscordApplicationCommandChoice: Equatable, Sendable {
    /// A documented static choice value.
    public enum Value: Equatable, Sendable {
        /// A string option value.
        case string(String)
        /// An integer option value.
        case integer(Int64)
        /// A number option value, even when mathematically integral.
        case number(Double)
    }

    /// The default display label.
    public let name: String
    /// The display label's full localization dictionary, when returned.
    public let nameLocalizations: DiscordCommandField<[String: String]>
    /// The label localized for the request, when returned.
    public let localizedName: String?
    /// The choice value decoded according to the containing option.
    public let value: Value

    private enum CodingKeys: String, CodingKey {
        case name, value
        case nameLocalizations = "name_localizations"
        case localizedName = "name_localized"
    }

    init(from decoder: any Decoder, kind: DiscordApplicationCommandOption.Kind?) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        name = try fields.decode(String.self, forKey: .name)
        nameLocalizations = try .init(from: fields, forKey: .nameLocalizations)
        localizedName = try fields.decodeIfPresent(String.self, forKey: .localizedName)
        switch kind {
        case .string: value = .string(try fields.decode(String.self, forKey: .value))
        case .integer: value = .integer(try fields.decode(Int64.self, forKey: .value))
        case .number: value = .number(try fields.decode(Double.self, forKey: .value))
        default:
            if let string = try? fields.decode(String.self, forKey: .value) {
                value = .string(string)
            } else if let integer = try? fields.decode(Int64.self, forKey: .value) {
                value = .integer(integer)
            } else {
                value = .number(try fields.decode(Double.self, forKey: .value))
            }
        }
    }
}
