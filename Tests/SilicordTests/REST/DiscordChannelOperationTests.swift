import Foundation
import Testing
@testable import Silicord

@Suite
struct DiscordChannelOperationTests {
    private let channel = ChannelID(rawValue: 42)
    private let guild = GuildID(rawValue: UInt64.max)
    private let channelPath = "/channels/42"
    private var guildPath: String { "/guilds/\(guild)/channels" }

    @Test func guildListingHandlesOmittedFieldsAndNullCollection() async throws {
        let client = try mock(.get, guildPath, response: """
            [{"id":"42","type":0,"name":"fixture"},{"id":"43","type":4},{"id":"44","type":16},{"id":"45","type":54}]
            """)
        let list = try await client.guildChannels(guild)
        #expect(list.map(\.kind) == [.guildText, .guildCategory, .guildMedia, .init(rawValue: 54)])
        #expect(list.allSatisfy { $0.guildID == nil })
        let empty = try mock(.get, guildPath, response: "null")
        #expect(try await empty.guildChannels(guild).isEmpty)
    }

    @Test(arguments: [0, 2, 4, 5, 13, 15, 16, 117])
    func createEncodesSupportedAndFutureKinds(_ type: Int) async throws {
        let client = try mock(.post, guildPath, status: 201, response: #"{"id":"42","type":\#(type)}"#) { request in
            let json = try object(request)
            #expect(json.keys.sorted() == ["name", "type"])
            #expect(json["name"] as? String == "a")
            #expect(json["type"] as? Int == type)
        }
        let created = try await client.createGuildChannel(in: guild, with: .init(name: "a", kind: .value(.init(rawValue: type))))
        #expect(created.id == channel && created.type == type)
    }

    @Test func createDistinguishesDefaultTypeFromExplicitNull() async throws {
        let response = #"{"id":"42","type":0}"#
        let omitted = try mock(.post, guildPath, status: 201, response: response) { request in
            let json = try object(request)
            #expect(json as? [String: String] == ["name": "fixture"])
        }
        _ = try await omitted.createGuildChannel(in: guild, with: .init(name: "fixture"))

        let explicitNull = try mock(.post, guildPath, status: 201, response: response) { request in
            let json = try object(request)
            #expect(json["type"] is NSNull && json["name"] as? String == "fixture")
        }
        _ = try await explicitNull.createGuildChannel(in: guild, with: .init(name: "fixture", kind: .null))
    }

