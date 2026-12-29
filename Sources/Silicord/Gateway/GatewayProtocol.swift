import Foundation

struct GatewayBotResponse: Decodable, Sendable {
    struct Limit: Decodable, Sendable {
        let total: Int
        let remaining: Int
        let resetAfter: Int64
        let maxConcurrency: Int

        enum CodingKeys: String, CodingKey {
            case total, remaining
            case resetAfter = "reset_after"
            case maxConcurrency = "max_concurrency"
        }
    }

    let url: String
    let sessionStartLimit: Limit

    enum CodingKeys: String, CodingKey {
        case url
        case sessionStartLimit = "session_start_limit"
    }
}

/// Gateway routes are credential destinations, not arbitrary redirects.
func gatewayURL(_ endpoint: String) -> URL? {
    guard endpoint.utf8.count <= 2_048,
          endpoint.utf8.allSatisfy({ (0x21...0x7e).contains($0) }),
          !endpoint.contains("\\"),
          var components = URLComponents(string: endpoint),
          components.scheme?.lowercased() == "wss",
          let host = components.host?.lowercased(),
          components.percentEncodedHost?.lowercased() == host,
          host.hasSuffix(".discord.gg"),
          host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
              !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                  && label.utf8.allSatisfy { (0x61...0x7a).contains($0) || (0x30...0x39).contains($0) || $0 == 0x2d }
          }),
          components.port == nil || components.port == 443,
          components.user == nil, components.password == nil, components.fragment == nil else { return nil }

    components.scheme = "wss"
    components.host = host
    components.port = nil
    if components.path.isEmpty { components.path = "/" }
    components.queryItems = [URLQueryItem(name: "v", value: "10"), URLQueryItem(name: "encoding", value: "json")]
    return components.url
}

struct GatewaySession: Sendable {
    let id: String
    let url: URL
    var sequence: Int64
}

struct GatewayDispatch: Sendable {
    let name: String
    let sequence: Int64
    let ready: GatewaySession?
    var payload: DiscordGatewayEvent.Payload
    let interactionReceipt: GatewayInteractionReceipt?
}

enum GatewayPayload: DecodableWithConfiguration, Sendable {
    case hello(Duration)
    case heartbeatRequest
    case heartbeatACK
    case reconnect
    case invalidSession(resumable: Bool)
    case dispatch(GatewayDispatch)
    case ignored

    fileprivate enum Field: String, CodingKey { case op, d, s, t }

    private struct Hello: Decodable {
        let heartbeatInterval: Int64
        enum CodingKeys: String, CodingKey { case heartbeatInterval = "heartbeat_interval" }
    }

