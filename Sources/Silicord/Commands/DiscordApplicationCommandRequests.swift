import Foundation

/// A command request rejected locally before contacting Discord.
public enum DiscordApplicationCommandValidationError: Error, Equatable, Sendable {
    /// A base or localized name violates the applicable command, option, or choice rules.
    case invalidName
    /// A base or localized description is not 1 to 100 characters.
    case invalidDescription
    /// The localization key is not a documented Discord locale.
    case invalidLocale(String)
    /// A sibling option list exceeds Discord's limit of 25 entries.
    case tooManyOptions
    /// A branch list or a subcommand group has no children.
    case emptyBranch
    /// Two sibling options have the same canonical name.
    case duplicateOptionName
    /// A localized option name conflicts with another option's default or same-locale name.
    case duplicateLocalizedOptionName
    /// A required argument follows an optional argument.
    case requiredOptionAfterOptional
    /// An option has more than 25 choices.
    case tooManyChoices
    /// A supplied string choice value exceeds 100 characters.
    case invalidStringChoice
    /// An integer or number bound or choice is outside the documented range, or the bounds are reversed.
    case invalidNumericRange
    /// String length constraints are out of range or reversed.
    case invalidStringLength
    /// An attachment option has more than ten filters or an extension is not dot-prefixed and nonempty.
    case invalidAttachmentFilters
    /// The known text contribution of a slash command exceeds 8,000 characters.
    case commandTooLarge
    /// Private channel use was requested with explicit installation types that exclude user install.
    case privateChannelRequiresUserInstall
    /// A bulk overwrite contains the same canonical name and type more than once.
    case duplicateCommand
    /// A bulk overwrite exceeds Discord's per-scope count for a supported type.
    case tooManyCommands
}

struct CommandWrite: Encodable {
    let type: Int?
    let name: String?
    let nameLocalizations: DiscordCommandField<[String: String]>
    let description: String?
    let descriptionLocalizations: DiscordCommandField<[String: String]>
    let options: [CommandOptionWrite]?
    let defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits>
    let installationTypes: [DiscordCommandInstallation]?
    let contexts: [DiscordCommandContext]?
    let isAgeRestricted: Bool?

    init(_ definition: DiscordApplicationCommandDefinition, scope: DiscordApplicationCommandScope) throws {
        let kind: DiscordApplicationCommand.Kind
        let details: DiscordCommandText?
        let arguments: DiscordCommandOptions?
        switch definition.kind {
        case .chatInput(let description, let options):
            kind = .chatInput
            details = description
            arguments = options
        case .user:
            kind = .user
            details = nil
            arguments = nil
        case .message:
            kind = .message
            details = nil
            arguments = nil
        }
        try self.init(
            kind: kind, includeType: true, name: definition.name.value,
            nameLocalizations: localizationField(definition.name.localizations), description: details?.value,
            descriptionLocalizations: localizationField(details?.localizations), options: arguments,
            permissions: definition.defaultMemberPermissions, installationTypes: definition.installationTypes,
            contexts: definition.contexts, ageRestricted: definition.isAgeRestricted, scope: scope
        )
    }

    init(_ patch: DiscordApplicationCommandPatch, scope: DiscordApplicationCommandScope) throws {
        let kind: DiscordApplicationCommand.Kind
        let description: String?
        let descriptionLocalizations: DiscordCommandField<[String: String]>
        let options: DiscordCommandOptions?
        switch patch.kind {
        case .chatInput(let text, let translations, let replacement):
            kind = .chatInput
            description = text
            descriptionLocalizations = translations
            options = replacement
        case .user:
            kind = .user
            description = nil
            descriptionLocalizations = .omitted
            options = nil
        case .message:
            kind = .message
            description = nil
            descriptionLocalizations = .omitted
            options = nil
        }
        try self.init(
            kind: kind, includeType: false, name: patch.name, nameLocalizations: patch.nameLocalizations,
            description: description, descriptionLocalizations: descriptionLocalizations, options: options,
            permissions: patch.defaultMemberPermissions, installationTypes: patch.installationTypes,
            contexts: patch.contexts, ageRestricted: patch.isAgeRestricted, scope: scope
        )
    }