    @Test func createSerializesForumSettingsAndPartialOverwrites() async throws {
        let client = try mock(
            .post, guildPath, status: 201, response: #"{"id":"42","type":15}"#, auditHeader: "channel%20%2B%20%C3%A9"
        ) { request in
            let json = try object(request)
            #expect(json["name"] as? String == String(repeating: "a", count: 100))
            #expect(json["topic"] as? String == String(repeating: "t", count: 1024))
            #expect(json["rate_limit_per_user"] as? Int == 21_600)
            #expect(json["default_thread_rate_limit_per_user"] as? Int == 0)
            #expect(json["default_auto_archive_duration"] as? Int == 10_080)
            #expect(json["parent_id"] is NSNull && json["position"] as? Int == 0)
            #expect(json["nsfw"] as? Bool == false && json["flags"] as? UInt64 == (1 << 63) | (1 << 4))
            #expect(json["default_sort_order"] as? Int == 2 && json["default_forum_layout"] as? Int == 82)
            let reaction = try #require(json["default_reaction_emoji"] as? [String: Any])
            #expect(reaction["emoji_name"] as? String == "🌱" && reaction["emoji_id"] == nil)
            let tags = try #require(json["available_tags"] as? [[String: Any]])
            #expect(tags.count == 20)
            #expect(tags.first?["id"] == nil && tags.first?["moderated"] == nil)
            #expect(tags.first?["name"] as? String == String(repeating: "t", count: 20))
            #expect(tags.first?["emoji_id"] as? String == "17" && tags.first?["emoji_name"] is NSNull)
            let overwrites = try #require(json["permission_overwrites"] as? [[String: Any]])
            #expect(overwrites.first?["id"] as? String == "18446744073709551615")
            #expect(overwrites.first?["type"] as? Int == 0)
            #expect(overwrites.first?["allow"] as? String == "00018446744073709551617")
            #expect(overwrites.first?["deny"] is NSNull)
            #expect(overwrites.last?["type"] as? Int == 1)
            #expect(overwrites.last?["allow"] == nil && overwrites.last?["deny"] == nil)
        }
        var settings = DiscordGuildChannelSettings()
        settings.topic = .value(String(repeating: "t", count: 1024))
        settings.rateLimitPerUser = .value(21_600)
        settings.defaultThreadRateLimitPerUser = .value(0)
        settings.defaultAutoArchiveDuration = .value(10_080)
        settings.parentID = .null
        settings.position = .value(0)
        settings.isNSFW = .value(false)
        settings.flags = .value([.requireTag, .init(rawValue: 1 << 63)])
        settings.defaultSortOrder = .value(2)
        settings.defaultForumLayout = .value(82)
        settings.defaultReactionEmoji = .value(.init(emojiName: "🌱"))
        settings.availableTags = .value([.init(
            name: String(repeating: "t", count: 20), emoji: .value(.init(emojiID: .init(rawValue: 17)))
        )] + (1...19).map { .init(name: "Tag \($0)") })
        settings.permissionOverwrites = .value([
            .init(target: .role(.init(rawValue: UInt64.max)),
                  allow: .value(try #require(DiscordPermissionBits("00018446744073709551617"))), deny: .null),
            .init(target: .member(.init(rawValue: 88))),
        ])
        let created = try await client.createGuildChannel(
            in: guild, with: .init(name: String(repeating: "a", count: 100), kind: .value(.guildForum), settings: settings),
            auditLogReason: "channel + é"
        )
        #expect(created.kind == .guildForum)
    }

    @Test func modifyOmitsUnsetFieldsAndPreservesNullEmptyAndValues() async throws {
        let unchanged = try mock(.patch, channelPath, response: #"{"id":"42","type":0}"#) { request in
            let json = try object(request)
            #expect(json.isEmpty)
        }
        _ = try await unchanged.modifyChannel(channel, with: .init())

        let voice = try mock(.patch, channelPath, response: #"{"id":"42","type":13}"#, auditHeader: "stage") { request in
            let json = try object(request)
            #expect(json.keys.sorted() == ["bitrate", "parent_id", "permission_overwrites", "rtc_region", "user_limit", "video_quality_mode"])
            #expect(json["parent_id"] is NSNull && json["rtc_region"] is NSNull)
            #expect((json["permission_overwrites"] as? [[String: Any]])?.isEmpty == true)
            #expect(json["bitrate"] as? Int == 64_000 && json["user_limit"] as? Int == 10_000)
            #expect(json["video_quality_mode"] as? Int == 7)
        }
        var settings = DiscordGuildChannelSettings()
        settings.parentID = .null
        settings.rtcRegion = .null
        settings.permissionOverwrites = .value([])
        settings.bitrate = .value(64_000)
        settings.userLimit = .value(10_000)
        settings.videoQualityMode = .value(7)
        _ = try await voice.modifyChannel(channel, with: .init(settings: settings), currentType: .guildStageVoice, auditLogReason: "stage")

        let forum = try mock(.patch, channelPath, response: #"{"id":"42","type":15}"#) { request in
            let json = try object(request)
            #expect(json["topic"] as? String == String(repeating: "t", count: 4_096))
            #expect(json["default_reaction_emoji"] is NSNull && json["default_sort_order"] is NSNull)
            let tags = try #require(json["available_tags"] as? [[String: Any]])
            #expect(tags.first?["id"] as? String == "900")
            #expect(tags.first?["moderated"] as? Bool == false)
            #expect(tags.first?["emoji_id"] is NSNull && tags.first?["emoji_name"] is NSNull)
            #expect(tags.last?.keys.sorted() == ["name"])
        }
        settings = .init()
        settings.topic = .value(String(repeating: "t", count: 4_096))
        settings.defaultReactionEmoji = .null
        settings.defaultSortOrder = .null
        settings.availableTags = .value([
            .init(id: .init(rawValue: 900), name: "Existing", moderated: .value(false), emoji: .null),
            .init(name: "New"),
        ])
        _ = try await forum.modifyChannel(channel, with: .init(settings: settings), currentType: .guildForum)

        let converted = try mock(.patch, channelPath, response: #"{"id":"42","type":5}"#) { request in
            let json = try object(request)
            #expect(json["type"] as? Int == 5 && json["topic"] is NSNull)
        }
        settings = .init()
        settings.topic = .null
        let announcement = try await converted.modifyChannel(
            channel, with: .init(convertTo: .guildAnnouncement, settings: settings), currentType: .guildText
        )
        #expect(announcement.kind == .guildAnnouncement)
    }

    @Test func threadModifyAndExplicitDeleteUseTheChannelRoute() async throws {
        let response = #"{"id":"42","type":11,"thread_metadata":{"archived":false}}"#
        let patch = try mock(.patch, channelPath, response: response, auditHeader: "thread") { request in
            let json = try object(request)
            #expect(json["archived"] as? Bool == false && json["rate_limit_per_user"] is NSNull)
            #expect(json["applied_tags"] as? [String] == ["1", "2", "3", "4", "5"])
            #expect(json["auto_archive_duration"] as? Int == 60 && json["locked"] == nil)
        }
        var edit = DiscordThreadEdit()
        edit.archived = false
        edit.rateLimitPerUser = .null
        edit.appliedTags = (1...5).map(ForumTagID.init(rawValue:))
        edit.autoArchiveDuration = 60
        let updated = try await patch.modifyThreadChannel(channel, with: edit, auditLogReason: "thread")
        #expect(updated.kind == .publicThread)

        for type in [0, 1, 4, 11] {
            let delete = try mock(.delete, channelPath, response: #"{"id":"42","type":\#(type)}"#, auditHeader: "remove")
            #expect(try await delete.deleteChannel(channel, auditLogReason: "remove").type == type)
        }
    }

    @Test func reorderUsesAnArrayAndDistinguishesOmittedAndNullParent() async throws {
        let client = try mock(.patch, guildPath, status: 204, auditHeader: "reorder") { request in
            let data = try #require(request.httpBody)
            let edits = try #require(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
            #expect(edits.count == 2)
            #expect(edits.first?["id"] as? String == "42" && edits.first?["position"] as? Int == 0)
            #expect(edits.first?["parent_id"] == nil && edits.first?["lock_permissions"] == nil)
            #expect(edits.last?["id"] as? String == "43" && edits.last?["position"] is NSNull)
            #expect(edits.last?["parent_id"] is NSNull && edits.last?["lock_permissions"] as? Bool == false)
        }
        try await client.modifyGuildChannelPositions(in: guild, with: [
            .init(id: channel, position: .value(0)),
            .init(id: .init(rawValue: 43), position: .null, parentID: .null, lockPermissions: .value(false)),
        ], auditLogReason: "reorder")
    }

    @Test func setAndRemoveOverwriteUseTargetPathAndEmptyResponses() async throws {
        let target = DiscordChannelOverwriteTarget.role(.init(rawValue: UInt64.max))
        let client = try mock(.put, channelPath + "/permissions/18446744073709551615", status: 204, auditHeader: "allow") { request in
            let json = try object(request)
            #expect(json.keys.sorted() == ["allow", "deny", "type"])
            #expect(json["type"] as? Int == 0)
            #expect(json["allow"] as? String == "340282366920938463463374607431768211456" && json["deny"] is NSNull)
        }
        try await client.setChannelPermissionOverwrite(.init(
            target: target, allow: .value(try #require(DiscordPermissionBits("340282366920938463463374607431768211456"))),
            deny: .null
        ), in: channel, auditLogReason: "allow")

        let member = DiscordChannelOverwriteTarget.member(.init(rawValue: 77))
        let memberClient = try mock(.put, channelPath + "/permissions/77", status: 204) { request in
            let json = try object(request)
            #expect(json as? [String: Int] == ["type": 1])
        }
        try await memberClient.setChannelPermissionOverwrite(.init(target: member), in: channel)

        let remove = try mock(.delete, channelPath + "/permissions/77", status: 204, auditHeader: "remove")
        try await remove.deleteChannelPermissionOverwrite(for: member, in: channel, auditLogReason: "remove")
    }

    @Test func validationRejectsInvalidRequestsBeforeSending() async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid channel request reached the transport")
            throw FixtureError.missingRequest
        }
        for invalidName in ["", String(repeating: "a", count: 101)] {
            await #expect(throws: DiscordChannelRequestError.invalidName) {
                try await client.createGuildChannel(in: guild, with: .init(name: invalidName))
            }
        }
        for kind: DiscordChannelType in [.directMessage, .groupDirectMessage, .publicThread] {
            await #expect(throws: DiscordChannelRequestError.invalidChannelType) {
                try await client.createGuildChannel(in: guild, with: .init(name: "fixture", kind: .value(kind)))
            }
        }
        await #expect(throws: DiscordChannelRequestError.invalidConversion) {
            try await client.modifyChannel(channel, with: .init(convertTo: .guildForum))
        }
        await #expect(throws: DiscordChannelRequestError.invalidConversion) {
            try await client.modifyChannel(channel, with: .init(convertTo: .guildText), currentType: .guildVoice)
        }
        await #expect(throws: DiscordChannelRequestError.invalidPosition) {
            try await client.modifyGuildChannelPositions(in: guild, with: [.init(id: channel, position: .value(-1))])
        }
        await #expect(throws: DiscordChannelRequestError.invalidParent) {
            try await client.modifyGuildChannelPositions(in: guild, with: [.init(id: channel, parentID: .value(channel))])
        }
        await #expect(throws: DiscordChannelRequestError.multipleParentChanges) {
            try await client.modifyGuildChannelPositions(in: guild, with: [
                .init(id: channel, parentID: .null), .init(id: .init(rawValue: 44), parentID: .value(.init(rawValue: 43))),
            ])
        }
        var thread = DiscordThreadEdit()
        thread.appliedTags = (1...6).map(ForumTagID.init(rawValue:))
        let invalidEdit = thread
        await #expect(throws: DiscordChannelRequestError.tooManyAppliedTags) {
            try await client.modifyThreadChannel(channel, with: invalidEdit)
        }
        await #expect(throws: DiscordMessageRequestError.invalidAuditLogReason) {
            try await client.deleteChannel(channel, auditLogReason: "")
        }
    }

    @Test(arguments: [
        InvalidSetting(.invalidTopic, kind: .guildText, \.topic, .value(String(repeating: "t", count: 1025))),
        InvalidSetting(.invalidTopic, kind: .guildForum, \.topic, .value(String(repeating: "t", count: 4097))),
        InvalidSetting(.invalidSlowmode, \.rateLimitPerUser, .value(21_601)),
        InvalidSetting(.invalidSlowmode, \.defaultThreadRateLimitPerUser, .value(-1)),
        InvalidSetting(.invalidAutoArchiveDuration, \.defaultAutoArchiveDuration, .value(61)),
        InvalidSetting(.invalidBitrate, \.bitrate, .value(7_999)),
        InvalidSetting(.invalidBitrate, kind: .guildStageVoice, \.bitrate, .value(64_001)),
        InvalidSetting(.invalidUserLimit, kind: .guildVoice, \.userLimit, .value(100)),
        InvalidSetting(.invalidUserLimit, kind: .guildStageVoice, \.userLimit, .value(10_001)),
        InvalidSetting(.tooManyOverwrites, \.permissionOverwrites,
                       .value(Array(repeating: .init(target: .role(.init(rawValue: 1))), count: 101))),
        InvalidSetting(.tooManyAvailableTags, \.availableTags, .value(Array(repeating: .init(name: "tag"), count: 21))),
        InvalidSetting(.invalidTagName, \.availableTags, .value([.init(name: String(repeating: "a", count: 21))])),
        InvalidSetting(.invalidReactionEmoji, \.defaultReactionEmoji, .value(.init(emojiName: ""))),
    ])
    func sharedSettingBoundaries(test: InvalidSetting) async throws {
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { _ in
            Issue.record("Invalid channel setting reached the transport")
            throw FixtureError.missingRequest
        }
        await #expect(throws: test.error) {
            try await client.modifyChannel(channel, with: .init(settings: test.settings), currentType: test.kind)
        }
    }

    struct InvalidSetting: CustomTestStringConvertible, Sendable {
        let error: DiscordChannelRequestError
        let kind: DiscordChannelType?
        let settings: DiscordGuildChannelSettings

        var testDescription: String { String(describing: error) }

        init<Value>(
            _ error: DiscordChannelRequestError, kind: DiscordChannelType? = nil,
            _ keyPath: WritableKeyPath<DiscordGuildChannelSettings, Value>, _ value: Value
        ) {
            self.error = error
            self.kind = kind
            var settings = DiscordGuildChannelSettings()
            settings[keyPath: keyPath] = value
            self.settings = settings
        }
    }

    @Test func preservesDiscordErrorCodesAndRejectsMalformedResponses() async throws {
        let denied = try mock(.put, channelPath + "/permissions/1", status: 403,
                              response: #"{"code":50013,"message":"Missing Permissions"}"#) { _ in }
        let permission = await #expect(throws: DiscordAPIError.self) {
            try await denied.setChannelPermissionOverwrite(.init(target: .role(.init(rawValue: 1))), in: channel)
        }
        #expect(permission?.statusCode == 403 && permission?.code == 50013)

        let unknown = try mock(.delete, channelPath, status: 404, response: #"{"code":10003,"message":"Unknown Channel"}"#)
        let error = await #expect(throws: DiscordAPIError.self) { try await unknown.deleteChannel(channel) }
        #expect(error?.statusCode == 404 && error?.code == 10003)

        let malformed = try mock(.get, channelPath, response: """
            {"id":"42","type":0,"permission_overwrites":[{"id":"1","type":0,"allow":123,"deny":"0"}]}
            """)
        await #expect(throws: DiscordRESTError.decodingFailed) { try await malformed.channel(channel) }

        let empty = try mock(.delete, channelPath, status: 204)
        await #expect(throws: DiscordRESTError.emptyResponse) { try await empty.deleteChannel(channel) }
    }

    @Test func overwriteTargetsShareChannelCooldownAndQueuedCancellation() async throws {
        let fixture = try RESTFixture()
        let initial = Task {
            try await fixture.client.setChannelPermissionOverwrite(.init(target: .role(.init(rawValue: 1))), in: channel)
        }
        defer { initial.cancel() }
        try await fixture.waitForRequests(1)
        try await fixture.transport.respond(0, headers: [
            "X-RateLimit-Bucket": "overwrite", "X-RateLimit-Limit": "1",
            "X-RateLimit-Remaining": "0", "X-RateLimit-Reset-After": "2",
        ])
        try await initial.value

        let queued = Task {
            try await fixture.client.setChannelPermissionOverwrite(.init(target: .member(.init(rawValue: 2))), in: channel)
        }
        defer { queued.cancel() }
        try await fixture.waitForQueue(1)

        let other = Task {
            try await fixture.client.setChannelPermissionOverwrite(
                .init(target: .member(.init(rawValue: 2))), in: .init(rawValue: 43)
            )
        }
        defer { other.cancel() }
        try await fixture.waitForRequests(2)
        try await fixture.transport.respond(1)
        try await other.value
        queued.cancel()
        await #expect(throws: CancellationError.self) { try await queued.value }
        try await fixture.waitForQueue(0)
        #expect(await fixture.transport.count == 2)
    }

    private func mock(
        _ method: DiscordHTTPMethod, _ path: String, status: Int = 200, response: String = "",
        auditHeader: String? = nil, inspect: (@Sendable (URLRequest) throws -> Void)? = nil
    ) throws -> DiscordRESTClient {
        try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            #expect(request.url?.absoluteString == "https://discord.com/api/v10" + path)
            #expect(request.httpMethod == method.rawValue)
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
            #expect(request.value(forHTTPHeaderField: "X-Audit-Log-Reason") == auditHeader)
            if let inspect {
                #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
                try inspect(request)
            } else {
                #expect(request.httpBody == nil)
            }
            return try httpResponse(request.url, status: status, body: response)
        }
    }
}

private func object(_ request: URLRequest) throws -> [String: Any] {
    let data = try #require(request.httpBody)
    return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
}
