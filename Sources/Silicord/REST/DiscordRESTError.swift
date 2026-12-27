import Foundation

/// Discord's scope for an HTTP 429 response.
public enum DiscordRateLimitScope: String, Sendable {
    /// A limit for the authenticated bot.
    case user
    /// A limit shared by callers accessing the resource.
    case shared
    /// A limit that applies across routes.
    case global
}

/// A non-successful HTTP response from Discord or its edge.
public struct DiscordAPIError: Error, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    /// The HTTP status code.
    public let statusCode: Int
    /// Discord's numeric error code, when present.
    public let code: Int?
    /// Discord's message, when present and not echoing the bot token.
    public let message: String?
    /// The usable retry delay in seconds from an HTTP 429 response, when available.
    public let retryAfter: Double?
    /// The recognized scope of an HTTP 429 response, when available.
    public let rateLimitScope: DiscordRateLimitScope?

    /// A status summary that omits server-provided text.
    public var description: String {
        if let code { return "Discord API error (HTTP \(statusCode), code \(code))." }
        return "Discord API error (HTTP \(statusCode))."
    }

    /// A status summary that omits server-provided text.
    public var debugDescription: String { description }
}

/// A local REST failure. Non-successful HTTP responses instead throw ``DiscordAPIError``.
public enum DiscordRESTError: Error, Equatable, Sendable {
    /// The bot token is empty or unsafe for use in an HTTP header.
    case invalidToken
    /// The route contains a missing or unsafe component.
    case invalidRoute
    /// The media type is missing or unsafe for use in an HTTP header.
    case invalidBody
    /// The body could not be encoded as JSON.
    case encodingFailed
    /// The request could not complete. Only the URL error code, if available, is retained.
    case transportFailure(URLError.Code?)
    /// The transport did not return an HTTP response.
    case nonHTTPResponse
    /// A JSON response was requested but the successful response body was empty.
    case emptyResponse
    /// A successful response body could not be decoded as the requested type.
    case decodingFailed
    /// An HTTP 401 disabled this client. Use a new client with valid credentials.
    case authenticationRejected
    /// The client reached its local queue or rate-limit state capacity.
    case overloaded
}

struct DiscordErrorPayload: Decodable, Sendable {
    let code: Int?
    let message: String?
    let retryAfter: Double?
    let global: Bool?

    enum CodingKeys: String, CodingKey {
        case code, message, global
        case retryAfter = "retry_after"
    }

    init(code: Int?, retryAfter: Double?, global: Bool?) {
        self.code = code
        message = nil
        self.retryAfter = retryAfter
        self.global = global
    }

    init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        // Preserve independent fields when one field is malformed.
        code = try? fields.decode(Int.self, forKey: .code)
        message = try? fields.decode(String.self, forKey: .message)
        retryAfter = try? fields.decode(Double.self, forKey: .retryAfter)
        global = try? fields.decode(Bool.self, forKey: .global)
    }
}
