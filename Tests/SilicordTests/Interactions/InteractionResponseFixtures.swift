import Foundation
import Testing
@testable import Silicord

let responseToken = "synthetic-response__018_QJ5X7Z"
let secondaryResponseToken = "synthetic-secondary__018_ND7FP4"
let responseGuildSource = guildInteractionSource

actor InteractionWireFixture {
    enum Cancellation: Equatable { case unconfirmed, notSent, waitForReply }
    private var scripted: [InteractionHTTPExchange]
    private var requests: [InteractionHTTPRequest] = []
    private var pending: [Int: CheckedContinuation<InteractionHTTPExchange, Never>] = [:]
    private(set) var cancelled: Set<Int> = []
    private let cancellation: Cancellation

    init(_ scripted: [InteractionHTTPExchange] = [], cancellation: Cancellation = .unconfirmed) {
        self.scripted = scripted
        self.cancellation = cancellation
    }

    var count: Int { requests.count }
    var pendingCount: Int { pending.count }

    func request(_ index: Int) throws -> InteractionHTTPRequest {
        guard requests.indices.contains(index) else { throw FixtureError.missingRequest }
        return requests[index]
    }

    func exchange(_ request: InteractionHTTPRequest) async -> InteractionHTTPExchange {
        let index = requests.count
        requests.append(request)
        if !scripted.isEmpty { return scripted.removeFirst() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { pending[index] = $0 }
        } onCancel: {
            Task { await self.cancel(index) }
        }
    }

    func release(_ index: Int, with result: InteractionHTTPExchange) throws {
        guard let continuation = pending.removeValue(forKey: index) else { throw FixtureError.missingRequest }
        continuation.resume(returning: result)
    }

    private func cancel(_ index: Int) {
        cancelled.insert(index)
        if cancellation != .waitForReply {
            pending.removeValue(forKey: index)?.resume(returning: cancellation == .notSent ? .notSent : .unconfirmed)
        }
    }
}

struct InteractionResponseFixture {
    let time = ManualRESTClock()
    let wire: InteractionWireFixture
    let transport: InteractionHTTPTransport
    let runtime: InteractionResponseRuntime

    init(
        _ responses: [InteractionHTTPExchange] = [], cancellation: InteractionWireFixture.Cancellation = .unconfirmed,
        capacity: Int = 4_096, maximumOperations: Int = 128
    ) {
        let wire = InteractionWireFixture(responses, cancellation: cancellation)
        self.wire = wire
        transport = InteractionHTTPTransport(clock: time.clock, exchange: wire.exchange)
        runtime = InteractionResponseRuntime(
            clock: time.clock, transport: transport, capacity: capacity, maximumOperations: maximumOperations
        )
    }

    func receipt(
        index: UInt64 = 1, receivedAgo: Duration = .zero, createdAgo: TimeInterval = 0,
        token: String = responseToken, source: String = dmInteractionSource, focusedType: Int? = nil
    ) throws -> GatewayInteractionReceipt {
        let wall = time.clock.wallNow().timeIntervalSince1970
        let ms = UInt64(((wall - createdAgo) * 1_000).rounded())
        let id = ((ms - 1_420_070_400_000) << 22) | index
        let data = if let focusedType {
            #"{"id":"400","name":"search","type":1,"options":[{"name":"query","type":\#(focusedType),"value":\#(focusedType == 3 ? #""abc""# : "1"),"focused":true}]}"#
        } else {
            defaultInteractionCommand
        }
        let frame = interactionDispatch(
            type: focusedType == nil ? 2 : 4, data: data, source: source, token: #""\#(token)""#
        ).replacingOccurrences(of: #""id":"101""#, with: #""id":"\#(id)""#)
        let dispatch = try decodedInteraction(frame, receivedAt: time.clock.now().advanced(by: .zero - receivedAgo))
        return try #require(dispatch.interactionReceipt)
    }

    func command(
        index: UInt64 = 1, receivedAgo: Duration = .zero, createdAgo: TimeInterval = 0,
        token: String = responseToken, source: String = dmInteractionSource
    ) async throws -> DiscordCommandResponder {
        let receipt = try receipt(index: index, receivedAgo: receivedAgo, createdAgo: createdAgo, token: token, source: source)
        guard case .command(let responder) = try await runtime.capability(for: receipt) else {
            throw FixtureError.missingRequest
        }
        return responder
    }

    func autocomplete(index: UInt64 = 1, focusedType: Int) async throws -> DiscordAutocompleteResponder {
        let receipt = try receipt(index: index, focusedType: focusedType)
        guard case .autocomplete(let responder) = try await runtime.capability(for: receipt) else {
            throw FixtureError.missingRequest
        }
        return responder
    }

    func waitForRequests(_ count: Int) async throws {
        try await eventually { await wire.count == count }
    }
}

func interactionReply(
    _ status: Int = 204, _ body: String? = nil, headers: [String: String] = [:]
) throws -> InteractionHTTPExchange {
    let url = try #require(URL(string: "https://discord.com/api/v10/webhooks/102/\(responseToken)"))
    let http = try #require(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers))
    return .reply(InteractionHTTPReply(http, data: body.map { Data($0.utf8) }))
}

func interactionMessage(id: Int = 500, content: String = "text", flags: Int = 0) -> String {
    """
    {"id":"\(id)","channel_id":"200","webhook_id":"102","author":{"id":"102","username":"app","avatar":null},
     "content":"\(content)","timestamp":"2026-12-27T12:00:00Z","edited_timestamp":null,
     "type":0,"pinned":false,"tts":false,"mention_everyone":false,"flags":\(flags)}
    """
}

func interactionCallbackReply(_ message: String = interactionMessage()) throws -> InteractionHTTPExchange {
    try interactionReply(200, #"{"interaction":{"id":"101","type":2},"resource":{"type":4,"message":\#(message)}}"#)
}

func expectInteractionRequest(
    _ request: InteractionHTTPRequest, method: String, path: String,
    query: String? = nil, json: String? = nil
) throws {
    let underlying = request.urlRequest
    let components = try #require(underlying.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
    let safeDestination = components.scheme == "https" && components.host == "discord.com"
        && components.port == nil && components.user == nil && components.password == nil && components.fragment == nil
    let correctPath = components.percentEncodedPath == "/api/v10" + path
    #expect(safeDestination && correctPath)
    #expect(components.percentEncodedQuery == query)
    #expect(underlying.httpMethod == method)
    #expect(underlying.value(forHTTPHeaderField: "Authorization") == nil)
    #expect(underlying.value(forHTTPHeaderField: "Cookie") == nil)
    #expect(underlying.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(underlying.value(forHTTPHeaderField: "User-Agent") ==
        "DiscordBot (https://github.com/SilicordHQ/silicord, \(SilicordRelease.version))")
    #expect(underlying.timeoutInterval > 0)
    if let json {
        let actual = try JSONDecoder().decode(DiscordGatewayObject.self, from: #require(underlying.httpBody))
        let expected = try JSONDecoder().decode(DiscordGatewayObject.self, from: Data(json.utf8))
        #expect(actual == expected)
        #expect(underlying.value(forHTTPHeaderField: "Content-Type") == "application/json")
    } else {
        #expect(underlying.httpBody == nil)
        #expect(underlying.value(forHTTPHeaderField: "Content-Type") == nil)
    }
    expectRedacted(request, markers: [responseToken, secondaryResponseToken])
}
