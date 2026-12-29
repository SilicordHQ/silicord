import Foundation
import Testing
@testable import Silicord

@Suite struct DiscordThreadOperationTests {
    private let parent = ChannelID(rawValue: 100)
    private let thread = ChannelID(rawValue: 200)
    private let user = UserID(rawValue: UInt64.max)
    private static let timestamp = "2026-12-19T12:13:14.123456789+01:00"
    private static let membership = #"{"id":"200","user_id":"18446744073709551615","join_timestamp":"2026-12-19T11:00:00Z","flags":9223372036854775808}"#

    @Test(arguments: [DiscordChannelType.guildText, .guildAnnouncement])
    func startsFromMessageWithInferredThreadKindAndAuditReason(parentType: DiscordChannelType) async throws {
        let message = MessageID(rawValue: UInt64.max)
        let kind = parentType == .guildText ? DiscordChannelType.publicThread : .announcementThread
        let client = try mock(
            .post, "/channels/100/messages/18446744073709551615/threads", status: 201,
            response: #"{"id":"\#(message)","type":\#(kind.rawValue),"parent_id":"100"}"#,
            auditHeader: "caf%C3%A9%20%2B%25"
        ) { body in
            #expect(Set(body.keys) == ["name", "auto_archive_duration", "rate_limit_per_user"])
            #expect(body["name"] as? String == String(repeating: "é", count: 100))
            #expect(body["auto_archive_duration"] as? Int == 60)
            #expect(body["rate_limit_per_user"] as? Int == 0)
        }

        let result = try await client.startThread(
            from: message, in: parent,
            with: .init(name: String(repeating: "é", count: 100), autoArchiveDuration: 60, rateLimitPerUser: .value(0)),
            parentType: parentType, auditLogReason: "café +%"
        )
        #expect(result.id.rawValue == message.rawValue)
        #expect(result.kind == kind)
    }

    @Test(arguments: [
        (DiscordStandaloneThreadKind.publicThread, DiscordChannelType.guildText, 11, 1_440, nil as Bool?),
        (.announcementThread, .guildAnnouncement, 10, 4_320, nil),
        (.privateThread(), .guildText, 12, 10_080, nil),
        (.privateThread(invitable: false), .guildText, 12, 60, false),
        (.privateThread(invitable: true), .guildText, 12, 60, true),
    ])
    func startsStandaloneWithExplicitTypeAndPrivateInvitationSetting(
        kind: DiscordStandaloneThreadKind, parentType: DiscordChannelType, type: Int, duration: Int, invitable: Bool?
    ) async throws {
        let client = try mock(
            .post, "/channels/100/threads", status: 201, response: #"{"id":"200","type":\#(type)}"#,
            auditHeader: "standalone"
        ) { body in
            #expect(body["name"] as? String == "T")
            #expect(body["auto_archive_duration"] as? Int == duration)
            #expect(body["rate_limit_per_user"] is NSNull)
            #expect(body["type"] as? Int == type)
            #expect(body["invitable"] as? Bool == invitable)
            #expect((body["invitable"] == nil) == (invitable == nil))
            #expect(body["message"] == nil && body["applied_tags"] == nil)
        }
        let response = try await client.startThread(
            in: parent, kind: kind, with: .init(name: "T", autoArchiveDuration: duration, rateLimitPerUser: .null),
            parentType: parentType, auditLogReason: "standalone"
        )
        #expect(response.type == type)
    }

