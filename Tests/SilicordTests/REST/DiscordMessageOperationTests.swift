import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordMessageOperationTests {
    private let channel = ChannelID(rawValue: 200)
    private let id = MessageID(rawValue: 400)
    private let message = DiscordRESTEndpointTests.message
    private let path = "/api/v10/channels/200/messages"

    @Test func createChannelMessageCanSendOnlyAnEmbed() async throws {
        let embed = try DiscordOutboundEmbed(title: "Build complete", imageURL: "https://example.org/build.png")
        let client = try mock(.post, suffix: "", response: message) { body in
            #expect(Set(body.keys) == ["embeds", "allowed_mentions"])
            let embeds = body["embeds"] as? [[String: Any]]
            #expect(embeds?.count == 1)
            #expect(embeds?.first?["title"] as? String == "Build complete")
            #expect(embeds?.first?["image"] as? [String: String] == ["url": "https://example.org/build.png"])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
        }
        #expect(try await client.createChannelMessage(.init(embeds: [embed]), in: channel).id == id)
    }

    @Test func createChannelMessagePreservesTextEmbedOrderAndMentionOptIn() async throws {
        let text = "@everyone " + String(repeating: "é", count: 1_990)
        let embeds = try [DiscordOutboundEmbed(title: "First"), DiscordOutboundEmbed(title: "Second")]
        let client = try mock(.post, suffix: "", response: message) { body in
            #expect(Set(body.keys) == ["content", "embeds", "allowed_mentions"])
            #expect(body["content"] as? String == text)
            #expect(body["embeds"] as? [[String: String]] == [["title": "First"], ["title": "Second"]])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": ["roles", "users"]])
        }
        _ = try await client.createChannelMessage(.init(content: text, embeds: embeds, allowedMentions: [.users, .roles]), in: channel)
    }

    @Test func listMessagesAndContinueFromTheOldestID() async throws {
        let older = message.replacingOccurrences(of: #""id":"400""#, with: #""id":"399""#)
        let first = try mock(.get, suffix: "?limit=100", response: "[\(message),\(older)]")
        let page = try await first.messages(in: channel, limit: 100)
        #expect(page.map(\.id.rawValue) == [400, 399])

        let last = try #require(page.last)
        let next = try mock(.get, suffix: "?before=399&limit=1", response: "[]")
        #expect(try await next.messages(in: channel, cursor: .before(last.id), limit: 1).isEmpty)
    }

    @Test func listSupportsAfterAroundAndAbsentQuery() async throws {
        let after = try mock(.get, suffix: "?after=400", response: "[]")
        _ = try await after.messages(in: channel, cursor: .after(id))
        let around = try mock(.get, suffix: "?around=400", response: "[]")
        _ = try await around.messages(in: channel, cursor: .around(id))
        let latest = try mock(.get, suffix: "", response: "[]")
        _ = try await latest.messages(in: channel)
    }

    @Test func editPreservesTextAndUsesSafeMentionDefaults() async throws {
        let content = "@everyone " + String(repeating: "é", count: 1_990)
        let client = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["content", "allowed_mentions"])
            #expect(body["content"] as? String == content)
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
        }
        let edited = try await client.editMessage(id, in: channel, with: .init(content: .value(content)))
        #expect(edited.id == id)
    }

    @Test func editPreservesOmittedNullAndEmptyFields() async throws {
        let unchanged = try mock(.patch, suffix: "/400", response: message) { #expect($0.isEmpty) }
        _ = try await unchanged.editMessage(id, in: channel, with: .init(allowedMentions: .omitted))

        let nulls = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(body.keys.count == 3)
            #expect(body["content"] is NSNull)
            #expect(body["allowed_mentions"] is NSNull)
            #expect(body["attachments"] is NSNull)
        }
        _ = try await nulls.editMessage(
            id, in: channel, with: .init(content: .null, allowedMentions: .null, retainedAttachments: .null)
        )

        let empty = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(body["content"] as? String == "")
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": ["roles", "users"]])
            #expect(body["attachments"] as? [[String: String]] == [])
        }
        _ = try await empty.editMessage(
            id, in: channel,
            with: .init(content: .value(""), allowedMentions: .value([.users, .roles]), retainedAttachments: .value([]))
        )

        let retained = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["attachments", "allowed_mentions"])
            #expect(body["attachments"] as? [[String: String]] == [["id": "900"], ["id": "800"]])
        }
        _ = try await retained.editMessage(
            id, in: channel, with: .init(retainedAttachments: .value([.init(rawValue: 900), .init(rawValue: 800)]))
        )
    }

    @Test func editChannelMessageSendsEmbedsAlongsideTheExistingEditFields() async throws {
        let client = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["content", "embeds", "allowed_mentions", "attachments"])
            #expect(body["content"] is NSNull)
            #expect(body["embeds"] as? [[String: String]] == [["title": "Replacement"]])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
            #expect(body["attachments"] as? [[String: String]] == [["id": "900"]])
        }
        let edited = try await client.editChannelMessage(
            id, in: channel, with: .init(content: .null, retainedAttachments: .value([.init(rawValue: 900)])),
            embeds: .value([DiscordOutboundEmbed(title: "Replacement")])
        )
        #expect(edited.id == id)
    }

    @Test func editChannelMessageDistinguishesOmittedNullAndEmptyEmbeds() async throws {
        let unchanged = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["allowed_mentions"])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
        }
        _ = try await unchanged.editChannelMessage(id, in: channel, embeds: .omitted)

        let null = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["embeds", "allowed_mentions"])
            #expect(body["embeds"] is NSNull)
        }
        _ = try await null.editChannelMessage(id, in: channel, embeds: .null)

        let clear = try mock(.patch, suffix: "/400", response: message) { body in
            #expect(Set(body.keys) == ["embeds", "allowed_mentions"])
            #expect(body["embeds"] as? [[String: String]] == [])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
        }
        _ = try await clear.editChannelMessage(id, in: channel, embeds: .value([]))
    }

    @Test func channelMessageWritesAcceptTenEmbedsAndSixThousandTextScalars() async throws {
        let description = String(repeating: "🧪", count: 600)
        let embeds = try Array(repeating: DiscordOutboundEmbed(description: description), count: 10)
        let inspectBody: @Sendable ([String: Any]) -> Void = { body in
            let encoded = body["embeds"] as? [[String: String]]
            #expect(encoded == Array(repeating: ["description": description], count: 10))
        }
        let create = try mock(.post, suffix: "", response: message, inspectBody: inspectBody)
        let edit = try mock(.patch, suffix: "/400", response: message, inspectBody: inspectBody)
        _ = try await create.createChannelMessage(.init(embeds: embeds), in: channel)
        _ = try await edit.editChannelMessage(id, in: channel, embeds: .value(embeds))
    }

    @Test func invalidStructuredMessagesNeverReachTheTransport() async throws {
        let client = try makeClient { _ in
            Issue.record("Invalid structured message reached the transport.")
            throw FixtureError.missingRequest
        }
        let short = try DiscordOutboundEmbed(title: "Build")
        for text in [nil, ""] as [String?] {
            await #expect(throws: DiscordMessageContentError.empty) {
                try await client.createChannelMessage(.init(content: text), in: channel)
            }
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await client.createChannelMessage(.init(content: String(repeating: "é", count: 2_001), embeds: [short]), in: channel)
        }

        let long = try DiscordOutboundEmbed(description: String(repeating: "a", count: 4_096))
        let remainder = try DiscordOutboundEmbed(footer: .init(text: String(repeating: "a", count: 1_905)))
        let invalid: [([DiscordOutboundEmbed], DiscordOutboundEmbed.ValidationError)] = [
            (Array(repeating: short, count: 11), .tooManyEmbeds),
            ([long, remainder], .totalTextTooLong),
        ]
        for (embeds, error) in invalid {
            let request = DiscordMessageCreate(embeds: embeds)
            #expect(throws: error) { try JSONEncoder().encode(request) }
            #expect(throws: DiscordRESTError.encodingFailed) { try DiscordRequestBody.json(request) }
            await #expect(throws: error) { try await client.createChannelMessage(request, in: channel) }
            await #expect(throws: error) { try await client.editChannelMessage(id, in: channel, embeds: .value(embeds)) }
        }
    }

    @Test func pinnedPageReusesTheExactTimestampAndRespectsHasMore() async throws {
        let timestamp = "2026-12-27T10:23:00.123456+01:00"
        let first = try mock(
            .get, suffix: "/pins?limit=50",
            response: #"{"items":[{"pinned_at":"\#(timestamp)","message":\#(message)}],"has_more":true}"#
        )
        let page = try await first.pinnedMessages(in: channel, limit: 50)
        let pin = try #require(page.items.first)
        #expect(pin.message.id == id)
        #expect(pin.pinnedAt.timestamp == timestamp)
        #expect(pin.pinnedAt.date > pin.message.timestamp)
        #expect(page.hasMore)
        let cursor = try #require(page.nextCursor)
        #expect(cursor == pin.pinnedAt)
        #expect(DiscordPinCursor(timestamp: timestamp) == cursor)
        #expect(DiscordPinCursor(timestamp: "not-a-timestamp") == nil)

        let next = try mock(
            .get, suffix: "/pins?before=2026-12-27T10:23:00.123456%2B01:00&limit=1",
            response: #"{"items":[{"pinned_at":"2026-12-27T09:10:00Z","message":\#(message)}],"has_more":false}"#
        )
        let last = try await next.pinnedMessages(in: channel, before: cursor, limit: 1)
        #expect(last.items.count == 1)
        #expect(!last.hasMore)
        #expect(last.nextCursor == nil)
    }

    @Test func pinsUseCurrentMutationRoutesAndAuditReason() async throws {
        let pin = try mock(.put, suffix: "/pins/400", status: 204, auditHeader: "caf%C3%A9%20%2B%25%0D%0A")
        try await pin.pinMessage(id, in: channel, auditLogReason: "café +%\r\n")
        let unpin = try mock(.delete, suffix: "/pins/400", status: 204)
        try await unpin.unpinMessage(id, in: channel)
    }

    @Test(arguments: [2, 100])
    func bulkDeletionSerializesSnowflakesAtCountBoundaries(count: Int) async throws {
        let ids = (0..<count).map { MessageID(rawValue: cutoffID.rawValue + UInt64($0)) }
        let client = try mock(.post, suffix: "/bulk-delete", status: 204, auditHeader: "cleanup") { body in
            #expect(body.keys.count == 1)
            #expect(body["messages"] as? [String] == ids.map(\.description))
        }
        try await client.bulkDeleteMessages(ids, in: channel, auditLogReason: "cleanup")
    }

    @Test func invalidRequestsNeverReachTheTransport() async throws {
        let client = try makeClient { _ in
            Issue.record("Invalid message request reached the transport.")
            throw FixtureError.missingRequest
        }
        for limit in [0, 101] {
            await #expect(throws: DiscordMessageRequestError.invalidMessageLimit) {
                try await client.messages(in: channel, limit: limit)
            }
        }
        for limit in [0, 51] {
            await #expect(throws: DiscordMessageRequestError.invalidPinLimit) {
                try await client.pinnedMessages(in: channel, limit: limit)
            }
        }
        for count in [1, 101] {
            await #expect(throws: DiscordMessageRequestError.invalidBulkDeleteCount) {
                try await client.bulkDeleteMessages(Array(repeating: cutoffID, count: count), in: channel)
            }
        }
        await #expect(throws: DiscordMessageRequestError.duplicateMessageIDs) {
            try await client.bulkDeleteMessages([cutoffID, cutoffID], in: channel)
        }
        await #expect(throws: DiscordMessageRequestError.messageTooOld) {
            try await client.bulkDeleteMessages([cutoffID, .init(rawValue: cutoffID.rawValue - 1)], in: channel)
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await client.editMessage(id, in: channel, with: .init(content: .value(String(repeating: "é", count: 2_001))))
        }
        for reason in ["", String(repeating: "a", count: 513)] {
            await #expect(throws: DiscordMessageRequestError.invalidAuditLogReason) {
                try await client.pinMessage(id, in: channel, auditLogReason: reason)
            }
        }
    }

    @Test(arguments: [
        #"{"items":[]}"#,
        #"{"items":[{"pinned_at":"bad","message":{}}],"has_more":true}"#,
    ])
    func malformedPinsDoNotDecode(response: String) async throws {
        let client = try mock(.get, suffix: "/pins", response: response)
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await client.pinnedMessages(in: channel)
        }
    }

    @Test func discordErrorsPropagateWithoutEchoingCredentials() async throws {
        let client = try mock(
            .delete, suffix: "/pins/400", status: 403,
            response: #"{"code":50013,"message":"Missing Permissions: \#(fixtureToken)"}"#
        )
        let error = await #expect(throws: DiscordAPIError.self) {
            try await client.unpinMessage(id, in: channel)
        }
        #expect(error?.statusCode == 403)
        #expect(error?.code == 50013)
        #expect(error?.message == nil)
    }

    @Test func paginationSharesChannelBucketAndCancellationRemovesWaiter() async throws {
        let fixture = try RESTFixture()
        let first = Task { try await fixture.client.messages(in: channel) }
        defer { first.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, status: 200, headers: [
            "X-RateLimit-Bucket": "history", "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
        ], body: "[]")
        _ = try await first.value

        let next = Task { try await fixture.client.messages(in: channel, cursor: .before(id), limit: 1) }
        defer { next.cancel() }
        try await fixture.waitForQueue(1)
        let other = Task { try await fixture.client.messages(in: .init(rawValue: 201)) }
        defer { other.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1, status: 200, body: "[]")
        _ = try await other.value

        next.cancel()
        await #expect(throws: CancellationError.self) { try await next.value }
        try await fixture.waitForQueue(0)

        let resumed = Task { try await fixture.client.messages(in: channel, cursor: .before(id)) }
        defer { resumed.cancel() }
        try await fixture.waitForQueue(1)
        fixture.time.advance(by: .seconds(2))
        try await fixture.waitForRequests(3)
        try await fixture.transport.respond(2, status: 200, body: "[]")
        #expect(try await resumed.value.isEmpty)
    }

    // ManualRESTClock's wall time, less exactly two weeks, in Discord epoch milliseconds.
    private var cutoffID: MessageID {
        MessageID(rawValue: (1_700_000_000_000 - 14 * 86_400_000 - 1_420_070_400_000) << 22)
    }

    private func makeClient(transport: @escaping DiscordRESTClient.Transport) throws -> DiscordRESTClient {
        try DiscordRESTClient(
            botToken: fixtureToken, limiter: RESTRateLimiter(clock: ManualRESTClock().clock), transport: transport
        )
    }

    private func mock(
        _ method: DiscordHTTPMethod, suffix: String, status: Int = 200, response: String = "",
        auditHeader: String? = nil, inspectBody: (@Sendable ([String: Any]) -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try makeClient { request in
            #expect(request.httpMethod == method.rawValue)
            #expect(request.url?.absoluteString == "https://discord.com" + self.path + suffix)
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)
            if let inspectBody {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                inspectBody(body)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, body: response)
        }
    }
}
