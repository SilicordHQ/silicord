/// Separates the allowlisted observation from the credential before returning to the Gateway driver.
struct GatewayInteractionEnvelope {
    let observation: DiscordInteractionObservation
    let receipt: GatewayInteractionReceipt?

    private enum Field: String, CodingKey {
        case id, type, data, token, version, channel, guild, member, user, locale, context
        case applicationID = "application_id"
        case guildID = "guild_id"
        case channelID = "channel_id"
        case guildLocale = "guild_locale"
        case applicationPermissions = "app_permissions"
        case owners = "authorizing_integration_owners"
        case attachmentSizeLimit = "attachment_size_limit"
    }

    private enum CommandField: String, CodingKey {
        case id, type, name, version, options, resolved
        case guildID = "guild_id"
        case targetID = "target_id"
    }

    private struct GuildBody: Decodable { let id: GuildID? }

    init(from decoder: (any Decoder)?, sequence: Int64, receivedAt: ContinuousClock.Instant?) {
        let fields = try? decoder?.container(keyedBy: Field.self)
        do {
            guard let fields else { throw InteractionBodyError.malformed }
            let type = try fields.decode(InteractionInteger.self, forKey: .type).code
            guard type == 2 || type == 4 else {
                observation = .unsupported(Self.summary(fields, type: type))
                receipt = nil
                return
            }
            let commandFields = try fields.nestedContainer(keyedBy: CommandField.self, forKey: .data)
            let commandType = try commandFields.decode(InteractionInteger.self, forKey: .type).code
            let version = try fields.decode(InteractionInteger.self, forKey: .version).code
            guard let kind = DiscordApplicationCommand.Kind(rawValue: commandType),
                  kind != .primaryEntryPoint, version == 1 else {
                observation = .unsupported(Self.summary(fields, type: type))
                receipt = nil
                return
            }
            guard type == 2 || kind == .chatInput else { throw InteractionBodyError.malformed }

            let interaction = try Self.metadata(fields)
            let command = DiscordInvokedCommand(
                id: try commandFields.decode(ApplicationCommandID.self, forKey: .id),
                name: try commandFields.decode(String.self, forKey: .name),
                kind: kind,
                registrationScope: try commandFields.decodeIfPresent(GuildID.self, forKey: .guildID).map {
                    .guild($0)
                } ?? .global,
                version: try commandFields.decodeIfPresent(ApplicationCommandVersion.self, forKey: .version)
            )
            let resolved = try commandFields.decodeIfPresent(DiscordInteractionResolvedData.self, forKey: .resolved)
            let invocation = try Self.invocation(
                interaction, command: command, fields: commandFields, resolved: resolved, autocomplete: type == 4
            )
            let token = try fields.decode(String.self, forKey: .token)
            guard !token.isEmpty else { throw InteractionBodyError.malformed }

            observation = invocation
            receipt = receivedAt.map {
                GatewayInteractionReceipt(observation: invocation, receivedAt: $0, sequence: sequence, token: token)
            }
        } catch {
            observation = .malformed(Self.summary(fields))
            receipt = nil
        }
    }

    private static func invocation(
        _ interaction: DiscordInteractionMetadata, command: DiscordInvokedCommand,
        fields: KeyedDecodingContainer<CommandField>, resolved: DiscordInteractionResolvedData?, autocomplete: Bool
    ) throws -> DiscordInteractionObservation {
        switch command.kind {
        case .chatInput:
            guard !fields.contains(.targetID) else { throw InteractionBodyError.malformed }
            let options = try DiscordInteractionOption.decodeList(from: fields, forKey: .options)
            var focused: DiscordInteractionOption?
            try DiscordInteractionOption.findFocused(in: options, result: &focused)
            if autocomplete, let focused {
                return .autocomplete(.init(
                    interaction: interaction, command: command, options: options, focusedOption: focused, resolved: resolved
                ))
            }
            guard !autocomplete, focused == nil else { throw InteractionBodyError.malformed }
            return .slashCommand(.init(interaction: interaction, command: command, options: options, resolved: resolved))
        case .user:
            guard !fields.contains(.options) else { throw InteractionBodyError.malformed }
            return .userCommand(.init(
                interaction: interaction, command: command, targetID: try fields.decode(UserID.self, forKey: .targetID),
                resolved: resolved
            ))
        case .message:
            guard !fields.contains(.options) else { throw InteractionBodyError.malformed }
            return .messageCommand(.init(
                interaction: interaction, command: command, targetID: try fields.decode(MessageID.self, forKey: .targetID),
                resolved: resolved
            ))
        case .primaryEntryPoint:
            throw InteractionBodyError.malformed
        }
    }