    private init(
        kind: DiscordApplicationCommand.Kind, includeType: Bool, name: String?,
        nameLocalizations: DiscordCommandField<[String: String]>, description: String?,
        descriptionLocalizations: DiscordCommandField<[String: String]>, options: DiscordCommandOptions?,
        permissions: DiscordCommandField<DiscordPermissionBits>, installationTypes: [DiscordCommandInstallation]?,
        contexts: [DiscordCommandContext]?, ageRestricted: Bool?, scope: DiscordApplicationCommandScope
    ) throws {
        let nameRule: CommandTextRule = kind == .chatInput ? .slashName : .menuName
        let nameSize = try nameRule.measure(name, localizations: nameLocalizations.suppliedValue)
        let descriptionSize = try CommandTextRule.description.measure(
            description, localizations: descriptionLocalizations.suppliedValue
        )
        let optionWrites = try options.map { try CommandOptionWrite.build($0) }
        if kind == .chatInput {
            let tree = optionWrites?.flatMap(\.flattened) ?? []
            try CommandOptionWrite.validateLocalizedNames(in: tree)
            let total = tree.reduce(nameSize + descriptionSize) { $0 + $1.textContribution }
            guard total <= 8_000 else { throw DiscordApplicationCommandValidationError.commandTooLarge }
        }
        if scope == .global, contexts?.contains(.privateChannel) == true, let installationTypes,
           !installationTypes.contains(.user) {
            throw DiscordApplicationCommandValidationError.privateChannelRequiresUserInstall
        }

        type = includeType ? kind.rawValue : nil
        self.name = name
        self.nameLocalizations = nameLocalizations
        self.description = description
        self.descriptionLocalizations = descriptionLocalizations
        self.options = optionWrites
        defaultMemberPermissions = permissions
        self.installationTypes = scope == .global ? installationTypes : nil
        self.contexts = scope == .global ? contexts : nil
        isAgeRestricted = ageRestricted
    }

    private enum CodingKeys: String, CodingKey {
        case type, name, description, options, contexts
        case nameLocalizations = "name_localizations"
        case descriptionLocalizations = "description_localizations"
        case defaultMemberPermissions = "default_member_permissions"
        case installationTypes = "integration_types"
        case isAgeRestricted = "nsfw"
    }

    func encode(to encoder: any Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encodeIfPresent(type, forKey: .type)
        try fields.encodeIfPresent(name, forKey: .name)
        try fields.encodeIfPresent(description, forKey: .description)
        try fields.encodeIfPresent(options, forKey: .options)
        try nameLocalizations.encode(into: &fields, forKey: .nameLocalizations)
        try descriptionLocalizations.encode(into: &fields, forKey: .descriptionLocalizations)
        try defaultMemberPermissions.encode(into: &fields, forKey: .defaultMemberPermissions)
        try fields.encodeIfPresent(installationTypes, forKey: .installationTypes)
        try fields.encodeIfPresent(contexts, forKey: .contexts)
        try fields.encodeIfPresent(isAgeRestricted, forKey: .isAgeRestricted)
    }
}

private func localizationField(_ localizations: [String: String]?) -> DiscordCommandField<[String: String]> {
    guard let localizations, !localizations.isEmpty else { return .omitted }
    return .value(localizations)
}

struct CommandOptionWrite: Encodable {
    let type: Int
    let name: String
    let description: String
    let nameLocalizations: [String: String]?
    let descriptionLocalizations: [String: String]?
    let required: Bool?
    let textSize: Int
    var options: [Self]?
    var choices: [Choice]?
    var autocomplete: Bool?
    var channelTypes: [Int]?
    var minValue: ChoiceValue?
    var maxValue: ChoiceValue?
    var minLength: Int?
    var maxLength: Int?
    var fileTypes: [String]?

    private enum CodingKeys: String, CodingKey {
        case type, name, description, required, options, choices, autocomplete
        case nameLocalizations = "name_localizations"
        case descriptionLocalizations = "description_localizations"
        case channelTypes = "channel_types"
        case minValue = "min_value"
        case maxValue = "max_value"
        case minLength = "min_length"
        case maxLength = "max_length"
        case fileTypes = "file_types"
    }

    private init(
        _ kind: DiscordApplicationCommandOption.Kind, name: DiscordCommandText, description: DiscordCommandText,
        required: Bool? = nil
    ) throws {
        type = kind.rawValue
        self.name = name.value
        self.description = description.value
        nameLocalizations = name.localizations.isEmpty ? nil : name.localizations
        descriptionLocalizations = description.localizations.isEmpty ? nil : description.localizations
        self.required = required
        textSize = try CommandTextRule.slashName.measure(name.value, localizations: nameLocalizations)
            + CommandTextRule.description.measure(description.value, localizations: descriptionLocalizations)
    }

    var flattened: [Self] { [self] + (options?.flatMap(\.flattened) ?? []) }

