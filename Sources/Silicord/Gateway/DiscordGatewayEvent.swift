import Foundation

/// A Discord Gateway dispatch and its position in this connection's local event stream.
public struct DiscordGatewayEvent: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    /// The decoded body, or an explicit indication that it was not decoded.
    ///
    /// Silicord can add typed cases in minor releases. Update exhaustive switches
    /// when upgrading, or include a `default` for dispatches you do not handle.
    public enum Payload: Equatable, Sendable {
        /// A fresh Identify established a session.
        case ready(DiscordGatewayReady)
        /// Replay completed for an existing session.
        case resumed(DiscordGatewayResumed)
        /// A message was created.
        case messageCreate(DiscordGatewayMessageCreate)
        // Box large payloads to keep event stream elements small.
        /// Discord supplied a partial message update.
        indirect case messageUpdate(DiscordGatewayMessageUpdate)
        /// A message was deleted.
        case messageDelete(DiscordGatewayMessageDelete)
        /// Messages were deleted in bulk.
        case messageDeleteBulk(DiscordGatewayMessageDeleteBulk)
        /// A user added a reaction.
        indirect case messageReactionAdd(DiscordGatewayMessageReactionAdd)
        /// A user's reaction was removed.
        case messageReactionRemove(DiscordGatewayMessageReactionRemove)
        /// All reactions were removed from a message.
        case messageReactionRemoveAll(DiscordGatewayMessageReactionRemoveAll)
        /// All reactions using a specific emoji were removed from a message.
        case messageReactionRemoveEmoji(DiscordGatewayMessageReactionRemoveEmoji)
        /// A channel's pins changed.
        case channelPinsUpdate(DiscordGatewayChannelPinsUpdate)
        /// A guild's emoji list changed.
        case guildEmojisUpdate(DiscordGatewayGuildEmojisUpdate)
        /// A guild was delivered at startup, became available, or was joined.
        case guildCreate(DiscordGatewayGuildCreate)
        /// Discord supplied updated guild data, not a REST snapshot.
        indirect case guildUpdate(DiscordGatewayGuild)
        /// A guild became unavailable or the bot left or was removed.
        case guildDelete(DiscordGatewayGuildDelete)
        /// A guild channel was created.
        indirect case channelCreate(DiscordChannel)
        /// A channel was updated.
        indirect case channelUpdate(DiscordChannel)
        /// A channel was deleted.
        indirect case channelDelete(DiscordChannel)
        /// A thread was created or became relevant to the bot through membership.
        indirect case threadCreate(DiscordGatewayThreadCreate)
        /// A thread was updated.
        indirect case threadUpdate(DiscordChannel)
        /// A thread was deleted. Only its identifiers and type are supplied.
        case threadDelete(DiscordGatewayThreadDelete)
        /// Discord synced active threads visible to the bot.
        case threadListSync(DiscordGatewayThreadListSync)
        /// The bot's own thread membership was updated.
        indirect case threadMemberUpdate(DiscordGatewayThreadMemberUpdate)
        /// Users were added to or removed from a thread.
        case threadMembersUpdate(DiscordGatewayThreadMembersUpdate)
        /// A guild role was created.
        indirect case guildRoleCreate(DiscordGatewayGuildRole)
        /// A guild role was updated.
        indirect case guildRoleUpdate(DiscordGatewayGuildRole)
        /// A guild role was deleted.
        case guildRoleDelete(DiscordGatewayGuildRoleDelete)
        /// A member joined or Discord reported an existing member.
        indirect case guildMemberAdd(DiscordGatewayGuildMemberAdd)
        /// A member or its user object changed.
        indirect case guildMemberUpdate(DiscordGatewayGuildMemberUpdate)
        /// A user left or was removed from a guild.
        indirect case guildMemberRemove(DiscordGatewayGuildMemberRemove)
        /// A token-free observation of an interaction, including unsupported or malformed variants.
        case interactionCreate(DiscordInteractionObservation)
        /// An unsupported event. Nil means its JSON exceeded the 64 KiB retention limit.
        case unknown(DiscordGatewayUnknownPayload?)
        /// The dispatch was received in sequence, but its supported body did not decode.
        case malformed
    }

    /// The exact Discord event name, including unsupported names.
    public let name: String
    /// The sequence assigned by Discord. Sequences belong to a session.
    public let sequence: Int64
    /// The one-based dispatch index for this run. It increases across reconnects and new sessions.
    public let deliveryIndex: UInt64
    /// The one-based session index. It changes on a fresh READY, but not on RESUMED or replay.
    public let sessionIndex: UInt64
    /// The typed payload, if decoded, or the disposition of the payload.
    public let payload: Payload

    /// Counts buffer losses since the previous event consumed from this stream.
    ///
    /// Pass nil for the first event. Loss can leave derived state incomplete; Resume cannot recover it.
    public func droppedEvents(since previous: Self?) -> UInt64 {
        let last = previous?.deliveryIndex ?? 0
        return deliveryIndex > last ? deliveryIndex - last - 1 : 0
    }

    /// A description that omits server-provided text and bodies.
    public var description: String {
        "DiscordGatewayEvent(sequence: \(sequence), deliveryIndex: \(deliveryIndex), sessionIndex: \(sessionIndex))"
    }

    /// A debug description that omits server-provided text and bodies.
    public var debugDescription: String { description }

    /// Reflection omits server-provided text and bodies.
    public var customMirror: Mirror {
        Mirror(self, children: ["sequence": sequence, "deliveryIndex": deliveryIndex, "sessionIndex": sessionIndex])
    }
}

