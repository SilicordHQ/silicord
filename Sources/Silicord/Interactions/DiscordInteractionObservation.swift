/// A token-free observation of an INTERACTION_CREATE dispatch.
public indirect enum DiscordInteractionObservation: Equatable, Sendable {
    /// A submitted slash command.
    case slashCommand(DiscordSlashCommandInvocation)
    /// A command invoked on a user.
    case userCommand(DiscordUserCommandInvocation)
    /// A command invoked on a message.
    case messageCommand(DiscordMessageCommandInvocation)
    /// An autocomplete request with the arguments supplied so far.
    case autocomplete(DiscordAutocompleteInvocation)
    /// The interaction, command type, or wire version is not supported.
    case unsupported(DiscordInteractionSummary)
    /// The interaction could not be decoded. Only independently decoded identifiers and codes are retained.
    case malformed(DiscordInteractionSummary)
}

/// Safe identifiers and numeric discriminators from an unsupported or malformed interaction.
public struct DiscordInteractionSummary: Equatable, Sendable {
    /// The interaction's ID, when decodable.
    public let id: InteractionID?
    /// The receiving application, when decodable.
    public let applicationID: ApplicationID?
    /// Discord's interaction type, when decodable.
    public let type: Int?
    /// The interaction protocol version, when decodable.
    public let version: Int?
    /// The invocation guild, when supplied and decodable.
    public let guildID: GuildID?
    /// The invocation channel, when supplied and decodable.
    public let channelID: ChannelID?
    /// The command ID, if this is a command interaction and the ID decoded.
    public let commandID: ApplicationCommandID?
    /// The numeric application command type, if present and decodable on a command interaction.
    public let commandType: Int?
}

/// Source and caller information common to supported command interactions.
public struct DiscordInteractionMetadata: Equatable, Sendable {
    /// The interaction's identifier.
    public let id: InteractionID
    /// The application that received the interaction.
    public let applicationID: ApplicationID
    /// The guild where the interaction occurred, not the command's registration guild.
    public let guildID: GuildID?
    /// The invocation channel ID, when supplied.
    public let channelID: ChannelID?
    /// The partial invocation channel, when supplied.
    public let channel: DiscordInteractionChannel?
    /// The user who invoked the interaction, not necessarily the authorizing installation owner.
    public let caller: DiscordUser
    /// The caller's guild member information and effective permissions, when supplied.
    public let member: DiscordInteractionMember?
    /// The caller's selected Discord locale, when supplied.
    public let locale: String?
    /// The invocation guild's preferred locale, when supplied.
    public let guildLocale: String?
    /// The application's permissions at the invocation location, when supplied.
    public let applicationPermissions: DiscordPermissionBits?
    /// The original numeric invocation context, including unrecognized codes.
    public let contextType: Int?
    /// The invocation context, when supplied and recognized.
    public var context: DiscordCommandContext? { contextType.flatMap(DiscordCommandContext.init(rawValue:)) }
    /// The installation owners that authorized this interaction, when supplied.
    public let authorizingInstallationOwners: DiscordInteractionInstallationOwners?
    /// The attachment limit in bytes at the invocation location, when supplied.
    public let attachmentSizeLimit: UInt64?
}

/// The owners of installations that authorized a particular interaction.
public struct DiscordInteractionInstallationOwners: Equatable, Sendable {
    /// The guild-install owner or the bot DM sentinel Discord supplies in its place.
    public enum GuildOwner: Equatable, Sendable {
        /// The authorizing guild installation.
        case guild(GuildID)
        /// A DM with the app's bot. Discord sends `"0"`, not a guild ID.
        case botDM
    }

    /// The guild-install owner, when authorized by that installation type.
    public let guild: GuildOwner?
    /// The user-install owner, when authorized by that installation type.
    public let user: UserID?
    /// Owner IDs associated with installation codes not yet recognized by Silicord.
    public let unrecognized: [Int: InstallationOwnerID]
}

/// The invoked command's registration identity, separate from where it was invoked.
public struct DiscordInvokedCommand: Equatable, Sendable {
    /// The registered command's identifier.
    public let id: ApplicationCommandID
    /// The canonical command name.
    public let name: String
    /// The command type.
    public let kind: DiscordApplicationCommand.Kind
    /// The command's registration scope. A global command can be invoked from a guild.
    public let registrationScope: DiscordApplicationCommandScope
    /// The command revision, when supplied.
    public let version: ApplicationCommandVersion?
}

/// A submitted slash command.
public struct DiscordSlashCommandInvocation: Equatable, Sendable {
    /// The interaction's source and caller.
    public let interaction: DiscordInteractionMetadata
    /// The invoked command.
    public let command: DiscordInvokedCommand
    /// The supplied arguments and selected branches in wire order.
    public let options: [DiscordInteractionOption]
    /// Resources supplied by Discord, if any. References can remain unresolved.
    public let resolved: DiscordInteractionResolvedData?
}

/// A user context menu invocation.
public struct DiscordUserCommandInvocation: Equatable, Sendable {
    /// The interaction's source and caller.
    public let interaction: DiscordInteractionMetadata
    /// The invoked command.
    public let command: DiscordInvokedCommand
    /// The selected user ID, even when the user was not resolved.
    public let targetID: UserID
    /// Resources supplied by Discord, if any.
    public let resolved: DiscordInteractionResolvedData?
    /// The selected user, when Discord supplied it.
    public var targetUser: DiscordUser? { resolved?.users?[targetID] }
    /// The selected user's guild member information, when supplied.
    public var targetMember: DiscordInteractionMember? { resolved?.members?[targetID] }
}

/// A message context menu invocation.
public struct DiscordMessageCommandInvocation: Equatable, Sendable {
    /// The interaction's source and caller.
    public let interaction: DiscordInteractionMetadata
    /// The invoked command.
    public let command: DiscordInvokedCommand
    /// The selected message ID, even when the message was not resolved.
    public let targetID: MessageID
    /// Resources supplied by Discord, if any.
    public let resolved: DiscordInteractionResolvedData?
    /// The selected partial message, when Discord supplied it.
    public var targetMessage: DiscordInteractionMessage? { resolved?.messages?[targetID] }
}

/// A slash command autocomplete request. Required arguments may not have been entered yet.
public struct DiscordAutocompleteInvocation: Equatable, Sendable {
    /// The interaction's source and caller.
    public let interaction: DiscordInteractionMetadata
    /// The slash command being edited.
    public let command: DiscordInvokedCommand
    /// Only the arguments and branches Discord supplied so far.
    public let options: [DiscordInteractionOption]
    /// The option currently being edited. It may be inside a subcommand.
    public let focusedOption: DiscordInteractionOption
    /// Resources supplied by Discord, if any.
    public let resolved: DiscordInteractionResolvedData?
}