    private struct ReadySession: Decodable {
        let sessionID: String
        let resumeURL: String
        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case resumeURL = "resume_gateway_url"
        }
    }

    init(from decoder: any Decoder, configuration receivedAt: ContinuousClock.Instant?) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        switch try fields.decode(Int.self, forKey: .op) {
        case 0:
            let name = try fields.decode(String.self, forKey: .t)
            let sequence = try fields.decode(Int64.self, forKey: .s)
            guard !name.isEmpty, name.utf8.count <= 256, sequence >= 0,
                  fields.contains(.d) || name == "INTERACTION_CREATE" else {
                throw GatewayPayloadError.malformed
            }
            var ready: GatewaySession?
            var interactionReceipt: GatewayInteractionReceipt?
            let payload: DiscordGatewayEvent.Payload
            switch name {
            case "READY":
                let credentials = try fields.decode(ReadySession.self, forKey: .d)
                guard !credentials.sessionID.isEmpty, credentials.sessionID.utf8.count <= 1024,
                      let url = gatewayURL(credentials.resumeURL) else { throw GatewayPayloadError.malformed }
                ready = GatewaySession(id: credentials.sessionID, url: url, sequence: sequence)
                payload = (try? fields.decode(GatewayReadyBody.self, forKey: .d)).map { .ready($0.value) } ?? .malformed
            case "RESUMED":
                if try fields.decodeNil(forKey: .d) {
                    payload = .resumed(DiscordGatewayResumed())
                } else {
                    let body = try? fields.nestedContainer(keyedBy: Field.self, forKey: .d)
                    payload = body == nil ? .malformed : .resumed(DiscordGatewayResumed())
                }
            case "MESSAGE_CREATE":
                payload = (try? fields.decode(GatewayMessageBody.self, forKey: .d)).map { .messageCreate($0.value) } ?? .malformed
            case "MESSAGE_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageUpdate)
            case "MESSAGE_DELETE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageDelete)
            case "MESSAGE_DELETE_BULK":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageDeleteBulk)
            case "MESSAGE_REACTION_ADD":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageReactionAdd)
            case "MESSAGE_REACTION_REMOVE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageReactionRemove)
            case "MESSAGE_REACTION_REMOVE_ALL":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageReactionRemoveAll)
            case "MESSAGE_REACTION_REMOVE_EMOJI":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.messageReactionRemoveEmoji)
            case "CHANNEL_PINS_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.channelPinsUpdate)
            case "GUILD_EMOJIS_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildEmojisUpdate)
            case "GUILD_CREATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildCreate)
            case "GUILD_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildUpdate)
            case "GUILD_DELETE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildDelete)
            case "CHANNEL_CREATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.channelCreate)
            case "CHANNEL_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.channelUpdate)
            case "CHANNEL_DELETE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.channelDelete)
            case "THREAD_CREATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadCreate)
            case "THREAD_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadUpdate)
            case "THREAD_DELETE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadDelete)
            case "THREAD_LIST_SYNC":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadListSync)
            case "THREAD_MEMBER_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadMemberUpdate)
            case "THREAD_MEMBERS_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.threadMembersUpdate)
            case "GUILD_ROLE_CREATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildRoleCreate)
            case "GUILD_ROLE_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildRoleUpdate)
            case "GUILD_ROLE_DELETE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildRoleDelete)
            case "GUILD_MEMBER_ADD":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildMemberAdd)
            case "GUILD_MEMBER_UPDATE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildMemberUpdate)
            case "GUILD_MEMBER_REMOVE":
                payload = fields.decodeBody(DiscordGatewayEvent.Payload.guildMemberRemove)
            case "INTERACTION_CREATE":
                let interaction = GatewayInteractionEnvelope(
                    from: try? fields.superDecoder(forKey: .d), sequence: sequence, receivedAt: receivedAt
                )
                payload = .interactionCreate(interaction.observation)
                interactionReceipt = interaction.receipt
            default:
                payload = .unknown(nil)
            }
            self = .dispatch(GatewayDispatch(
                name: name, sequence: sequence, ready: ready, payload: payload, interactionReceipt: interactionReceipt
            ))
        case 1: self = .heartbeatRequest
        case 7: self = .reconnect
        case 9: self = .invalidSession(resumable: try fields.decode(Bool.self, forKey: .d))
        case 10:
            let milliseconds = try fields.decode(Hello.self, forKey: .d).heartbeatInterval
            guard (1...3_600_000).contains(milliseconds) else { throw GatewayPayloadError.malformed }
            self = .hello(.milliseconds(milliseconds))
        case 11: self = .heartbeatACK
        default: self = .ignored
        }
    }

    static func decode(_ text: String, interactionReceivedAt: ContinuousClock.Instant? = nil) throws(GatewayPayloadError) -> Self {
        let bytes = Data(text.utf8)
        guard let payload = try? JSONDecoder().decode(Self.self, from: bytes, configuration: interactionReceivedAt) else {
            throw .malformed
        }
        // Never retain raw READY or INTERACTION_CREATE bodies, even if malformed.
        if case .dispatch(var dispatch) = payload, case .unknown = dispatch.payload, bytes.count <= 64 * 1024 {
            dispatch.payload = .unknown(DiscordGatewayUnknownPayload(envelope: bytes))
            return .dispatch(dispatch)
        }
        return payload
    }
}

private extension KeyedDecodingContainer where Key == GatewayPayload.Field {
    func decodeBody<Body: Decodable>(_ wrap: (Body) -> DiscordGatewayEvent.Payload) -> DiscordGatewayEvent.Payload {
        (try? decode(Body.self, forKey: .d)).map(wrap) ?? .malformed
    }
}

private struct GatewayReadyBody: Decodable {
    let value: DiscordGatewayReady

    private struct Guild: Decodable { let id: GuildID }
    private struct Application: Decodable { let id: ApplicationID }
    private enum Field: String, CodingKey { case v, user, guilds, application }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        let version = try fields.decode(Int.self, forKey: .v)
        let user = try DiscordUser(from: fields.superDecoder(forKey: .user), allowOmittedNullableFields: true)
        let guildIDs = try fields.decode([Guild].self, forKey: .guilds).map(\.id)
        let application = try fields.decode(Application.self, forKey: .application)
        value = DiscordGatewayReady(version: version, user: user, guildIDs: guildIDs, applicationID: application.id)
    }
}

private struct GatewayMessageBody: Decodable {
    let value: DiscordGatewayMessageCreate

    private struct Mention: Decodable { let id: UserID }
    private enum Field: String, CodingKey {
        case guildID = "guild_id"
        case channelType = "channel_type"
        case mentions
    }

    init(from decoder: any Decoder) throws {
        let message = try DiscordMessage(from: decoder)
        let fields = try decoder.container(keyedBy: Field.self)
        value = DiscordGatewayMessageCreate(
            message: message, guildID: try fields.decodeIfPresent(GuildID.self, forKey: .guildID),
            channelType: try fields.decodeIfPresent(Int.self, forKey: .channelType),
            mentionedUserIDs: try fields.decode([Mention].self, forKey: .mentions).map(\.id)
        )
    }
}

enum GatewayPayloadError: Error { case malformed }

struct GatewayCommand<Body: Encodable>: Encodable {
    let op: Int
    let d: Body

    func text() throws -> String {
        String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
    }
}

struct GatewayIdentify: Encodable {
    struct Properties: Encodable {
        let os = "macos"
        let browser = "Silicord"
        let device = "Silicord"
    }

    let token: String
    let intents: UInt64
    let properties = Properties()
}

struct GatewayResume: Encodable {
    let token: String
    let sessionID: String
    let seq: Int64

    enum CodingKeys: String, CodingKey {
        case token, seq
        case sessionID = "session_id"
    }
}
