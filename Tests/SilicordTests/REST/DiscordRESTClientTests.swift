import Foundation
import Synchronization
import Testing
@testable import Silicord

@Suite struct DiscordRESTClientTests {
    private struct Payload: Codable, Equatable {
        let id: ChannelID
    }

    @Test func authenticatedJSONRequestUsesTheFixedAPIOrigin() async throws {
        let route = try DiscordRoute(
            [.literal("channels"), .majorParameter("12"), .parameter("café?#%")],
            query: [URLQueryItem(name: "q", value: "a+b &c#"), URLQueryItem(name: "q", value: "second")]
        )
        let payload = Payload(id: ChannelID(rawValue: 12))
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            let authenticated = request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)"
            #expect(authenticated)
            #expect(request.url?.absoluteString ==
                "https://discord.com/api/v10/channels/12/caf%C3%A9%3F%23%25?q=a%2Bb%20%26c%23&q=second")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "User-Agent") ==
                "DiscordBot (https://github.com/SilicordHQ/silicord, \(SilicordRelease.version))")
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            #expect(request.httpBody == Data(#"{"id":"12"}"#.utf8))
            return try httpResponse(request.url, status: 201, body: #"{"id":"12"}"#)
        }

        #expect(try await client.decode(Payload.self, method: .post, from: route, body: .json(payload)) == payload)
        let descriptionIsRedacted = !String(reflecting: client).contains(fixtureToken)
        #expect(descriptionIsRedacted)
        #expect(Mirror(reflecting: client).children.isEmpty)
    }

    @Test(arguments: ["", ".", "..", "a/b", "a/\u{fe0f}b", "a\\b", "x\r\n", "//discord.com"])
    func invalidPathSegmentsAreRejected(segment: String) {
        #expect(throws: DiscordRESTError.invalidRoute) {
            try DiscordRoute([.parameter(segment)])
        }
    }

    @Test func rejectsUnsafeHeadersBeforeMakingRequests() {
        #expect(throws: DiscordRESTError.invalidToken) { try DiscordRESTClient(botToken: "Bot token") }
        #expect(throws: DiscordRESTError.invalidToken) { try DiscordRESTClient(botToken: "a\nb") }
        #expect(throws: DiscordRESTError.invalidBody) {
            try DiscordRequestBody(Data(), contentType: "application/json\r\nInjected: yes")
        }
    }

    @Test func successCanBeEmptyButJSONMustBeDecodable() async throws {
        let route = try channelRoute("1")
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            if request.httpMethod == "DELETE" { return try httpResponse(request.url) }
            return try httpResponse(request.url, status: 200, body: "not JSON")
        }

        #expect(try await client.send(.delete, to: route).isEmpty)
        await #expect(throws: DiscordRESTError.emptyResponse) {
            try await client.decode(Payload.self, method: .delete, from: route)
        }
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await client.decode(Payload.self, method: .get, from: route)
        }
    }

    @Test func errorsPreserveStructuredFieldsAndNeverEchoTheToken() async throws {
        let route = try channelRoute("1")
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            switch request.httpMethod {
            case "POST":
                return try httpResponse(request.url, status: 400, body: #"{"code":50035,"message":"Invalid form body"}"#)
            case "PATCH":
                return try httpResponse(
                    request.url, status: 403, body: #"{"code":50013,"message":"echo \#(fixtureToken)"}"#
                )
            default:
                return try httpResponse(request.url, status: 502, body: "<html>Upstream error</html>")
            }
        }

        let invalidForm = await #expect(throws: DiscordAPIError.self) { try await client.send(.post, to: route) }
        #expect(invalidForm?.statusCode == 400)
        #expect(invalidForm?.code == 50035)
        #expect(invalidForm?.message == "Invalid form body")

        let denied = await #expect(throws: DiscordAPIError.self) { try await client.send(.patch, to: route) }
        #expect(denied?.statusCode == 403)
        #expect(denied?.code == 50013)
        let messageIsOmitted = denied?.message == nil
        let errorIsRedacted = !String(reflecting: denied).contains(fixtureToken)
        #expect(messageIsOmitted)
        #expect(errorIsRedacted)

        let edgeError = await #expect(throws: DiscordAPIError.self) { try await client.send(.get, to: route) }
        #expect(edgeError?.statusCode == 502)
        #expect(edgeError?.code == nil)
    }

    @Test func postIsNotRetriedAfterAnAmbiguousFailure() async throws {
        let attempts = Mutex(0)
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            attempts.withLock { $0 += 1 }
            throw URLError(.networkConnectionLost, userInfo: [NSLocalizedDescriptionKey: fixtureToken])
        }
        let route = try channelRoute("1")
        do {
            _ = try await client.send(.post, to: route)
            Issue.record("Expected a sanitized transport failure.")
        } catch {
            let sanitized = (error as? DiscordRESTError) == .transportFailure(.networkConnectionLost)
            #expect(sanitized)
        }
        #expect(attempts.withLock { $0 } == 1)
    }

    @Test func nonHTTPResponsesReleaseTheAdmission() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            let url = try #require(request.url)
            return (Data(), URLResponse(url: url, mimeType: nil, expectedContentLength: 0, textEncodingName: nil))
        }
        let route = try channelRoute("1")
        for _ in 0..<2 {
            await #expect(throws: DiscordRESTError.nonHTTPResponse) {
                try await client.send(.get, to: route)
            }
        }
    }

    @Test func unauthorizedResponseStopsFurtherSends() async throws {
        let attempts = Mutex(0)
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            attempts.withLock { $0 += 1 }
            return try httpResponse(request.url, status: 401)
        }
        let rejected = await #expect(throws: DiscordAPIError.self) { try await client.send(.get, to: channelRoute("1")) }
        #expect(rejected?.statusCode == 401)
        await #expect(throws: DiscordRESTError.authenticationRejected) {
            try await client.send(.get, to: channelRoute("2"))
        }
        #expect(attempts.withLock { $0 } == 1)
    }
}
