import Foundation
import Synchronization

struct InteractionResponseKey: Hashable, Sendable {
    let applicationID: ApplicationID
    let interactionID: InteractionID
}

final class InteractionCredential: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    struct Token: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
        let value: String

        var description: String { "InteractionCredential.Token" }
        var debugDescription: String { description }
        var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    private let storage: Mutex<Token?>
    let major: [String]

    init(_ token: String, applicationID: ApplicationID) throws {
        guard token.utf8.count <= 1_024, DiscordRoute.encodePathComponent(token) != nil else {
            throw DiscordInteractionResponseError.invalidCredential
        }
        storage = Mutex(Token(value: token))
        major = [applicationID.description, UUID().uuidString]
    }

    func token() -> Token? { storage.withLock { $0 } }
    func invalidate() { storage.withLock { $0 = nil } }

    var description: String { "InteractionCredential" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .class) }
}

enum InteractionRoute: Sendable, Equatable {
    enum MessageOperation: Sendable {
        case get, edit, delete

        var method: DiscordHTTPMethod {
            switch self {
            case .get: .get
            case .edit: .patch
            case .delete: .delete
            }
        }
    }

    case callback(withMessage: Bool)
    case original(MessageOperation)
    case createFollowUp
    case followUp(MessageID, MessageOperation)

    var method: DiscordHTTPMethod {
        switch self {
        case .callback, .createFollowUp: .post
        case .original(let operation), .followUp(_, let operation): operation.method
        }
    }

    var expectsMessage: Bool { method != .delete && self != .callback(withMessage: false) }
    var isCallback: Bool {
        if case .callback = self { return true }
        return false
    }

    func url(for key: InteractionResponseKey, token: String) -> URL? {
        guard let encoded = DiscordRoute.encodePathComponent(token) else { return nil }
        let webhook = ["webhooks", key.applicationID.description, encoded]
        let path = switch self {
        case .callback:
            ["interactions", key.interactionID.description, encoded, "callback"]
        case .original:
            webhook + ["messages", "@original"]
        case .createFollowUp:
            webhook
        case .followUp(let id, _):
            webhook + ["messages", id.description]
        }
        let query = self == .callback(withMessage: true) ? [URLQueryItem(name: "with_response", value: "true")] : []
        return DiscordRoute.apiURL(encodedPath: path, query: query)
    }

    func rateKey(major: [String]) -> RESTRateLimiter.RouteKey {
        // @original and a follow-up ID alternate in the same message position.
        // The webhook token is represented only by its opaque local identity.
        let template: [DiscordRoute.TemplateSegment] = if isCallback {
            [.literal("interactions"), .parameter, .majorParameter, .literal("callback")]
        } else if self == .createFollowUp {
            [.literal("webhooks"), .majorParameter, .majorParameter]
        } else {
            [.literal("webhooks"), .majorParameter, .majorParameter, .literal("messages"), .parameter]
        }
        return .init(method: method, template: template, major: major)
    }
}

struct InteractionHTTPRequest: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    // Only the native networking boundary and injected offline transport need the actual URLRequest.
    let urlRequest: URLRequest

    var description: String { "InteractionHTTPRequest" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: [:]) }
}

struct InteractionHTTPReply: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let status: Int
    let headers: [String: String]
    let data: Data?

    init(_ response: HTTPURLResponse, data: Data?) {
        status = response.statusCode
        var selected: [String: String] = [:]
        for name in [
            "Date", "Retry-After", "X-RateLimit-Bucket", "X-RateLimit-Limit", "X-RateLimit-Remaining",
            "X-RateLimit-Reset", "X-RateLimit-Reset-After", "X-RateLimit-Scope", "X-RateLimit-Global",
        ] {
            if let value = response.value(forHTTPHeaderField: name), value.utf8.count <= 256 {
                selected[name] = value
            }
        }
        headers = selected
        self.data = data
    }

    var description: String { "InteractionHTTPReply(status: \(status))" }
    var debugDescription: String { description }
    var customMirror: Mirror { Mirror(self, children: ["status": status]) }
}

enum InteractionHTTPExchange: Sendable {
    case notSent
    case unconfirmed
    case reply(InteractionHTTPReply)
}

enum InteractionBeforeSend: Sendable {
    case cancelled
    case failed(DiscordInteractionResponseError)
}

enum InteractionHTTPResult: Sendable {
    case accepted(InteractionHTTPSuccess)
    case notSent(InteractionBeforeSend)
    case rejected(DiscordInteractionResponseError)
    case ambiguous(DiscordInteractionResponseError)
}

struct InteractionHTTPSuccess: Sendable {
    let message: DiscordInteractionResponseMessage?

    func decodedMessage() throws -> DiscordInteractionResponseMessage {
        guard let message else { throw DiscordInteractionResponseError.responseDecodingFailed }
        return message
    }
}

struct InteractionHTTPTransport: Sendable {
    typealias Exchange = @Sendable (InteractionHTTPRequest) async -> InteractionHTTPExchange