    private static func metadata(_ fields: KeyedDecodingContainer<Field>) throws -> DiscordInteractionMetadata {
        let member = try fields.decodeIfPresent(DiscordInteractionMember.self, forKey: .member)
        let user = try fields.decodeIfPresent(InteractionUserBody.self, forKey: .user)?.user
        let memberUser = member?.profile.user
        guard let caller = memberUser ?? user,
              memberUser == nil || user == nil || memberUser?.id == user?.id else {
            throw InteractionBodyError.malformed
        }
        let channel = try fields.decodeIfPresent(DiscordInteractionChannel.self, forKey: .channel)
        let channelID = try fields.decodeIfPresent(ChannelID.self, forKey: .channelID)
        let guild = try fields.decodeIfPresent(GuildBody.self, forKey: .guild)
        let guildID = try fields.decodeIfPresent(GuildID.self, forKey: .guildID)
        guard channelID == nil || channel == nil || channelID == channel?.id,
              guildID == nil || guild?.id == nil || guildID == guild?.id else {
            throw InteractionBodyError.malformed
        }
        return DiscordInteractionMetadata(
            id: try fields.decode(InteractionID.self, forKey: .id),
            applicationID: try fields.decode(ApplicationID.self, forKey: .applicationID),
            guildID: guildID ?? guild?.id,
            channelID: channelID ?? channel?.id,
            channel: channel,
            caller: caller,
            member: member,
            locale: try fields.decodeIfPresent(String.self, forKey: .locale),
            guildLocale: try fields.decodeIfPresent(String.self, forKey: .guildLocale),
            applicationPermissions: try fields.decodeIfPresent(DiscordPermissionBits.self, forKey: .applicationPermissions),
            contextType: try fields.decodeIfPresent(InteractionInteger.self, forKey: .context)?.code,
            authorizingInstallationOwners: try fields.decodeIfPresent([String: String].self, forKey: .owners).map(owners),
            attachmentSizeLimit: try fields.decodeIfPresent(UInt64.self, forKey: .attachmentSizeLimit)
        )
    }

    private static func owners(_ values: [String: String]) throws -> DiscordInteractionInstallationOwners {
        var guild: DiscordInteractionInstallationOwners.GuildOwner?
        var user: UserID?
        var unrecognized: [Int: InstallationOwnerID] = [:]
        for (key, value) in values {
            guard let code = Int(key), code >= 0, String(code) == key, let id = InstallationOwnerID(value) else {
                throw InteractionBodyError.malformed
            }
            switch DiscordCommandInstallation(rawValue: code) {
            case .guild: guild = id.rawValue == 0 ? .botDM : .guild(GuildID(rawValue: id.rawValue))
            case .user: user = UserID(rawValue: id.rawValue)
            case nil: unrecognized[code] = id
            }
        }
        return DiscordInteractionInstallationOwners(guild: guild, user: user, unrecognized: unrecognized)
    }

    private static func summary(_ fields: KeyedDecodingContainer<Field>?, type: Int? = nil) -> DiscordInteractionSummary {
        let type = type ?? (try? fields?.decode(InteractionInteger.self, forKey: .type).code)
        let command = type == 2 || type == 4 ? try? fields?.nestedContainer(keyedBy: CommandField.self, forKey: .data) : nil
        return DiscordInteractionSummary(
            id: try? fields?.decode(InteractionID.self, forKey: .id),
            applicationID: try? fields?.decode(ApplicationID.self, forKey: .applicationID),
            type: type,
            version: try? fields?.decode(InteractionInteger.self, forKey: .version).code,
            guildID: try? fields?.decode(GuildID.self, forKey: .guildID),
            channelID: try? fields?.decode(ChannelID.self, forKey: .channelID),
            commandID: try? command?.decode(ApplicationCommandID.self, forKey: .id),
            commandType: try? command?.decode(InteractionInteger.self, forKey: .type).code
        )
    }
}
