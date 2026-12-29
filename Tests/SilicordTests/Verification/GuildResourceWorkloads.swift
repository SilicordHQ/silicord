import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(3)), .enabled(if: ProcessInfo.processInfo.environment["SILICORD_WORKLOAD"]?.hasPrefix("guild-resource-") == true))
struct GuildResourceWorkloads {
    private typealias Metrics = ReleaseWorkloads
    private static let guild = "1170000000000000000"
    private static let timestamp = "2026-12-19T12:13:14.123456+01:00"
    private static let role = role(1)
    private static let channel = channel(1)
    private static let thread = thread(1)
    private static let member = member(1)

    static let resourceEvents = [
        ("CHANNEL_UPDATE", channel), ("GUILD_MEMBER_UPDATE", member),
        ("GUILD_ROLE_UPDATE", #"{"guild_id":"\#(guild)","role":\#(role)}"#),
        ("THREAD_UPDATE", thread),
        ("THREAD_MEMBERS_UPDATE", #"{"id":"1174000000000000001","guild_id":"\#(guild)","member_count":5,"removed_member_ids":["1171000000000000001"]}"#),
    ]

    private static func role(_ index: Int) -> String {
        #"{"id":"\#(1_172_000_000_000_000_000 + index)","name":"Regional access group \#(index)","permissions":"18446744073709551617","position":\#(index),"color":8328831,"colors":{"primary_color":8328831},"hoist":false,"managed":false,"mentionable":false,"flags":0}"#
    }

    private static func channel(_ index: Int) -> String {
        #"{"id":"\#(1_173_000_000_000_000_000 + index)","guild_id":"\#(guild)","type":0,"name":"support-\#(index)","topic":"Discuss support tickets and keep the pinned triage notes up to date.","position":\#(index),"parent_id":"1173000000000000000","nsfw":false,"rate_limit_per_user":0,"permission_overwrites":[{"id":"\#(guild)","type":0,"allow":"0","deny":"2048"},{"id":"1172000000000000001","type":0,"allow":"2048","deny":"0"}]}"#
    }

    private static func member(_ index: Int) -> String {
        #"{"guild_id":"\#(guild)","user":{"id":"\#(1_171_000_000_000_000_000 + index)","username":"member\#(index)","global_name":"Fixture Member \#(index)","avatar":null,"discriminator":"0"},"roles":["1172000000000000001","1172000000000000002"],"nick":null,"joined_at":"\#(timestamp)","flags":0,"pending":false,"mute":false,"deaf":false,"communication_disabled_until":null}"#
    }

    private static func thread(_ index: Int) -> String {
        #"{"id":"\#(1_174_000_000_000_000_000 + index)","guild_id":"\#(guild)","type":11,"parent_id":"1173000000000000001","owner_id":"1171000000000000001","name":"Ticket \#(index) follow-up","message_count":36,"member_count":5,"total_message_sent":40,"thread_metadata":{"archived":false,"archive_timestamp":"\#(timestamp)","auto_archive_duration":1440,"locked":false,"create_timestamp":"\#(timestamp)"}}"#
    }

    static let restGuildFields = """
    "id":"\(guild)","name":"Fixture support community","icon":null,"owner_id":"1171000000000000001",
    "afk_channel_id":null,"afk_timeout":300,"widget_enabled":false,"verification_level":2,
    "default_message_notifications":1,"explicit_content_filter":2,"roles":[\((1...80).map(role).joined(separator: ","))],
    "emojis":[],"stickers":[],"features":["COMMUNITY"],"mfa_level":0,"system_channel_id":null,
    "system_channel_flags":0,"rules_channel_id":"1173000000000000001","vanity_url_code":null,
    "premium_tier":0,"preferred_locale":"en-US","nsfw_level":0,"premium_progress_bar_enabled":false,
    "approximate_member_count":24000,"approximate_presence_count":1500
    """

    private static let gatewayGuildBody = """
    {\(restGuildFields),"joined_at":"\(timestamp)","large":true,"member_count":24000,
    "channels":[\((1...120).map(channel).joined(separator: ","))],
    "members":[\((1...1500).map(member).joined(separator: ","))],
    "threads":[\((1...32).map(thread).joined(separator: ","))]}
    """

    static func frame(sequence: Int, _ name: String, _ body: String) -> String {
        #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":\#(body)}"#
    }

    @Test func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        let control = environment["SILICORD_RESOURCE_CONTROL"] == "1"
        let size = MemoryLayout<DiscordGatewayEvent>.stride
        print("guild-resource layout eventStrideB=\(size) payloadStrideB=\(MemoryLayout<DiscordGatewayEvent.Payload>.stride) "
              + "bufferSlots=256 inlineSlotBytes=\(size * 256)")
        switch environment["SILICORD_WORKLOAD"] {
        case "guild-resource-decode":
            for (name, body) in Self.resourceEvents {
                try decode(name, body: body, batchSize: 128, batches: 64, control: control)
            }
            try decode("GUILD_CREATE", body: Self.gatewayGuildBody, batchSize: 2, batches: 12, control: control)
        case "guild-resource-buffer":
            try await buffer(control: control)
        default:
            Issue.record("Unknown guild resource workload")
        }
    }

    private func decode(_ name: String, body: String, batchSize: Int, batches: Int, control: Bool) throws {
        let frame = Self.frame(sequence: 42, name, body)
        for run in 0...5 {
            try Metrics().measureBatches("resource-\(name)-\(frame.utf8.count)B", batches: run == 0 ? 2 : batches,
                                         size: batchSize, report: run > 0) {
                var checksum: UInt64 = 0
                for _ in 0..<batchSize {
                    guard case .dispatch(let dispatch) = try GatewayPayload.decode(frame),
                          dispatch.name == name, valid(dispatch.payload, control: control) else {
                        throw FixtureError.missingRequest
                    }
                    checksum &+= UInt64(dispatch.sequence)
                }
                return checksum
            }
        }
    }

    private func buffer(control: Bool) async throws {
        let fixture = try GatewayFixture()
        let events = try await fixture.connection.start()
        let socket = try await fixture.handshake(heartbeatIntervalMilliseconds: 3_600_000)
        try await socket.process(gatewayReady)
        let initialReads = socket.reads
        let before = Metrics.residentMiB()
        let begin = Metrics.clock.now
        for offset in stride(from: 0, to: 384, by: 16) {
            for index in offset..<(offset + 16) {
                let entry = index.isMultiple(of: 32) ? ("GUILD_CREATE", Self.gatewayGuildBody)
                    : Self.resourceEvents[index % Self.resourceEvents.count]
                socket.inject(Self.frame(sequence: 42 + index, entry.0, entry.1))
            }
            let target = initialReads + offset + 16
            let deadline = Metrics.clock.now.advanced(by: .seconds(10))
            while socket.reads < target && Metrics.clock.now < deadline {
                try await Metrics.clock.sleep(for: .milliseconds(1))
            }
            try #require(socket.reads == target)
        }
        let full = Metrics.residentMiB()
        var iterator = events.makeAsyncIterator()
        var previous: DiscordGatewayEvent?
        var losses: UInt64 = 0
        for sequence in 170...425 {
            let event = try #require(try await iterator.next())
            try #require(event.sequence == Int64(sequence) && valid(event.payload, control: control))
            losses += event.droppedEvents(since: previous)
            previous = event
        }
        await fixture.connection.shutdown()
        try #require(losses == 129 && !socket.hasPendingWork && fixture.time.nextSleepDelay == nil)
        print("resource-buffer published=385 retained=256 lost=\(losses) largeRetained=8 beforeMiB=\(before) "
              + "fullMiB=\(full) drainedMiB=\(Metrics.residentMiB()) peakMiB=\(Metrics.peakMiB()) "
              + "seconds=\(Metrics.seconds(begin.duration(to: Metrics.clock.now)))")
    }

    private func valid(_ payload: DiscordGatewayEvent.Payload, control: Bool) -> Bool {
        switch payload {
        case .unknown: control
        case .malformed: false
        default: !control
        }
    }
}