    let limiter: RESTRateLimiter
    private let clock: RESTClock
    private let exchange: Exchange
    private let close: @Sendable () -> Void

    init(clock: RESTClock, exchange: @escaping Exchange, close: @escaping @Sendable () -> Void = {}) {
        var policy = RESTRateLimiter.Policy()
        policy.stopOnUnauthorized = false
        limiter = RESTRateLimiter(clock: clock, policy: policy)
        self.clock = clock
        self.exchange = exchange
        self.close = close
    }

    static func live(clock: RESTClock) -> Self {
        let session = RESTSession()
        return Self(clock: clock, exchange: { request in
            guard !Task.isCancelled else { return .notSent }
            do {
                let (bytes, response) = try await session.bytes(for: request.urlRequest)
                guard let http = response as? HTTPURLResponse else {
                    bytes.task.cancel()
                    return .unconfirmed
                }
                // Once headers are known, a truncated body or cancellation cannot undo the status.
                let body = await readBody(bytes)
                return .reply(InteractionHTTPReply(http, data: body))
            } catch {
                return .unconfirmed
            }
        }, close: session.invalidateAndCancel)
    }

    func shutdown() { close() }

    func send(
        _ route: InteractionRoute, for key: InteractionResponseKey, credential: InteractionCredential,
        body: DiscordRequestBody?, deadline: RESTClock.Instant
    ) async -> InteractionHTTPResult {
        let rateKey = route.rateKey(major: credential.major)
        let deadlineError: DiscordInteractionResponseError = route.isCallback ? .acknowledgmentDeadlineExceeded : .tokenExpired
        var retries = 0
        while true {
            guard !Task.isCancelled else { return .notSent(.cancelled) }
            guard clock.now() < deadline else { return .notSent(.failed(deadlineError)) }
            guard credential.token() != nil else { return .notSent(.failed(.invalidCredential)) }

            let admission: UUID
            do {
                admission = try await limiter.acquire(rateKey, deadline: deadline)
            } catch is CancellationError {
                return .notSent(.cancelled)
            } catch RESTRateLimitAdmissionError.deadline {
                return .notSent(.failed(deadlineError))
            } catch RESTRateLimitAdmissionError.retired {
                return .notSent(.failed(.invalidCredential))
            } catch {
                return .notSent(.failed(.overloaded))
            }

            let attempt = await attempt(route, key: key, credential: credential, body: body, deadline: deadline)
            switch attempt {
            case .notSent(let reason):
                await limiter.abandon(admission, sent: false)
                if case .cancelled = reason, !Task.isCancelled, clock.now() >= deadline {
                    return .notSent(.failed(deadlineError))
                }
                return .notSent(reason)
            case .unconfirmed:
                await limiter.abandon(admission, sent: true)
                return .ambiguous(.outcomeUnknown(statusCode: nil, code: nil))
            case .reply(let reply, let token):
                let status = reply.status
                let success = (200..<300).contains(status)
                let error = success ? nil : reply.data.flatMap { try? JSONDecoder().decode(Rejection.self, from: $0) }
                let dead = !success && Self.credentialRejected(status, code: error?.code)
                if dead { credential.invalidate() }
                let advice = await record(reply, error: error, token: token.value, admission: admission)
                if success {
                    let message = route.expectsMessage ? Self.message(from: reply, route: route, token: token.value) : nil
                    return .accepted(InteractionHTTPSuccess(message: message))
                }
                if dead {
                    await limiter.retire(majors: [credential.major])
                    return .rejected(.invalidCredential)
                }
                if error?.code == 40060 || error?.code == 40043 {
                    return .ambiguous(.outcomeUnknown(statusCode: status, code: error?.code))
                }
                if status == 429 {
                    if retries < 2, !Task.isCancelled, advice.shouldRetry, let delay = advice.delay,
                       clock.now().advanced(by: .seconds(max(0.05, delay))) < deadline {
                        retries += 1
                        continue
                    }
                    return .rejected(.rateLimited(retryAfter: advice.delay, scope: advice.scope))
                }
                if Self.definitelyRejected(status, code: error?.code) {
                    return .rejected(.rejected(statusCode: status, code: error?.code))
                }
                return .ambiguous(.outcomeUnknown(statusCode: status, code: error?.code))
            }
        }
    }

    private enum Attempt: Sendable {
        case notSent(InteractionBeforeSend)
        case unconfirmed
        case reply(InteractionHTTPReply, token: InteractionCredential.Token)
    }

