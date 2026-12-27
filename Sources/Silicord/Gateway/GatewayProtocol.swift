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
    // Do not propagate compression flags or any unknown query items.
    components.queryItems = [URLQueryItem(name: "v", value: "10"), URLQueryItem(name: "encoding", value: "json")]
    return components.url
}

struct GatewaySession: Sendable {
    let id: String
    let url: URL
    var sequence: Int64
}

enum GatewayPayload: Decodable, Sendable {
    case hello(Duration)
    case heartbeatRequest
    case heartbeatACK
    case reconnect
    case invalidSession(resumable: Bool)
    case dispatch(DiscordGatewayEvent, ready: GatewaySession?)
    case ignored

    private enum Field: String, CodingKey { case op, d, s, t }

    private struct Hello: Decodable {
        let heartbeatInterval: Int64
        enum CodingKeys: String, CodingKey { case heartbeatInterval = "heartbeat_interval" }
    }

    private struct Ready: Decodable {
        let sessionID: String
        let resumeURL: String
        enum CodingKeys: String, CodingKey {
            case sessionID = "session_id"
            case resumeURL = "resume_gateway_url"
        }
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: Field.self)
        switch try fields.decode(Int.self, forKey: .op) {
        case 0:
            let name = try fields.decode(String.self, forKey: .t)
            let sequence = try fields.decode(Int64.self, forKey: .s)
            guard !name.isEmpty, name.utf8.count <= 256, sequence >= 0, fields.contains(.d) else {
                throw GatewayPayloadError.malformed
            }
            let event = DiscordGatewayEvent(name: name, sequence: sequence)
            if name == "READY" {
                let ready = try fields.decode(Ready.self, forKey: .d)
                guard !ready.sessionID.isEmpty, ready.sessionID.utf8.count <= 1024,
                      let url = gatewayURL(ready.resumeURL) else { throw GatewayPayloadError.malformed }
                self = .dispatch(event, ready: GatewaySession(id: ready.sessionID, url: url, sequence: sequence))
            } else {
                self = .dispatch(event, ready: nil)
            }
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
}

private enum GatewayPayloadError: Error { case malformed }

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
