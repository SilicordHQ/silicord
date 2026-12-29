import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayThreadEventTests {
    @Test func listSyncDistinguishesGuildWideEmptyAndScopedSyncs() throws {
        let guildWide = #"{"guild_id":"300","threads":[{"id":"200","type":12,"parent_id":"100"},{"id":"201","type":11}],"members":[{"id":"200","join_timestamp":"2026-12-19T11:00:00Z","flags":0}]}"#
        let noParents = #"{"guild_id":"300","channel_ids":[],"threads":[],"members":[]}"#
        let noThreads = #"{"guild_id":"300","channel_ids":["100","101"],"threads":[],"members":[]}"#
        guard case .threadListSync(let synced) = try payload("THREAD_LIST_SYNC", guildWide),
              case .threadListSync(let empty) = try payload("THREAD_LIST_SYNC", noParents),
              case .threadListSync(let scoped) = try payload("THREAD_LIST_SYNC", noThreads) else {
            Issue.record("Expected typed thread list syncs.")
            return
        }
        #expect(synced.guildID == GuildID(rawValue: 300))
        #expect(synced.channelIDs == nil)
        #expect(synced.threads.map(\.id.rawValue) == [200, 201])
        #expect(synced.members.count == 1 && synced.members.first?.threadID == ChannelID(rawValue: 200))
        #expect(synced.members.first?.userID == nil)
        #expect(empty.channelIDs == [] && empty.threads.isEmpty && empty.members.isEmpty)
        #expect(scoped.channelIDs?.map(\.rawValue) == [100, 101] && scoped.threads.isEmpty)
    }

    @Test func currentUserMembershipIsDecodedFromTheFlatUpdate() throws {
        let body = #"{"id":"18446744073709551615","guild_id":"300","join_timestamp":"2026-12-19T11:00:00Z","flags":9223372036854775808}"#
        guard case .threadMemberUpdate(let update) = try payload("THREAD_MEMBER_UPDATE", body) else {
            Issue.record("Expected a typed update for the current user's membership.")
            return
        }
        #expect(update.guildID == GuildID(rawValue: 300))
        #expect(update.membership.threadID?.rawValue == UInt64.max)
        #expect(update.membership.flags == 1 << 63)
        #expect(update.membership.userID == nil && update.membership.member == nil)
    }

    @Test func multiMemberUpdatesPreservePartialProfilesPresenceAndOptionalChanges() throws {
        let body = #"""
        {"id":"200","guild_id":"300","member_count":50,"added_members":[
            {"id":"200","user_id":"18446744073709551615","join_timestamp":"2026-12-19T11:00:00Z","flags":0,
             "member":{"nick":"Fixture","roles":[]},"presence":null},
            {"id":"200","user_id":"105","join_timestamp":"2026-12-19T11:00:00Z","flags":1,
             "presence":{"user":{"id":"105"},"status":"online"}},
            {"join_timestamp":"2026-12-19T11:00:00Z","flags":0}
         ],"removed_member_ids":["103","102"]}
        """#
        let omitted = #"{"id":"200","guild_id":"300","member_count":1}"#
        let empty = #"{"id":"200","guild_id":"300","member_count":0,"added_members":[],"removed_member_ids":[]}"#
        guard case .threadMembersUpdate(let update) = try payload("THREAD_MEMBERS_UPDATE", body),
              case .threadMembersUpdate(let partial) = try payload("THREAD_MEMBERS_UPDATE", omitted),
              case .threadMembersUpdate(let cleared) = try payload("THREAD_MEMBERS_UPDATE", empty) else {
            Issue.record("Expected typed membership change dispatches.")
            return
        }
        #expect(update.threadID == ChannelID(rawValue: 200) && update.guildID == GuildID(rawValue: 300))
        #expect(update.memberCount == 50)
        #expect(update.removedMemberIDs?.map(\.rawValue) == [103, 102])
        let added = try #require(update.addedMembers)
        #expect(added.map { $0.membership.userID?.rawValue } == [UInt64.max, 105, nil])
        #expect(added.first?.membership.member?.nickname == "Fixture")
        #expect(added.first?.membership.member?.roles == [])
        #expect(added.first?.membership.member?.user == nil)
        #expect(added.first?.presence == .null)
        let online = try #require(added.dropFirst().first)
        guard case .value(let presence) = online.presence else {
            Issue.record("Expected the supplied presence object.")
            return
        }
        #expect(presence.fields["status"] == .string("online"))
        #expect(added.last?.presence == .omitted && added.last?.membership.threadID == nil)
        #expect(partial.addedMembers == nil && partial.removedMemberIDs == nil)
        #expect(cleared.addedMembers == [] && cleared.removedMemberIDs == [])
        #expect(cleared.memberCount == 0)
    }

    @Test(arguments: [
        ("THREAD_LIST_SYNC", #"{"guild_id":"300","threads":[]}"#),
        ("THREAD_LIST_SYNC", #"{"guild_id":"300","channel_ids":null,"threads":[],"members":[]}"#),
        ("THREAD_MEMBER_UPDATE", #"{"id":"200","join_timestamp":"2026-12-19T11:00:00Z","flags":0}"#),
        ("THREAD_MEMBER_UPDATE", #"{"id":"200","guild_id":"300","join_timestamp":"invalid","flags":0}"#),
        ("THREAD_MEMBERS_UPDATE", #"{"id":"200","guild_id":"300","member_count":1,"removed_member_ids":null}"#),
        ("THREAD_MEMBERS_UPDATE", #"{"id":"200","guild_id":"300","member_count":1,"added_members":[{"join_timestamp":"2026-12-19T11:00:00Z","flags":0,"presence":[]}]}"#),
    ])
    func malformedBodiesDoNotFallBackToUnknown(name: String, body: String) throws {
        #expect(try payload(name, body) == .malformed)
    }

    @Test func threadEventsKeepSequenceAndReplayWithoutGuildMembersIntent() async throws {
        let fixture = try GatewayFixture(intents: [.guilds])
        let events = try await fixture.connection.start()
        let first = try await fixture.handshake()
        try await first.process(gatewayReady)
        try await first.process(frame("THREAD_LIST_SYNC", #"{"guild_id":"300","threads":[]}"#, sequence: 42))
        first.inject(gatewayReconnect)

        let second = try await fixture.handshake(socket: 1)
        #expect(second.writes == [GatewayOutput(opcode: 6, sequence: 42, resumeIsValid: true)])
        let replayed = #"{"guild_id":"300","threads":[],"members":[]}"#
        try await second.process(frame("THREAD_LIST_SYNC", replayed, sequence: 43))
        try await second.process(dispatch(44, name: "RESUMED"))
        let botJoined = #"{"id":"200","guild_id":"300","member_count":1,"added_members":[{"id":"200","user_id":"123","join_timestamp":"2026-12-19T11:00:00Z","flags":0,"presence":null}]}"#
        try await second.process(frame("THREAD_MEMBERS_UPDATE", botJoined, sequence: 45))
        await fixture.connection.shutdown()

        var observed: [DiscordGatewayEvent] = []
        for try await event in events { observed.append(event) }
        #expect(observed.map(\.sequence) == [41, 42, 43, 44, 45])
        #expect(observed.map(\.deliveryIndex) == [1, 2, 3, 4, 5])
        #expect(observed.allSatisfy { $0.sessionIndex == 1 })
        #expect(observed.dropFirst().first?.payload == .malformed)
        guard case .threadListSync? = observed.dropFirst(2).first?.payload,
              case .threadMembersUpdate(let change)? = observed.last?.payload else {
            Issue.record("Expected typed replay and bot membership dispatches.")
            return
        }
        #expect(change.addedMembers?.first?.membership.userID == UserID(rawValue: 123))
        let last = try #require(observed.last)
        #expect(last.droppedEvents(since: observed.dropLast().last) == 0)
    }

    private func frame(_ name: String, _ body: String, sequence: Int) -> String {
        #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":\#(body)}"#
    }

    private func payload(_ name: String, _ body: String) throws -> DiscordGatewayEvent.Payload {
        guard case .dispatch(let dispatch) = try GatewayPayload.decode(frame(name, body, sequence: 42)) else {
            throw FixtureError.missingRequest
        }
        #expect(dispatch.name == name && dispatch.sequence == 42)
        #expect(dispatch.ready == nil && dispatch.interactionReceipt == nil)
        return dispatch.payload
    }
}