    var textContribution: Int {
        textSize + (choices?.reduce(0) { $0 + $1.textSize } ?? 0)
    }

    static func build(_ options: DiscordCommandOptions) throws -> [Self] {
        switch options {
        case .arguments(let arguments): try buildArguments(arguments)
        case .branches(let branches): try siblingOptions(branches, allowEmpty: false) { try buildBranch($0) }
        }
    }

    private static func buildBranch(_ branch: DiscordCommandBranch) throws -> Self {
        switch branch {
        case .subcommand(let subcommand):
            return try buildSubcommand(subcommand)
        case .group(let name, let description, let subcommands):
            var option = try Self(.subcommandGroup, name: name, description: description)
            option.options = try siblingOptions(subcommands, allowEmpty: false, build: buildSubcommand)
            return option
        }
    }

    private static func buildSubcommand(_ subcommand: DiscordSubcommand) throws -> Self {
        var option = try Self(.subcommand, name: subcommand.name, description: subcommand.description)
        option.options = subcommand.arguments.isEmpty ? nil : try buildArguments(subcommand.arguments)
        return option
    }

    private static func buildArguments(_ arguments: [DiscordCommandArgument]) throws -> [Self] {
        var sawOptional = false
        return try siblingOptions(arguments) { argument in
            if argument.isRequired && sawOptional {
                throw DiscordApplicationCommandValidationError.requiredOptionAfterOptional
            }
            if !argument.isRequired { sawOptional = true }
            return try buildArgument(argument)
        }
    }

    private static func siblingOptions<Value>(
        _ values: [Value], allowEmpty: Bool = true, build: (Value) throws -> Self
    ) throws -> [Self] {
        guard allowEmpty || !values.isEmpty else { throw DiscordApplicationCommandValidationError.emptyBranch }
        guard values.count <= 25 else { throw DiscordApplicationCommandValidationError.tooManyOptions }
        let options = try values.map(build)
        guard Set(options.map(\.name)).count == options.count else {
            throw DiscordApplicationCommandValidationError.duplicateOptionName
        }
        return options
    }

    static func validateLocalizedNames(in tree: [Self]) throws {
        let defaultNames = Set(tree.map(\.name))
        var namesByLocale: [String: Set<String>] = [:]
        for option in tree {
            for (locale, localizedName) in option.nameLocalizations ?? [:] where localizedName != option.name {
                guard !defaultNames.contains(localizedName),
                      namesByLocale[locale, default: []].insert(localizedName).inserted else {
                    throw DiscordApplicationCommandValidationError.duplicateLocalizedOptionName
                }
            }
        }
    }

    private static func buildArgument(_ argument: DiscordCommandArgument) throws -> Self {
        func option(_ kind: DiscordApplicationCommandOption.Kind) throws -> Self {
            try Self(kind, name: argument.name, description: argument.description, required: argument.isRequired)
        }

        switch argument.kind {
        case .string(let min, let max, let suggestions):
            guard (0...6000).contains(min ?? 0), (1...6000).contains(max ?? 6000), min ?? 0 <= max ?? 6000 else {
                throw DiscordApplicationCommandValidationError.invalidStringLength
            }
            var write = try option(.string)
            write.minLength = min
            write.maxLength = max
            try write.setSuggestions(suggestions, value: ChoiceValue.string)
            return write
        case .integer(let min, let max, let suggestions):
            try validateBounds(min, max, in: -9_007_199_254_740_991...9_007_199_254_740_991)
            var write = try option(.integer)
            write.minValue = min.map(ChoiceValue.integer)
            write.maxValue = max.map(ChoiceValue.integer)
            try write.setSuggestions(suggestions, value: ChoiceValue.integer)
            return write
        case .number(let min, let max, let suggestions):
            try validateBounds(min, max, in: -9_007_199_254_740_992.0...9_007_199_254_740_992.0)
            var write = try option(.number)
            write.minValue = min.map(ChoiceValue.number)
            write.maxValue = max.map(ChoiceValue.number)
            try write.setSuggestions(suggestions, value: ChoiceValue.number)
            return write
        case .boolean: return try option(.boolean)
        case .user: return try option(.user)
        case .channel(let types):
            var write = try option(.channel)
            write.channelTypes = types
            return write
        case .role: return try option(.role)
        case .mentionable: return try option(.mentionable)
        case .attachment(let filters):
            var write = try option(.attachment)
            write.fileTypes = try filters.map { filters in
                guard filters.count <= 10 else { throw DiscordApplicationCommandValidationError.invalidAttachmentFilters }
                return try filters.map { filter in
                    switch filter {
                    case .image: return "image"
                    case .video: return "video"
                    case .audio: return "audio"
                    case .fileExtension(let value):
                        guard value.hasPrefix("."), value.utf8.count > 1 else {
                            throw DiscordApplicationCommandValidationError.invalidAttachmentFilters
                        }
                        return value
                    }
                }
            }
            return write
        }
    }

