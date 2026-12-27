/// Text with a default value and optional translations keyed by Discord locale code.
public struct DiscordCommandText: Equatable, Sendable {
    /// The default name or description.
    public let value: String
    /// Translations keyed by locale, such as `"en-GB"` or `"ja"`.
    public let localizations: [String: String]

    /// Creates text for a command, option, or choice. REST writes validate it in context.
    public init(_ value: String, localizations: [String: String] = [:]) {
        self.value = value
        self.localizations = localizations
    }
}

/// Where the application can be installed for a global command.
public enum DiscordCommandInstallation: Int, Encodable, Sendable {
    /// An installation to a server.
    case guild = 0
    /// An installation to a user account.
    case user = 1
}

/// Where a global command can be invoked.
public enum DiscordCommandContext: Int, Encodable, Sendable {
    /// In a server.
    case guild = 0
    /// In a DM with the application's bot.
    case botDM = 1
    /// In a group DM or a DM other than with the application's bot. Requires user install.
    case privateChannel = 2
}

/// A complete definition for a slash command or a context menu command.
public struct DiscordApplicationCommandDefinition: Sendable {
    /// The command kind and the fields it supports.
    public enum Kind: Sendable {
        /// A slash command with either arguments or branches.
        case chatInput(description: DiscordCommandText, options: DiscordCommandOptions = .arguments([]))
        /// A user context menu command.
        case user
        /// A message context menu command.
        case message
    }

    /// Determines the invocation surface and available definition fields.
    public let kind: Kind
    /// The canonical command name and its translations.
    public let name: DiscordCommandText
    /// The default member permission requirement. The decimal value `"0"` disables
    /// use by default except for administrators or members with an explicit override.
    public let defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits>
    /// Installations supported by the command. Omission leaves the default to Discord.
    public let installationTypes: [DiscordCommandInstallation]?
    /// Invocation surfaces supported by the command. Omission leaves the default to Discord.
    public let contexts: [DiscordCommandContext]?
    /// Whether Discord should restrict the command to age-appropriate surfaces.
    public let isAgeRestricted: Bool?

    /// Creates a definition. REST operations omit installation types and contexts on guild writes.
    public init(
        _ kind: Kind, name: DiscordCommandText,
        defaultMemberPermissions: DiscordCommandField<DiscordPermissionBits> = .omitted,
        installationTypes: [DiscordCommandInstallation]? = nil, contexts: [DiscordCommandContext]? = nil,
        isAgeRestricted: Bool? = nil
    ) {
        self.kind = kind
        self.name = name
        self.defaultMemberPermissions = defaultMemberPermissions
        self.installationTypes = installationTypes
        self.contexts = contexts
        self.isAgeRestricted = isAgeRestricted
    }
}

/// The mutually exclusive shapes of a slash command's top-level options.
public enum DiscordCommandOptions: Sendable {
    /// Arguments on a directly invocable slash command. An empty list means no arguments.
    case arguments([DiscordCommandArgument])
    /// Subcommands and groups. The root is not itself invocable.
    case branches([DiscordCommandBranch])
}

/// A top-level slash command branch. Groups may contain only subcommands.
public enum DiscordCommandBranch: Sendable {
    /// A subcommand at the root of a slash command.
    case subcommand(DiscordSubcommand)
    /// A named group of subcommands.
    case group(name: DiscordCommandText, description: DiscordCommandText, subcommands: [DiscordSubcommand])
}

/// An invocable subcommand, either directly under a command or within a group.
public struct DiscordSubcommand: Sendable {
    /// The canonical name and translations.
    public let name: DiscordCommandText
    /// The description shown by the command picker.
    public let description: DiscordCommandText
    /// Arguments in display order, with required arguments first.
    public let arguments: [DiscordCommandArgument]

    /// Creates a subcommand with no additional nesting.
    public init(name: DiscordCommandText, description: DiscordCommandText, arguments: [DiscordCommandArgument] = []) {
        self.name = name
        self.description = description
        self.arguments = arguments
    }
}

enum CommandOptionRange {
    static let integer: ClosedRange<Int64> = -9_007_199_254_740_991...9_007_199_254_740_991
    static let number = -9_007_199_254_740_992.0...9_007_199_254_740_992.0
}

/// A typed static choice for a string, integer, or number option.
public struct DiscordCommandChoice<Value: Sendable>: Sendable {
    /// The choice label shown to the user, with optional translations.
    public let name: DiscordCommandText
    /// The value submitted by Discord when the choice is selected.
    public let value: Value

    /// Creates a choice with a localized display label and an untranslated value.
    public init(name: DiscordCommandText, value: Value) {
        self.name = name
        self.value = value
    }
}

/// Whether an eligible argument accepts static choices or requests autocomplete.
public enum DiscordCommandSuggestions<Value: Sendable>: Sendable {
    /// The argument accepts free input without app-provided suggestions.
    case none
    /// The selected value must come from the supplied choices.
    case choices([DiscordCommandChoice<Value>])
    /// Discord can send autocomplete interactions. Suggestions do not restrict submitted values.
    case autocomplete
}

/// A filename filter for an attachment argument. Filters do not inspect file contents.
public enum DiscordAttachmentFilter: Sendable {
    /// Discord's image extension group.
    case image
    /// Discord's video extension group.
    case video
    /// Discord's audio extension group.
    case audio
    /// A nonempty, dot-prefixed filename extension, such as `".pdf"`.
    case fileExtension(String)
}

/// A leaf argument with settings specific to its Discord option type.
public struct DiscordCommandArgument: Sendable {
    /// The option type and its permitted configuration.
    public enum Kind: Sendable {
        /// Text with optional character bounds and suggestions.
        case string(minLength: Int? = nil, maxLength: Int? = nil, suggestions: DiscordCommandSuggestions<String> = .none)
        /// An integer in Discord's safe integer range.
        case integer(min: Int64? = nil, max: Int64? = nil, suggestions: DiscordCommandSuggestions<Int64> = .none)
        /// A finite number in Discord's supported double range.
        case number(min: Double? = nil, max: Double? = nil, suggestions: DiscordCommandSuggestions<Double> = .none)
        /// A true or false value.
        case boolean
        /// A Discord user.
        case user
        /// A channel, optionally filtered by Discord channel type codes.
        case channel(types: [Int]? = nil)
        /// A guild role.
        case role
        /// A user or guild role.
        case mentionable
        /// An upload, optionally filtered by at most ten file types.
        case attachment(filters: [DiscordAttachmentFilter]? = nil)
    }

    /// The value type and configuration.
    public let kind: Kind
    /// The canonical option name and translations.
    public let name: DiscordCommandText
    /// The description shown by the command picker.
    public let description: DiscordCommandText
    /// Whether the user must supply this argument.
    public let isRequired: Bool

    /// Creates a leaf argument. List required arguments before optional arguments.
    public init(_ kind: Kind, name: DiscordCommandText, description: DiscordCommandText, isRequired: Bool = false) {
        self.kind = kind
        self.name = name
        self.description = description
        self.isRequired = isRequired
    }
}