/// The public portion of a READY dispatch. Session credentials are not part of this type.
public struct DiscordGatewayReady: Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The Gateway API version reported by Discord.
    public let version: Int
    /// The authenticated account.
    public let user: DiscordUser
    /// The guilds the bot is in. READY lists them before their state is delivered.
    public let guildIDs: [GuildID]
    /// The authenticated application's identifier.
    public let applicationID: ApplicationID

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordGatewayReady" }

    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// Indicates that Discord finished replaying an existing session. No public fields are defined.
public struct DiscordGatewayResumed: Equatable, Sendable {}

/// Core message fields plus the additional context of a Gateway MESSAGE_CREATE.
public struct DiscordGatewayMessageCreate: Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// The message, including user or webhook author. Content may be empty if Discord withholds it.
    public let message: DiscordMessage
    /// The guild, when supplied. Direct messages and ephemeral messages do not include it.
    public let guildID: GuildID?
    /// The numeric channel type, when supplied. Unknown values are preserved.
    public let channelType: Int?
    /// Identifiers of mentioned users in the order supplied by Discord.
    public let mentionedUserIDs: [UserID]

    /// A debug description that omits the message body and other server-provided fields.
    public var debugDescription: String { "DiscordGatewayMessageCreate" }

    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}

/// A retained JSON body for an unsupported dispatch. The wire values have not been reserialized.
public struct DiscordGatewayUnknownPayload: Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    let envelope: Data

    /// The supplied type did not decode from the JSON dispatch body.
    public enum DecodeError: Error, Equatable, Sendable {
        /// The body did not match the requested type. The underlying error is not retained.
        case incompatiblePayload
    }

    /// Decodes the dispatch body (not the envelope) as a caller-defined value.
    ///
    /// The original numeric precision is available to the decoder. A JSON null can
    /// be decoded with an Optional type. Errors do not include the body or its keys.
    public func decode<Value: Decodable>(_ type: Value.Type) throws(DecodeError) -> Value {
        do {
            return try JSONDecoder().decode(Body<Value>.self, from: envelope).d
        } catch {
            throw .incompatiblePayload
        }
    }

    /// A debug description that omits the retained JSON.
    public var debugDescription: String { "DiscordGatewayUnknownPayload" }

    /// Reflection omits the retained JSON.
    public var customMirror: Mirror { Mirror(self, children: [:]) }

    private struct Body<Value: Decodable>: Decodable { let d: Value }
}

struct GatewayDelivery {
    let events: AsyncThrowingStream<DiscordGatewayEvent, any Error>.Continuation
    private var deliveryIndex: UInt64 = 0
    private var sessionIndex: UInt64 = 0

    init(events: AsyncThrowingStream<DiscordGatewayEvent, any Error>.Continuation) {
        self.events = events
    }

    mutating func publish(_ dispatch: GatewayDispatch) {
        deliveryIndex += 1
        if dispatch.ready != nil { sessionIndex += 1 }
        events.yield(DiscordGatewayEvent(
            name: dispatch.name, sequence: dispatch.sequence, deliveryIndex: deliveryIndex,
            sessionIndex: sessionIndex, payload: dispatch.payload
        ))
    }
}