    private func attempt(
        _ route: InteractionRoute, key: InteractionResponseKey, credential: InteractionCredential,
        body: DiscordRequestBody?, deadline: RESTClock.Instant
    ) async -> Attempt {
        await withTaskGroup(of: Attempt?.self) { group in
            group.addTask {
                guard !Task.isCancelled else { return .notSent(.cancelled) }
                guard let token = credential.token() else { return .notSent(.failed(.invalidCredential)) }
                guard let request = Self.request(route, key: key, token: token.value, body: body, remaining: clock.now().duration(to: deadline))
                else {
                    return .notSent(.failed(clock.now() >= deadline
                        ? (route.isCallback ? .acknowledgmentDeadlineExceeded : .tokenExpired)
                        : .invalidCredential))
                }
                guard !Task.isCancelled, clock.now() < deadline else { return .notSent(.cancelled) }
                guard credential.token() != nil else { return .notSent(.failed(.invalidCredential)) }
                switch await exchange(request) {
                case .notSent: return .notSent(Task.isCancelled ? .cancelled : .failed(.notSent))
                case .unconfirmed: return .unconfirmed
                case .reply(let response): return .reply(response, token: token)
                }
            }
            group.addTask {
                try? await clock.sleep(deadline)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            // The exchange may already have received headers even if the timeout woke first.
            if let first { return first }
            return (await group.next() ?? nil) ?? .unconfirmed
        }
    }

    private static func request(
        _ route: InteractionRoute, key: InteractionResponseKey, token: String, body: DiscordRequestBody?, remaining: Duration
    ) -> InteractionHTTPRequest? {
        guard remaining > .zero else { return nil }
        guard let url = route.url(for: key, token: token) else { return nil }
        let duration = remaining.components
        let timeout = Double(duration.seconds) + Double(duration.attoseconds) / 1e18
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = route.method.rawValue
        request.setValue(discordUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body.data
            request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
        }
        return InteractionHTTPRequest(urlRequest: request)
    }

    private func record(
        _ reply: InteractionHTTPReply, error: Rejection?, token: String, admission: UUID
    ) async -> RESTRateLimiter.RetryAdvice {
        // Retain no server URL, response body or echoed credential in shared rate-limit state.
        let headers = reply.headers.filter { _, value in !Self.containsCredential(value, token: token) }
        guard let url = URL(string: "https://discord.com"),
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: headers) else {
            await limiter.abandon(admission, sent: true)
            return .init(delay: nil, scope: nil)
        }
        let payload = error.map { DiscordErrorPayload(code: $0.code, retryAfter: $0.retryAfter, global: $0.global) }
        return await limiter.complete(admission, response: response, payload: payload)
    }

    private static func credentialRejected(_ status: Int, code: Int?) -> Bool {
        status == 401 || (status == 404 && code != 10008)
            || ((400..<500).contains(status) && [10015, 10062, 50014, 50027].contains(code ?? 0))
    }

    private static func definitelyRejected(_ status: Int, code: Int?) -> Bool {
        (400..<500).contains(status) && status != 408 && status != 409 && (status != 400 || code != nil)
    }

    private struct Rejection: Decodable {
        let code: Int?
        let retryAfter: Double?
        let global: Bool?
        private enum Key: String, CodingKey { case code, global, retryAfter = "retry_after" }

        init(from decoder: any Decoder) throws {
            let fields = try decoder.container(keyedBy: Key.self)
            code = try? fields.decode(Int.self, forKey: .code)
            retryAfter = try? fields.decode(Double.self, forKey: .retryAfter)
            global = try? fields.decode(Bool.self, forKey: .global)
        }
    }

    private struct MessageBody: Decodable {
        let message: DiscordMessage
        let flags: UInt64?
        private enum Key: String, CodingKey { case flags }

        init(from decoder: any Decoder) throws {
            message = try DiscordMessage(from: decoder)
            flags = try decoder.container(keyedBy: Key.self).decodeIfPresent(UInt64.self, forKey: .flags)
        }
    }

    private struct CallbackBody: Decodable {
        struct Resource: Decodable {
            let type: Int
            let message: MessageBody?
        }
        let resource: Resource?
    }

    private static func message(from reply: InteractionHTTPReply, route: InteractionRoute, token: String) -> DiscordInteractionResponseMessage? {
        guard reply.status == 200, let data = reply.data else { return nil }
        let decoder = JSONDecoder()
        let body: MessageBody?
        if route.isCallback {
            guard let resource = (try? decoder.decode(CallbackBody.self, from: data))?.resource, resource.type == 4 else { return nil }
            body = resource.message
        } else {
            body = try? decoder.decode(MessageBody.self, from: data)
        }
        guard let body, ![body.message.content, body.message.author.username, body.message.author.avatar].contains(where: {
            $0.map { containsCredential($0, token: token) } ?? false
        }) else { return nil }
        return DiscordInteractionResponseMessage(message: body.message, flags: body.flags)
    }

    private static func containsCredential(_ text: String, token: String) -> Bool {
        text.range(of: token, options: .literal) != nil
            || text.removingPercentEncoding?.range(of: token, options: .literal) != nil
    }

    private static func readBody(_ bytes: URLSession.AsyncBytes) async -> Data? {
        let task = bytes.task
        return await withTaskCancellationHandler {
            do {
                var body = Data()
                for try await byte in bytes {
                    guard body.count < 1_048_576 else {
                        task.cancel()
                        return nil
                    }
                    body.append(byte)
                }
                return body
            } catch {
                return nil
            }
        } onCancel: {
            task.cancel()
        }
    }
}