    @Test(arguments: [DiscordChannelType.guildForum, .guildMedia])
    func createsForumAndMediaPostWithNestedPlainTextAndMentions(parentType: DiscordChannelType) async throws {
        let prefix = "@everyone <@100> <@&300> "
        let text = prefix + String(repeating: "é", count: 2_000 - prefix.unicodeScalars.count)
        let isMedia = parentType == .guildMedia
        let tags = isMedia ? [] : (1...5).map { ForumTagID(rawValue: UInt64($0)) }
        let mentions: Set<DiscordMentionType> = isMedia ? [.users, .roles] : []
        let initial = DiscordRESTEndpointTests.message.replacingOccurrences(of: #""id":"400""#, with: #""id":"200""#)
        let client = try mock(
            .post, "/channels/100/threads", status: 201,
            response: #"{"id":"200","type":11,"parent_id":"100","applied_tags":[],"message":\#(initial)}"#,
            auditHeader: "post%20reason"
        ) { body in
            #expect(Set(body.keys) == ["name", "rate_limit_per_user", "message", "applied_tags"])
            #expect(body["name"] as? String == "Post")
            #expect(body["rate_limit_per_user"] as? Int == 21_600)
            #expect(body["applied_tags"] as? [String] == tags.map(\.description))
            let message = try #require(body["message"] as? [String: Any])
            #expect(Set(message.keys) == ["content", "allowed_mentions"])
            #expect(message["content"] as? String == text)
            #expect(message["allowed_mentions"] as? [String: [String]] == ["parse": isMedia ? ["roles", "users"] : []])
        }
        var request = DiscordForumPostCreate(
            thread: .init(name: "Post", rateLimitPerUser: .value(21_600)), content: text, appliedTags: tags
        )
        if isMedia { request.allowedMentions = mentions }
        let result = try await client.createForumPost(in: parent, with: request, parentType: parentType, auditLogReason: "post reason")
        #expect(result.channel.kind == .publicThread)
        #expect(result.channel.id == thread && result.message.channelID == thread)
        #expect(result.message.id.rawValue == thread.rawValue && result.message.content == "hello")
    }

    @Test func activeGuildListPreservesOrderAndSparseMembershipsWithoutRequiringHasMore() async throws {
        let client = try mock(
            .get, "/guilds/300/threads/active",
            response: #"{"threads":[{"id":"201","type":11},{"id":"200","type":12}],"members":[\#(Self.membership)]}"#
        )
        let list = try await client.activeGuildThreads(in: .init(rawValue: 300))
        #expect(list.threads.map(\.id.rawValue) == [201, 200])
        #expect(list.members.count == 1 && list.members.first?.threadID == thread)
        #expect(list.members.first?.userID == user)
        #expect(list.members.first?.member == nil)
    }

    @Test func publicAndPrivateArchiveQueriesRoundTripTimestampPrecisionAndOffset() async throws {
        let client = try mock(
            .get, "/channels/100/threads/archived/public?limit=2",
            response: #"{"threads":[{"id":"201","type":10,"thread_metadata":{"archive_timestamp":"\#(Self.timestamp)"}}],"members":[],"has_more":true}"#
        )
        let first = try await client.publicArchivedThreads(in: parent, limit: 2)
        let last = try #require(first.threads.last)
        let cursor = try #require(archiveCursor(for: last))
        #expect(first.hasMore && first.members.isEmpty)
        #expect(last.kind == .announcementThread)
        #expect(cursor.timestamp == Self.timestamp)
        #expect(cursor == DiscordThreadArchiveCursor(timestamp: Self.timestamp))
        #expect(DiscordThreadArchiveCursor(timestamp: "invalid") == nil)

        let query = "?before=2026-12-19T12:13:14.123456789%2B01:00&limit=100"
        let empty = #"{"threads":[],"members":[],"has_more":false}"#
        let next = try mock(.get, "/channels/100/threads/archived/public" + query, response: empty)
        let end = try await next.publicArchivedThreads(in: parent, before: cursor, limit: 100)
        #expect(!end.hasMore && end.threads.isEmpty)
        let privateClient = try mock(.get, "/channels/100/threads/archived/private" + query, response: empty)
        #expect(try await !privateClient.privateArchivedThreads(in: parent, before: cursor, limit: 100).hasMore)
    }

    @Test func joinedPrivateArchivesPageBySnowflakeNotArchiveTime() async throws {
        let first = try mock(
            .get, "/channels/100/users/@me/threads/archived/private",
            response: #"{"threads":[{"id":"18446744073709551615","type":12}],"members":[],"has_more":true}"#
        )
        let page = try await first.joinedPrivateArchivedThreads(in: parent)
        let last = try #require(page.threads.last)
        #expect(page.hasMore && archiveCursor(for: last) == nil)
        let next = try mock(
            .get, "/channels/100/users/@me/threads/archived/private?before=18446744073709551615&limit=2",
            response: #"{"threads":[],"members":[],"has_more":false}"#
        )
        #expect(try await next.joinedPrivateArchivedThreads(in: parent, before: last.id, limit: 2).threads.isEmpty)
    }

    @Test func membershipWritesUseTheDocumentedEmptyBodyRoutes() async throws {
        let selfPath = "/channels/200/thread-members/@me"
        let userPath = "/channels/200/thread-members/18446744073709551615"
        let join = try mock(.put, selfPath, status: 204)
        try await join.joinThread(thread)
        let leave = try mock(.delete, selfPath, status: 204)
        try await leave.leaveThread(thread)
        let add = try mock(.put, userPath, status: 204)
        try await add.addThreadMember(user, to: thread)
        let remove = try mock(.delete, userPath, status: 204)
        try await remove.removeThreadMember(user, from: thread)
    }

    @Test func membershipReadsSupportV10ExpansionAndPagination() async throws {
        let path = "/channels/200/thread-members"
        let userPath = path + "/18446744073709551615"
        let expanded = #"""
        {"id":"200","user_id":"18446744073709551615","join_timestamp":"2026-12-19T11:00:00Z","flags":0,
         "member":{"user":{"id":"18446744073709551615","username":"fixture","discriminator":"0"},"nick":"Member","roles":[]}}
        """#
        let get = try mock(.get, userPath, response: Self.membership)
        let member = try await get.threadMember(user, in: thread)
        #expect(member.threadID == thread && member.userID == user && member.flags == 1 << 63)
        #expect(member.joinTimestamp.timeIntervalSince1970 == 1_797_678_000)
        #expect(member.member == nil)

        let getExpanded = try mock(.get, userPath + "?with_member=true", response: expanded)
        let expandedMember = try await getExpanded.threadMember(user, in: thread, withMember: true)
        #expect(expandedMember.member?.user?.id == user && expandedMember.member?.nickname == "Member")
        #expect(expandedMember.member?.roles == [])

        let list = try mock(.get, path, response: "[\(Self.membership)]")
        #expect(try await list.threadMembers(in: thread) == [member])
        let first = try mock(.get, path + "?with_member=true&limit=1", response: "[\(expanded)]")
        let page = try await first.threadMembers(in: thread, withMember: true, limit: 1)
        #expect(page == [expandedMember])
        let after = try #require(page.last?.userID)
        let next = try mock(.get, path + "?with_member=true&after=18446744073709551615&limit=100", response: "[]")
        #expect(try await next.threadMembers(in: thread, withMember: true, after: after, limit: 100).isEmpty)
    }

    @Test func creationRejectsInvalidTypesAndFieldBoundariesWithoutTransport() async throws {
        let client = try neverSend()
        let settings = DiscordThreadCreate(name: "Post")
        let message = MessageID(rawValue: 10)
        for type: DiscordChannelType in [.guildForum, .guildMedia, .guildVoice, .directMessage, .publicThread] {
            await #expect(throws: DiscordThreadRequestError.invalidParentType) {
                try await client.startThread(from: message, in: parent, with: settings, parentType: type)
            }
        }
        await #expect(throws: DiscordThreadRequestError.invalidParentType) {
            try await client.startThread(in: parent, kind: .privateThread(), with: settings, parentType: .guildAnnouncement)
        }
        await #expect(throws: DiscordThreadRequestError.invalidParentType) {
            try await client.startThread(in: parent, kind: .announcementThread, with: settings, parentType: .guildText)
        }
        let post = DiscordForumPostCreate(thread: settings, content: "hello")
        await #expect(throws: DiscordThreadRequestError.invalidParentType) {
            try await client.createForumPost(in: parent, with: post, parentType: .guildText)
        }
        for name in ["", String(repeating: "a", count: 101)] {
            await #expect(throws: DiscordChannelRequestError.invalidName) {
                try await client.startThread(from: message, in: parent, with: .init(name: name))
            }
        }
        await #expect(throws: DiscordChannelRequestError.invalidAutoArchiveDuration) {
            try await client.startThread(in: parent, kind: .publicThread, with: .init(name: "T", autoArchiveDuration: 61))
        }
        for slowmode in [-1, 21_601] {
            await #expect(throws: DiscordChannelRequestError.invalidSlowmode) {
                try await client.startThread(
                    in: parent, kind: .publicThread, with: .init(name: "T", rateLimitPerUser: .value(slowmode))
                )
            }
        }
        await #expect(throws: DiscordChannelRequestError.tooManyAppliedTags) {
            try await client.createForumPost(
                in: parent, with: .init(thread: settings, content: "text", appliedTags: (1...6).map { .init(rawValue: UInt64($0)) })
            )
        }
        await #expect(throws: DiscordMessageContentError.empty) {
            try await client.createForumPost(in: parent, with: .init(thread: settings, content: ""))
        }
        await #expect(throws: DiscordMessageContentError.tooLong) {
            try await client.createForumPost(in: parent, with: .init(thread: settings, content: String(repeating: "é", count: 2_001)))
        }
        for reason in ["", String(repeating: "a", count: 513)] {
            await #expect(throws: DiscordMessageRequestError.invalidAuditLogReason) {
                try await client.createForumPost(in: parent, with: post, auditLogReason: reason)
            }
        }
    }

    @Test func discoveryAndMembershipRejectInvalidPaginationWithoutTransport() async throws {
        let client = try neverSend()
        for limit in [1, 101] {
            await #expect(throws: DiscordThreadRequestError.invalidArchiveLimit) {
                try await client.publicArchivedThreads(in: parent, limit: limit)
            }
            await #expect(throws: DiscordThreadRequestError.invalidArchiveLimit) {
                try await client.joinedPrivateArchivedThreads(in: parent, limit: limit)
            }
        }
        for limit in [0, 101] {
            await #expect(throws: DiscordThreadRequestError.invalidMemberLimit) {
                try await client.threadMembers(in: thread, withMember: true, limit: limit)
            }
        }
        await #expect(throws: DiscordThreadRequestError.memberPaginationRequiresExpansion) {
            try await client.threadMembers(in: thread, limit: 1)
        }
        await #expect(throws: DiscordThreadRequestError.memberPaginationRequiresExpansion) {
            try await client.threadMembers(in: thread, after: user)
        }
    }

    @Test func surfacesStructuredDiscordErrorsAndRejectsMalformedSuccessBodies() async throws {
        let notFound = try mock(
            .get, "/channels/200/thread-members/18446744073709551615", status: 404,
            response: #"{"code":10007,"message":"Unknown Member"}"#
        )
        let missing = await #expect(throws: DiscordAPIError.self) {
            try await notFound.threadMember(user, in: thread)
        }
        #expect(missing?.statusCode == 404 && missing?.code == 10007 && missing?.message == "Unknown Member")
        let unavailable = try mock(
            .get, "/channels/100/threads/archived/private", status: 403,
            response: #"{"code":50013,"message":"Missing Permissions"}"#
        )
        let denied = await #expect(throws: DiscordAPIError.self) {
            try await unavailable.privateArchivedThreads(in: parent)
        }
        #expect(denied?.statusCode == 403 && denied?.code == 50013)

        let incomplete = try mock(.get, "/channels/100/threads/archived/public", response: #"{"threads":[],"members":[]}"#)
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await incomplete.publicArchivedThreads(in: parent)
        }
        let missingMessage = try mock(
            .post, "/channels/100/threads", status: 201, response: #"{"id":"200","type":11}"#
        ) { body in
            #expect(body["applied_tags"] == nil)
        }
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await missingMessage.createForumPost(in: parent, with: .init(thread: .init(name: "Post"), content: "hello"))
        }
    }

    @Test func channelAndMessageAPIsDoNotAdoptThreadRoutesOrBodies() async throws {
        let channels = try mock(.get, "/guilds/300/channels", response: #"[{"id":"100","type":15}]"#)
        #expect(try await channels.guildChannels(.init(rawValue: 300)).first?.kind == .guildForum)
        let lookup = try mock(
            .get, "/channels/200",
            response: #"{"id":"200","type":12,"member":{"join_timestamp":"2026-12-19T11:00:00Z","flags":0}}"#
        )
        let channel = try await lookup.channel(thread)
        guard case .thread(let details) = channel.details else {
            Issue.record("Expected an existing thread channel.")
            return
        }
        #expect(details.member?.threadID == nil && details.member?.userID == nil && details.member?.flags == 0)
        let message = try mock(.post, "/channels/200/messages", response: DiscordRESTEndpointTests.message) { body in
            #expect(Set(body.keys) == ["content", "allowed_mentions"])
            #expect(body["allowed_mentions"] as? [String: [String]] == ["parse": []])
        }
        #expect(try await message.createMessage("After creation", in: thread).channelID == thread)
    }

    private func archiveCursor(for channel: DiscordChannel) -> DiscordThreadArchiveCursor? {
        guard case .thread(let details) = channel.details else { return nil }
        return details.metadata?.archiveCursor
    }

    private func neverSend() throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid thread request reached the transport.")
            throw FixtureError.missingRequest
        }
    }

    private func mock(
        _ method: DiscordHTTPMethod, _ suffix: String, status: Int = 200, response: String = "",
        auditHeader: String? = nil, inspectBody: (@Sendable ([String: Any]) throws -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.httpMethod == method.rawValue)
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + suffix)
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)
            if let inspectBody {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                let data = try #require(request.httpBody)
                let body = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
                try inspectBody(body)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, body: response)
        }
    }
}
