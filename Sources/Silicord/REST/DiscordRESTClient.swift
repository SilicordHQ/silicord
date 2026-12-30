import Foundation

/// An authenticated, rate-limited client for the Discord v10 HTTP API.
///
/// Reuse one client for all requests made with a bot token in the process. Limits
/// and invalid-request accounting are local to this client, not shared across processes.
/// Only explicit HTTP 429 responses with usable timing are retried automatically.
public final class DiscordRESTClient: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let botToken: String
    let limiter: RESTRateLimiter
    private let transport: Transport
    private let gatewayAdmission = GatewayAdmission()

    /// Creates a client with a bot token, without the `Bot ` prefix.
    public convenience init(botToken: String) throws {
        let session = RESTSession()
        try self.init(botToken: botToken, limiter: RESTRateLimiter()) { request in
            try await session.data(for: request)
        }
    }

    init(botToken: String, limiter: RESTRateLimiter, transport: @escaping Transport) throws {
        guard !botToken.isEmpty, botToken.utf8.allSatisfy({ (0x21...0x7e).contains($0) }) else {
            throw DiscordRESTError.invalidToken
        }
        self.botToken = botToken
        self.limiter = limiter
        self.transport = transport
    }

    /// Creates an unsharded Gateway connection using this client's bot token and REST transport.
    ///
    /// Pass the bitwise union of the Gateway intents the bot needs. Only one connection
    /// from this client can run at a time. Use one REST client per token and do not run
    /// competing Gateway clients for the same bot.
    public func makeGatewayConnection(intents: DiscordGatewayIntents) -> DiscordGatewayConnection {
        makeGatewayConnection(intents: intents, environment: .live)
    }

    /// Creates a Gateway connection with an explicit raw intent bitmask.
    public func makeGatewayConnection(intents: UInt64) -> DiscordGatewayConnection {
        makeGatewayConnection(intents: DiscordGatewayIntents(rawValue: intents))
    }

    func makeGatewayConnection(
        intents: DiscordGatewayIntents, environment: GatewayEnvironment, interactionIngress: GatewayInteractionIngress? = nil
    ) -> DiscordGatewayConnection {
        DiscordGatewayConnection(lifecycle: GatewayLifecycle(
            botToken: botToken, intents: intents.rawValue, admission: gatewayAdmission,
            discover: {
                try await self.decode(
                    GatewayBotResponse.self, method: .get, from: DiscordRoute([.literal("gateway"), .literal("bot")])
                )
            },
            environment: environment, interactionIngress: interactionIngress
        ))
    }

    /// Sends an authenticated request and returns the bytes of a successful response.
    ///
    /// An empty successful response returns empty data. Non-successful statuses
    /// throw ``DiscordAPIError``. Cancellation throws `CancellationError`.
    public func send(
        _ method: DiscordHTTPMethod, to route: DiscordRoute, body: DiscordRequestBody? = nil
    ) async throws -> Data {
        try await send(method, to: route, body: body, auditLogReason: nil)
    }

    func send(
        _ method: DiscordHTTPMethod, to route: DiscordRoute, body: DiscordRequestBody? = nil,
        auditLogReason: String?, accept: String = "application/json"
    ) async throws -> Data {
        try await sendResponse(method, to: route, body: body, auditLogReason: auditLogReason, accept: accept).data
    }

    func sendResponse(
        _ method: DiscordHTTPMethod, to route: DiscordRoute, body: DiscordRequestBody? = nil,
        auditLogReason: String?, accept: String = "application/json"
    ) async throws -> (data: Data, statusCode: Int) {
        var request = request(method, route: route, body: body, accept: accept)
        if let auditLogReason {
            let unreserved = CharacterSet(
                charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~"
            )
            guard !auditLogReason.isEmpty, auditLogReason.unicodeScalars.dropFirst(512).isEmpty,
                  let encoded = auditLogReason.addingPercentEncoding(withAllowedCharacters: unreserved) else {
                throw DiscordMessageRequestError.invalidAuditLogReason
            }
            request.setValue(encoded, forHTTPHeaderField: "X-Audit-Log-Reason")
        }
        let key = RESTRateLimiter.RouteKey(method: method, template: route.template, major: route.major)

        var retries = 0
        while true {
            let admission = try await limiter.acquire(key)
            if Task.isCancelled {
                await limiter.abandon(admission, sent: false)
                throw CancellationError()
            }

            let (data, response): (Data, URLResponse)
            do {
                (data, response) = try await transport(request)
            } catch {
                await limiter.abandon(admission, sent: true)
                let code = (error as? URLError)?.code
                if Task.isCancelled || error is CancellationError || code == .cancelled {
                    throw CancellationError()
                }
                // Foundation and custom encoders may include request details in their errors.
                throw DiscordRESTError.transportFailure(code)
            }

            guard let http = response as? HTTPURLResponse else {
                await limiter.abandon(admission, sent: true)
                try Task.checkCancellation()
                throw DiscordRESTError.nonHTTPResponse
            }
            let success = (200..<300).contains(http.statusCode)
            let payload = success ? nil : try? JSONDecoder().decode(DiscordErrorPayload.self, from: data)
            let advice = await limiter.complete(admission, response: http, payload: payload)
            try Task.checkCancellation()
            if success { return (data, http.statusCode) }
            if http.statusCode == 429, advice.shouldRetry, retries < 2 {
                retries += 1
                continue
            }

            throw DiscordAPIError(
                statusCode: http.statusCode,
                code: payload?.code,
                message: payload?.message.flatMap { message in
                    message.range(of: botToken, options: .literal) == nil ? message : nil
                },
                retryAfter: advice.delay,
                rateLimitScope: advice.scope
            )
        }
    }

    /// Sends a request and decodes a nonempty JSON response.
    ///
    /// Use ``send(_:to:body:)`` for endpoints that may return no body.
    public func decode<Response: Decodable>(
        _ type: Response.Type, method: DiscordHTTPMethod, from route: DiscordRoute, body: DiscordRequestBody? = nil
    ) async throws -> Response {
        try await decode(type, method: method, from: route, body: body, auditLogReason: nil)
    }

    func decode<Response: Decodable>(
        _ type: Response.Type, method: DiscordHTTPMethod, from route: DiscordRoute, body: DiscordRequestBody? = nil,
        auditLogReason: String?
    ) async throws -> Response {
        let data = try await send(method, to: route, body: body, auditLogReason: auditLogReason)
        return try Self.decode(type, from: data)
    }

    static func decode<Response: Decodable>(_ type: Response.Type, from data: Data) throws -> Response {
        guard !data.isEmpty else { throw DiscordRESTError.emptyResponse }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw DiscordRESTError.decodingFailed
        }
    }

    /// A description that does not disclose credentials.
    public var description: String { "DiscordRESTClient" }

    /// A description that does not disclose credentials.
    public var debugDescription: String { description }

    /// Reflection omits all client internals, including credentials.
    public var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .class) }

    private func request(
        _ method: DiscordHTTPMethod, route: DiscordRoute, body: DiscordRequestBody?, accept: String
    ) -> URLRequest {
        var request = URLRequest(url: route.url)
        request.httpMethod = method.rawValue
        request.setValue("Bot \(botToken)", forHTTPHeaderField: "Authorization")
        request.setValue(discordUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body.data
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        }
        return request
    }
}

let discordUserAgent = "DiscordBot (https://github.com/SilicordHQ/silicord, 0.2.0)"

final class RESTSession: Sendable {
    private let session: URLSession

    init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        session = URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func invalidateAndCancel() { session.invalidateAndCancel() }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await session.data(for: request)
    }

    func bytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        try await session.bytes(for: request)
    }
}

final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        // Do not forward credentials to redirect targets.
        nil
    }
}
