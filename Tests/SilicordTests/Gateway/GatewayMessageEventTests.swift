import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayMessageEventTests {
    @Test func messageCreateReusesTheReceivedMessageResources() throws {
        let fixture = DiscordRESTEndpointTests.richMessage
        guard case .messageCreate(let event) = try payload("MESSAGE_CREATE", fixture) else {
            Issue.record("Expected a typed message creation event.")
            return
        }
        let decoded = try JSONDecoder().decode(DiscordMessage.self, from: Data(fixture.utf8))
        #expect(event.message == decoded)
        #expect(event.message.embeds.first?.type == "future-embed")
        #expect(event.message.attachments.first?.filename == "fixture.ogg")
        #expect(event.message.flags?.contains(.ephemeral) == true)
    }

    @Test func partialUpdatePreservesOmissionNullAndEmptyValues() throws {
        let omitted = try messageUpdate(#"{"id":"111","channel_id":"222"}"#)
        #expect(omitted.id == MessageID(rawValue: 111))
        #expect(omitted.channelID == ChannelID(rawValue: 222))
        #expect(omitted.content == nil)
        #expect(omitted.author == nil)
        #expect(omitted.guildID == nil)
        #expect(omitted.editedTimestamp == .omitted)
        #expect(omitted.referencedMessage == .omitted)
        #expect(omitted.embeds == nil)
        #expect(omitted.attachments == nil)
        #expect(omitted.flags == nil)
        #expect(omitted.reactions == nil)
        #expect(omitted.mentionedUserIDs == nil)

        let cleared = try messageUpdate("""
        {"id":"111","channel_id":"222","edited_timestamp":null,"referenced_message":null,
         "content":"","embeds":[],"attachments":[],"components":[],"reactions":[],"mentions":[],"pinned":false,"flags":0}
        """)
        #expect(cleared.editedTimestamp == .null)
        #expect(cleared.referencedMessage == .null)
        #expect(cleared.content == "")
        #expect(cleared.embeds == [])
        #expect(cleared.attachments == [])
        #expect(cleared.flags == 0)
        #expect(cleared.components == [])
        #expect(cleared.reactions == [])
        #expect(cleared.mentionedUserIDs == [])
        #expect(cleared.isPinned == false)
    }

    @Test func suppliedUpdatePreservesContextNestedResourcesAndUnknownNumbers() throws {
        let update = try messageUpdate("""
        {"id":"111","channel_id":"222","guild_id":"444","channel_type":900,
         "author":{"id":"333","username":"fixture-author","avatar":null},"webhook_id":"333",
         "timestamp":"2026-12-27T09:30:00Z","edited_timestamp":"2026-12-27T09:30:01.125+00:00",
         "type":999,"tts":false,"flags":9223372036854775808,"content":"edited",
         "mentions":[{"id":"555","member":{"roles":[]}},{"id":"666"}],"mention_roles":["777"],
         "member":{"roles":["888"],"nick":null},"attachments":[{"id":"987","filename":"fixture.txt"}],
         "embeds":[{"footer":{"text":"fixture"},"color":1234}],
         "components":[{"type":900,"components":[{"type":901}]}],"poll":{"allow_multiselect":false},
         "reactions":[{"count":3,"count_details":{"normal":1,"burst":2},"me":true,"me_burst":false,
                       "emoji":{"id":null,"name":"🔥"},"burst_colors":["#aabbcc"]}],
         "nonce":"123","resolved":{"fixture":[18446744073709551615,-1,1.25,true,null]},
         "referenced_message":{
            "id":"110","channel_id":"222","author":{"id":"333","username":"fixture","avatar":null},
            "content":"reference","timestamp":"2026-12-27T09:30:00Z","edited_timestamp":null,
            "type":0,"pinned":false,"tts":false,"mention_everyone":false
         }}
        """)
        let timestamp = try #require(update.timestamp)
        #expect(update.editedTimestamp == .value(timestamp.addingTimeInterval(1.125)))
        #expect(update.guildID == GuildID(rawValue: 444))
        #expect(update.webhookID == WebhookID(rawValue: 333))
        #expect(update.author?.id.rawValue == 333)
        #expect(update.author?.username == "fixture-author")
        #expect(update.author?.avatar == nil)
        #expect(update.member?.roles == [RoleID(rawValue: 888)])
        #expect(update.member?.user == nil)
        #expect(update.channelType == 900)
        #expect(update.type == 999)
        #expect(update.flags == 1 << 63)
        #expect(update.isTTS == false)
        #expect(update.mentionedUserIDs == [UserID(rawValue: 555), UserID(rawValue: 666)])
        #expect(update.mentionedRoleIDs == [RoleID(rawValue: 777)])
        #expect(update.content == "edited")
        #expect(update.attachments?.first?.fields["id"] == .string("987"))
        #expect(update.embeds?.first?.fields["color"] == .integer(1234))
        #expect(update.components?.first?.fields["type"] == .integer(900))
        #expect(update.poll?.fields["allow_multiselect"] == .boolean(false))
        #expect(update.nonce == .string("123"))
        #expect(update.resolved?.fields["fixture"] == .array([
            .unsignedInteger(UInt64.max), .integer(-1), .number(1.25), .boolean(true), .null,
        ]))
        let reaction = try #require(update.reactions?.first)
        #expect(reaction.count == 3)
        #expect(reaction.countDetails.normal == 1)
        #expect(reaction.countDetails.burst == 2)
        #expect(reaction.me)
        #expect(!reaction.meBurst)
        #expect(reaction.emoji.name == "🔥")
        #expect(reaction.burstColors == ["#aabbcc"])
        guard case .value(let reference) = update.referencedMessage else {
            Issue.record("Expected a supplied referenced message.")
            return
        }
        #expect(reference.id == MessageID(rawValue: 110))
        #expect(reference.embeds.isEmpty)
        #expect(reference.attachments.isEmpty)
        #expect(reference.flags == nil)
        let nonce = try messageUpdate(#"{"id":"111","channel_id":"222","nonce":9007199254740993}"#)
        #expect(nonce.nonce == .integer(9_007_199_254_740_993))
    }

    @Test func deletesPreserveRequiredIDsAndOptionalGuild() throws {
        guard case .messageDelete(let single) = try payload("MESSAGE_DELETE", Self.delete),
              case .messageDeleteBulk(let bulk) = try payload(
                  "MESSAGE_DELETE_BULK", #"{"ids":["111","110"],"channel_id":"222","guild_id":"444"}"#
              ) else {
            Issue.record("Expected both typed deletion events.")
            return
        }
        #expect(single.id == MessageID(rawValue: 111))
        #expect(single.channelID == ChannelID(rawValue: 222))
        #expect(single.guildID == nil)
        #expect(bulk.ids == [MessageID(rawValue: 111), MessageID(rawValue: 110)])
        #expect(bulk.channelID == single.channelID)
        #expect(bulk.guildID == GuildID(rawValue: 444))
    }

    @Test func reactionAddDecodesBurstAndGuildMember() throws {
        guard case .messageReactionAdd(let add) = try payload("MESSAGE_REACTION_ADD", Self.burstAdd) else {
            Issue.record("Expected a typed reaction addition.")
            return
        }
        #expect(add.userID == UserID(rawValue: 333))
        #expect(add.channelID == ChannelID(rawValue: 222))
        #expect(add.messageID == MessageID(rawValue: 111))
        #expect(add.guildID == GuildID(rawValue: 444))
        #expect(add.member?.user?.id == add.userID)
        #expect(add.member?.roles == [RoleID(rawValue: 555)])
        #expect(add.member?.flags == 1 << 40)
        #expect(add.member?.joinedAt != nil)
        #expect(add.messageAuthorID == UserID(rawValue: 666))
        #expect(add.burst)
        #expect(add.burstColors == ["#112233", "#aabbcc"])
        #expect(add.reactionType == .burst)
        #expect(add.emoji.id == EmojiID(rawValue: 777))
        #expect(add.emoji.isAnimated == true)
        if case .custom(let name, let id) = add.emoji.reactionEmoji {
            #expect(name == "fixture_emoji")
            #expect(id == add.emoji.id)
        } else {
            Issue.record("Expected a custom route emoji.")
        }
    }

    @Test func reactionAddHandlesUnicodeAndAbsentDirectMessageContext() throws {
        guard case .messageReactionAdd(let add) = try payload("MESSAGE_REACTION_ADD", Self.normalAdd) else {
            Issue.record("Expected a typed reaction addition.")
            return
        }
        #expect(add.guildID == nil)
        #expect(add.member == nil)
        #expect(add.messageAuthorID == nil)
        #expect(add.burstColors == nil)
        #expect(!add.burst)
        #expect(add.reactionType == .normal)
        #expect(add.emoji.id == nil)
        #expect(add.emoji.isAnimated == nil)
        if case .unicode(let name) = add.emoji.reactionEmoji {
            #expect(name == "❤️")
        } else {
            Issue.record("Expected a Unicode route emoji.")
        }
    }

    @Test func reactionRemovePreservesUnknownTypeAndUnavailableName() throws {
        guard case .messageReactionRemove(let remove) = try payload("MESSAGE_REACTION_REMOVE", Self.remove) else {
            Issue.record("Expected a typed reaction removal.")
            return
        }
        #expect(remove.userID == UserID(rawValue: 333))
        #expect(remove.channelID == ChannelID(rawValue: 222))
        #expect(remove.messageID == MessageID(rawValue: 111))
        #expect(remove.guildID == nil)
        #expect(remove.burst)
        #expect(remove.type == 987)
        #expect(remove.reactionType == nil)
        #expect(remove.emoji.id == EmojiID(rawValue: 777))
        #expect(remove.emoji.name == nil)
        #expect(remove.emoji.reactionEmoji == nil)
    }

    @Test func removeAllAndRemoveEmojiHaveDistinctPayloads() throws {
        guard case .messageReactionRemoveAll(let all) = try payload(
            "MESSAGE_REACTION_REMOVE_ALL", #"{"channel_id":"222","message_id":"111","guild_id":"444"}"#
        ), case .messageReactionRemoveEmoji(let emoji) = try payload(
            "MESSAGE_REACTION_REMOVE_EMOJI",
            #"{"channel_id":"222","message_id":"111","emoji":{"id":"777","animated":true}}"#
        ) else {
            Issue.record("Expected both typed reaction clearing events.")
            return
        }
        #expect(all.channelID == ChannelID(rawValue: 222))
        #expect(all.messageID == MessageID(rawValue: 111))
        #expect(all.guildID == GuildID(rawValue: 444))
        #expect(emoji.channelID == all.channelID)
        #expect(emoji.messageID == all.messageID)
        #expect(emoji.guildID == nil)
        #expect(emoji.emoji.id == EmojiID(rawValue: 777))
        #expect(emoji.emoji.name == nil)
        #expect(emoji.emoji.isAnimated == true)
    }

    @Test func pinUpdatePreservesNullableTimestamp() throws {
        guard case .channelPinsUpdate(let omitted) = try payload("CHANNEL_PINS_UPDATE", #"{"channel_id":"222"}"#),
              case .channelPinsUpdate(let cleared) = try payload(
                  "CHANNEL_PINS_UPDATE", #"{"channel_id":"222","guild_id":"444","last_pin_timestamp":null}"#
              ),
              case .channelPinsUpdate(let supplied) = try payload(
                  "CHANNEL_PINS_UPDATE", #"{"channel_id":"222","last_pin_timestamp":"2026-12-27T10:30:00.125+01:00"}"#
              ) else {
            Issue.record("Expected typed pin updates.")
            return
        }
        #expect(omitted.channelID == ChannelID(rawValue: 222))
        #expect(omitted.guildID == nil)
        #expect(omitted.lastPinTimestamp == .omitted)
        #expect(cleared.guildID == GuildID(rawValue: 444))
        #expect(cleared.lastPinTimestamp == .null)
        let message = try messageUpdate(#"{"id":"111","channel_id":"222","edited_timestamp":"2026-12-27T09:30:00.125Z"}"#)
        #expect(supplied.lastPinTimestamp == message.editedTimestamp)
    }

    @Test func guildEmojisUpdateReusesTheCustomEmojiResource() throws {
        let body = """
        {"guild_id":"444","emojis":[{"id":"777","name":"fixture_emoji","roles":["555"],
         "user":{"id":"333","username":"fixture","discriminator":"0"},
         "require_colons":true,"managed":false,"animated":true,"available":false}]}
        """
        guard case .guildEmojisUpdate(let update) = try payload("GUILD_EMOJIS_UPDATE", body),
              case .guildEmojisUpdate(let cleared) = try payload(
                  "GUILD_EMOJIS_UPDATE", #"{"guild_id":"444","emojis":[]}"#
              ) else {
            Issue.record("Expected typed guild emoji updates.")
            return
        }
        #expect(update.guildID == GuildID(rawValue: 444))
        let emoji = try #require(update.emojis.first)
        #expect(emoji.id == EmojiID(rawValue: 777))
        #expect(emoji.name == "fixture_emoji")
        #expect(emoji.roles == [RoleID(rawValue: 555)])
        #expect(emoji.creator?.id == UserID(rawValue: 333))
        #expect(emoji.requiresColons == true)
        #expect(emoji.isManaged == false)
        #expect(emoji.isAnimated == true)
        #expect(emoji.isAvailable == false)
        #expect(cleared.emojis.isEmpty)
    }

    @Test(arguments: [
        ("MESSAGE_UPDATE", #"{"id":"111","channel_id":"222","content":null}"#),
        ("MESSAGE_UPDATE", #"{"id":"111"}"#),
        ("MESSAGE_UPDATE", #"{"id":"111","channel_id":"222","edited_timestamp":42}"#),
        ("MESSAGE_UPDATE", #"{"id":"111","channel_id":"222","embeds":[false]}"#),
        ("MESSAGE_DELETE", #"{"id":111,"channel_id":"222"}"#),
        ("MESSAGE_DELETE_BULK", #"{"ids":["111",null],"channel_id":"222"}"#),
        ("MESSAGE_REACTION_ADD", #"{"user_id":"333","channel_id":"222","message_id":"111","emoji":{"name":"🔥"},"type":0}"#),
        ("MESSAGE_REACTION_REMOVE", #"{"user_id":"333","channel_id":"222","message_id":"111","emoji":{"name":"🔥"},"burst":false,"type":"0"}"#),
        ("MESSAGE_REACTION_REMOVE_ALL", #"{"channel_id":"222"}"#),
        ("MESSAGE_REACTION_REMOVE_EMOJI", #"{"channel_id":"222","message_id":"111","emoji":{}}"#),
        ("CHANNEL_PINS_UPDATE", #"{"channel_id":"222","last_pin_timestamp":"invalid"}"#),
        ("GUILD_EMOJIS_UPDATE", #"{"guild_id":"444","emojis":[{"id":"777","name":null}]}"#),
    ])
    func malformedKnownBodiesAreNotRetained(_ name: String, _ body: String) throws {
        #expect(try payload(name, body) == .malformed)
        #expect(try payload(name, "null") == .malformed)
        #expect(try payload(name, "[]") == .malformed)
    }

    @Test func typedPayloadDiagnosticsOmitServerProvidedText() throws {
        let body = #"{"id":"111","channel_id":"222","embeds":[{"description":"fixture-private"}]}"#
        let fixtures = [
            ("MESSAGE_UPDATE", body),
            ("MESSAGE_REACTION_ADD", Self.burstAdd.replacingOccurrences(of: "fixture_emoji", with: "fixture-private")),
            ("MESSAGE_REACTION_REMOVE", Self.remove.replacingOccurrences(of: "\"name\":null", with: #""name":"fixture-private""#)),
            ("MESSAGE_REACTION_REMOVE_EMOJI", #"{"channel_id":"222","message_id":"111","emoji":{"name":"fixture-private"}}"#),
            ("GUILD_EMOJIS_UPDATE", #"{"guild_id":"444","emojis":[{"id":"777","name":"fixture-private"}]}"#),
        ]
        for (name, body) in fixtures {
            let decoded = try payload(name, body)
            #expect(decoded != .malformed)
            var reflection = ""
            dump(decoded, to: &reflection)
            #expect(!reflection.contains("fixture-private"))
            #expect(!String(describing: decoded).contains("fixture-private"))
            #expect(!String(reflecting: decoded).contains("fixture-private"))
        }
    }

    @Test func rawPartialAttachmentsDoNotExposeURLsInDiagnostics() throws {
        let update = try messageUpdate("""
            {"id":"111","channel_id":"222","attachments":[{"id":"987","url":"https://example.test?hm=fixture-private"}]}
            """)
        #expect(update.attachments?.first?.fields["url"] == .string("https://example.test?hm=fixture-private"))
        expectRedacted(update.attachments, markers: ["fixture-private"])
    }

    @Test func mixedDispatchesStayOrderedAcrossResumeAndOverflowWithHeartbeats() async throws {
        let f = try GatewayFixture()
        let events = try await f.connection.start()
        let first = try await f.handshake()
        try await first.process(gatewayReady)
        try await first.process(Self.frame("MESSAGE_UPDATE", Self.partial, sequence: 42))
        try await first.process(dispatch(43))
        try await first.process(dispatch(44, name: "MESSAGE_REACTION_ADD"))
        try await f.advance(.seconds(2))
        try await first.waitForWrites(2)
        #expect(first.writes.last == GatewayOutput(opcode: 1, sequence: 44))
        try await first.process(gatewayACK)

        var iterator = events.makeAsyncIterator()
        let ready = try #require(await iterator.next())
        let update = try #require(await iterator.next())
        let unknown = try #require(await iterator.next())
        let malformed = try #require(await iterator.next())
        #expect(update.payload == (try payload("MESSAGE_UPDATE", Self.partial)))
        #expect(unknown.name == "FUTURE_EVENT")
        #expect(malformed.payload == .malformed)
        #expect([ready, update, unknown, malformed].map(\.deliveryIndex) == [1, 2, 3, 4])

        first.inject(gatewayReconnect)
        let second = try await f.handshake(socket: 1)
        #expect(second.writes == [GatewayOutput(opcode: 6, sequence: 44, resumeIsValid: true)])
        try await second.process(Self.frame("MESSAGE_REACTION_REMOVE", Self.remove, sequence: 45))
        try await second.process(dispatch(46, name: "RESUMED"))
        let replayed = try #require(await iterator.next())
        let resumed = try #require(await iterator.next())
        #expect(replayed.payload == (try payload("MESSAGE_REACTION_REMOVE", Self.remove)))
        #expect(resumed.payload == .resumed(DiscordGatewayResumed()))
        #expect(replayed.sessionIndex == ready.sessionIndex)
        #expect(resumed.sessionIndex == ready.sessionIndex)
        #expect([replayed.sequence, resumed.sequence] == [45, 46])
        #expect([replayed.deliveryIndex, resumed.deliveryIndex] == [5, 6])

        for sequence in 47...306 { second.inject(Self.mixedFrame(sequence)) }
        try await second.process(#"{"op":1}"#)
        try await second.waitForWrites(2)
        #expect(second.writes.last == GatewayOutput(opcode: 1, sequence: 306))
        try await second.process(gatewayACK)
        await f.connection.shutdown()

        var previous = resumed
        for sequence in 51...306 {
            let event = try #require(await iterator.next())
            #expect(event.sequence == Int64(sequence))
            #expect(event.sessionIndex == ready.sessionIndex)
            #expect(event.droppedEvents(since: previous) == (sequence == 51 ? 4 : 0))
            switch sequence % 4 {
            case 0: #expect(event.payload == (try payload("MESSAGE_DELETE", Self.delete)))
            case 1: #expect(event.name == "FUTURE_EVENT")
            case 2: #expect(event.payload == .malformed)
            default: #expect(event.payload == (try payload("MESSAGE_REACTION_ADD", Self.normalAdd)))
            }
            previous = event
        }
        #expect(try await iterator.next() == nil)
        #expect(!f.sockets.overlap)
        #expect(!second.hasPendingWork)
    }

    private func payload(_ name: String, _ body: String) throws -> DiscordGatewayEvent.Payload {
        guard case .dispatch(let event) = try GatewayPayload.decode(Self.frame(name, body, sequence: 42)) else {
            throw FixtureError.missingRequest
        }
        return event.payload
    }

    private func messageUpdate(_ body: String) throws -> DiscordGatewayMessageUpdate {
        guard case .messageUpdate(let event) = try payload("MESSAGE_UPDATE", body) else {
            Issue.record("Expected a typed message update.")
            throw FixtureError.missingRequest
        }
        return event
    }

    private static let partial = #"{"id":"111","channel_id":"222","edited_timestamp":null}"#
    private static let delete = #"{"id":"111","channel_id":"222"}"#
    private static let normalAdd = """
    {"user_id":"333","channel_id":"222","message_id":"111","emoji":{"id":null,"name":"❤️"},"burst":false,"type":0}
    """
    private static let burstAdd = """
    {"user_id":"333","channel_id":"222","message_id":"111","guild_id":"444",
     "member":{"user":{"id":"333","username":"fixture","discriminator":"0"},"roles":["555"],
               "joined_at":"2026-12-27T09:30:00Z","deaf":false,"mute":false,"flags":1099511627776},
     "emoji":{"id":"777","name":"fixture_emoji","animated":true},"message_author_id":"666",
     "burst":true,"burst_colors":["#112233","#aabbcc"],"type":1}
    """
    private static let remove = """
    {"user_id":"333","channel_id":"222","message_id":"111","emoji":{"id":"777","name":null},"burst":true,"type":987}
    """

    private static func frame(_ name: String, _ body: String, sequence: Int) -> String {
        #"{"op":0,"s":\#(sequence),"t":"\#(name)","d":\#(body)}"#
    }

    private static func mixedFrame(_ sequence: Int) -> String {
        switch sequence % 4 {
        case 0: frame("MESSAGE_DELETE", delete, sequence: sequence)
        case 1: dispatch(sequence)
        case 2: dispatch(sequence, name: "CHANNEL_PINS_UPDATE")
        default: frame("MESSAGE_REACTION_ADD", normalAdd, sequence: sequence)
        }
    }
}