    private static func validateBounds<Value: Comparable>(
        _ min: Value?, _ max: Value?, in range: ClosedRange<Value>
    ) throws {
        let lower = min ?? range.lowerBound
        let upper = max ?? range.upperBound
        guard range.contains(lower), range.contains(upper), lower <= upper else {
            throw DiscordApplicationCommandValidationError.invalidNumericRange
        }
    }

    private mutating func setSuggestions<Value>(
        _ suggestions: DiscordCommandSuggestions<Value>, value: (Value) -> ChoiceValue
    ) throws {
        switch suggestions {
        case .none: break
        case .autocomplete: autocomplete = true
        case .choices(let choices):
            guard choices.count <= 25 else { throw DiscordApplicationCommandValidationError.tooManyChoices }
            self.choices = try choices.map { try Choice(name: $0.name, value: value($0.value)) }
        }
    }

    struct Choice: Encodable {
        let name: String
        let nameLocalizations: [String: String]?
        let value: ChoiceValue
        let textSize: Int

        private enum CodingKeys: String, CodingKey {
            case name, value
            case nameLocalizations = "name_localizations"
        }

        init(name: DiscordCommandText, value: ChoiceValue) throws {
            self.name = name.value
            nameLocalizations = name.localizations.isEmpty ? nil : name.localizations
            self.value = value
            let nameSize = try CommandTextRule.choiceName.measure(name.value, localizations: nameLocalizations)
            switch value {
            case .string(let string):
                let length = string.unicodeScalars.count
                guard length <= 100 else { throw DiscordApplicationCommandValidationError.invalidStringChoice }
                textSize = nameSize + length
            case .integer(let integer):
                try CommandOptionWrite.validateBounds(integer, integer, in: -9_007_199_254_740_991...9_007_199_254_740_991)
                textSize = nameSize
            case .number(let number):
                try CommandOptionWrite.validateBounds(number, number, in: -9_007_199_254_740_992.0...9_007_199_254_740_992.0)
                textSize = nameSize
            }
        }
    }

    enum ChoiceValue: Encodable {
        case string(String)
        case integer(Int64)
        case number(Double)

        func encode(to encoder: any Encoder) throws {
            var field = encoder.singleValueContainer()
            switch self {
            case .string(let value): try field.encode(value)
            case .integer(let value): try field.encode(value)
            case .number(let value): try field.encode(value)
            }
        }
    }
}

private enum CommandTextRule {
    case slashName, menuName, description, choiceName

    private static let locales: Set<String> = [
        "id", "da", "de", "en-GB", "en-US", "es-ES", "es-419", "fr", "hr", "it", "lt", "hu", "nl", "no", "pl",
        "pt-BR", "ro", "fi", "sv-SE", "vi", "tr", "cs", "el", "bg", "ru", "uk", "hi", "th", "zh-CN", "ja",
        "zh-TW", "ko"
    ]

    func measure(_ value: String?, localizations: [String: String]?) throws -> Int {
        var longest = try value.map(validate) ?? 0
        for (locale, translation) in localizations ?? [:] {
            guard Self.locales.contains(locale) else {
                throw DiscordApplicationCommandValidationError.invalidLocale(locale)
            }
            longest = max(longest, try validate(translation))
        }
        return longest
    }

    private func validate(_ value: String) throws -> Int {
        let count = value.unicodeScalars.count
        switch self {
        case .slashName:
            guard (1...32).contains(count), value.lowercased() == value,
                  value.range(of: #"\A[-_\u02BC\p{L}\p{N}\p{sc=Deva}\p{sc=Thai}]+\z"#,
                              options: .regularExpression) != nil else {
                throw DiscordApplicationCommandValidationError.invalidName
            }
        case .menuName:
            guard (1...32).contains(count) else { throw DiscordApplicationCommandValidationError.invalidName }
        case .choiceName:
            guard (1...100).contains(count) else { throw DiscordApplicationCommandValidationError.invalidName }
        case .description:
            guard (1...100).contains(count) else { throw DiscordApplicationCommandValidationError.invalidDescription }
        }
        return count
    }
}
