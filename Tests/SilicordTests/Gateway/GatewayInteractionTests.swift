import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayInteractionTests {
    @Test func guildSlashCommandPreservesScopeAndNestedTypedOptions() throws {
        let data = """
        {"id":"400","name":"inspect","type":1,"version":"401","options":[
          {"name":"tools","type":2,"options":[{"name":"inspect","type":1,"options":[
            {"name":"query","type":3,"value":"123"},
            {"name":"max","type":4,"value":9007199254740991},
            {"name":"min","type":4,"value":-9007199254740991},
            {"name":"ratio","type":10,"value":-1.25e-2},
            {"name":"enabled","type":5,"value":false},
            {"name":"user","type":6,"value":"201"},
            {"name":"channel","type":7,"value":"202"},
            {"name":"role","type":8,"value":"203"},
            {"name":"mention","type":9,"value":"203"},
            {"name":"unresolved","type":9,"value":"204"},
            {"name":"upload","type":11,"value":"18446744073709551615"},
            {"name":"future","type":91,"value":{"token":"\(interactionTokenMarker)"}}
          ]}]}],
          "resolved": {
            "users":{"201":{"id":"201","username":"selected","discriminator":"0","global_name":"Selected"}},
            "members":{"201":{"roles":["203"],"nick":"Select","joined_at":"2026-04-01T00:00:00Z","flags":0}},
            "roles":{"203":{"id":"203","name":"Staff","permissions":"16","colors":{"primary_color":42}}},
            "channels":{"202":{"id":"202","type":11,"name":"thread","permissions":"16","app_permissions":"32",
              "guild_id":"300","parent_id":"200","last_message_id":"500","flags":128,"rate_limit_per_user":3,
              "thread_metadata":{"archived":false,"auto_archive_duration":60,"archive_timestamp":"2026-04-01T00:00:00Z","locked":true}}},
            "attachments":{"18446744073709551615":{"id":"18446744073709551615","filename":"clip.ogg","title":"Clip",
              "content_type":"audio/ogg","size":321,"url":"https://example.test/clip.ogg","proxy_url":"https://example.test/proxy",
              "ephemeral":true,"duration_secs":1.5,"waveform":"AQI=","height":null}}
          }
        }
        """
        let payload = try observation(interactionDispatch(data: data, source: guildInteractionSource))
        guard case .slashCommand(let invocation) = payload,
              case .subcommandGroup(let group) = try #require(invocation.options.first).value,
              case .subcommand(let arguments) = try #require(group.first).value else {
            Issue.record("Expected a slash invocation with a group and subcommand.")
            return
        }
        #expect(invocation.interaction.id == InteractionID("101"))
        #expect(invocation.interaction.applicationID == ApplicationID("102"))
        #expect(invocation.interaction.guildID == GuildID("300"))
        #expect(invocation.interaction.channelID == ChannelID("200"))
        #expect(invocation.interaction.channel?.name == "general")
        #expect(invocation.interaction.caller.id == UserID("111"))
        #expect(invocation.interaction.member?.profile.nickname == "Caller")
        #expect(invocation.interaction.member?.permissions?.description == "18446744073709551616")
        #expect(invocation.interaction.applicationPermissions?.description == "9007199254740993")
        #expect(invocation.interaction.locale == "ja")
        #expect(invocation.interaction.guildLocale == "en-GB")
        #expect(invocation.interaction.attachmentSizeLimit == 10_000_000)
        #expect(invocation.interaction.context == .guild)
        #expect(invocation.interaction.authorizingInstallationOwners?.guild == .guild(GuildID(rawValue: 300)))
        #expect(invocation.interaction.authorizingInstallationOwners?.user == UserID("112"))
        #expect(invocation.interaction.authorizingInstallationOwners?.unrecognized[42] == InstallationOwnerID("113"))
        #expect(invocation.command.id == ApplicationCommandID("400"))
        #expect(invocation.command.version == ApplicationCommandVersion("401"))
        #expect(invocation.command.name == "inspect")
        #expect(invocation.command.kind == .chatInput)
        #expect(invocation.command.registrationScope == .global)
        #expect(arguments.map(\.value) == [
            .string("123"), .integer(9_007_199_254_740_991), .integer(-9_007_199_254_740_991), .number(-0.0125),
            .boolean(false), .user(UserID(rawValue: 201)), .channel(ChannelID(rawValue: 202)), .role(RoleID(rawValue: 203)),
            .mentionable(MentionableID(rawValue: 203)), .mentionable(MentionableID(rawValue: 204)),
            .attachment(AttachmentID(rawValue: .max)), .unsupported(type: 91),
        ])
        #expect(arguments.last?.type == 91)
        #expect(arguments.last?.kind == nil)

        let resolved = try #require(invocation.resolved)
        let userID = UserID(rawValue: 201)
        let member = try #require(resolved.members?[userID])
        #expect(resolved.users?[userID]?.globalName == "Selected")
        #expect(member.profile.roles == [RoleID(rawValue: 203)])
        #expect(member.profile.user == nil)
        #expect(member.profile.isMuted == nil)
        #expect(member.profile.joinedAt != nil)
        let thread = try #require(resolved.channels?[ChannelID(rawValue: 202)])
        #expect(thread.threadMetadata?.isLocked == true)
        #expect(thread.lastMessageID == MessageID("500"))
        #expect(thread.permissions?.description == "16")
        #expect(thread.applicationPermissions?.description == "32")
        let role = try #require(resolved.roles?[RoleID(rawValue: 203)])
        #expect(resolved.mentionable(MentionableID(rawValue: 203)) == .role(role))
        #expect(resolved.mentionable(MentionableID(rawValue: 204)) == nil)
        #expect(role.colors?.primary == 42)
        #expect(role.permissions?.description == "16")
        let attachment = try #require(resolved.attachments?[AttachmentID(rawValue: .max)])
        #expect(attachment.filename == "clip.ogg")
        #expect(attachment.contentType == "audio/ogg")
        #expect(attachment.size == 321)
        #expect(attachment.duration == 1.5)
        #expect(attachment.height == nil)
        #expect(attachment.isEphemeral == true)
        #expect(attachment.waveform == "AQI=")
        #expect(resolved.messages == nil)
        expectRedacted(payload, markers: [interactionTokenMarker])
    }

    @Test func userContextMenuSeparatesCallerTargetAndAuthorizingUser() throws {
        let data = """
        {"id":"402","name":"Inspect User","type":2,"target_id":"201",
          "resolved":{"users":{"201":{"id":"201","username":"target","discriminator":"0"}}}}
        """
        guard case .userCommand(let invocation) = try observation(interactionDispatch(data: data)) else {
            Issue.record("Expected a user context menu invocation.")
            return
        }
        #expect(invocation.command.kind == .user)
        #expect(invocation.command.registrationScope == .global)
        #expect(invocation.interaction.guildID == nil)
        #expect(invocation.interaction.channelID == ChannelID("200"))
        #expect(invocation.interaction.context == .privateChannel)
        #expect(invocation.interaction.member == nil)
        #expect(invocation.interaction.caller.id == UserID("111"))
        #expect(invocation.interaction.authorizingInstallationOwners?.guild == nil)
        #expect(invocation.interaction.authorizingInstallationOwners?.user == UserID("112"))
        #expect(invocation.targetID == UserID("201"))
        let user = try #require(invocation.targetUser)
        #expect(user.username == "target")
        #expect(invocation.targetMember == nil)
        #expect(invocation.resolved?.mentionable(MentionableID(rawValue: 201)) == .user(user))
    }

    @Test func messageContextMenuDecodesPartialMessageAndKeepsMissingTarget() throws {
        let source = """
        "user":{"id":"111","username":"caller","discriminator":"0"},"channel_id":"200",
        "context":1,"authorizing_integration_owners":{"0":"0"},"app_permissions":"34816"
        """
        let command = #""id":"403","name":"Inspect Message","type":3,"target_id":"501""#
        let data = """
        {\(command),"resolved":{"messages":{"501":{"id":"501","content":"","flags":64,"webhook_id":"600",
          "author":{"id":"600","username":"webhook","avatar":null},"attachments":[]}}}}
        """
        guard case .messageCommand(let invocation) = try observation(interactionDispatch(data: data, source: source)),
              case .messageCommand(let unresolved) = try observation(interactionDispatch(data: "{\(command)}", source: source))
        else {
            Issue.record("Expected message context menu invocations.")
            return
        }
        #expect(invocation.interaction.context == .botDM)
        #expect(invocation.interaction.authorizingInstallationOwners?.guild == .botDM)
        #expect(invocation.interaction.channel == nil)
        #expect(invocation.interaction.channelID == ChannelID("200"))
        #expect(invocation.targetID == MessageID("501"))
        let message = try #require(invocation.targetMessage)
        #expect(message.content == "")
        #expect(message.channelID == nil)
        #expect(message.timestamp == nil)
        #expect(message.flags == 64)
        #expect(message.webhookID == WebhookID("600"))
        #expect(message.author?.username == "webhook")
        #expect(message.attachments == [])
        #expect(unresolved.targetID == invocation.targetID)
        #expect(unresolved.targetMessage == nil)
        #expect(unresolved.resolved == nil)
    }

    @Test(arguments: [
        (3, #""pre""#, DiscordInteractionOption.Value.string("pre")),
        (3, #""""#, .string("")),
        (4, "9007199254740991", .integer(9_007_199_254_740_991)),
        (10, "0", .number(0)),
        (70, #""future""#, .unsupported(type: 70)),
    ])
    func autocompletePreservesOnlySuppliedArguments(type: Int, value: String, expected: DiscordInteractionOption.Value) throws {
        let data = """
        {"id":"404","name":"inspect","type":1,"guild_id":"300","options":[
          {"name":"group","type":2,"options":[{"name":"sub","type":1,"options":[
            {"name":"filled","type":5,"value":true},
            {"name":"edited","type":\(type),"value":\(value),"focused":true}
          ]}]}]}
        """
        guard case .autocomplete(let invocation) = try observation(interactionDispatch(type: 4, data: data, source: guildInteractionSource)),
              case .subcommandGroup(let group) = try #require(invocation.options.first).value,
              case .subcommand(let arguments) = try #require(group.first).value else {
            Issue.record("Expected autocomplete with a nested option tree.")
            return
        }
        #expect(invocation.command.registrationScope == .guild(GuildID(rawValue: 300)))
        #expect(invocation.interaction.guildID == GuildID("300"))
        #expect(arguments.map(\.name) == ["filled", "edited"])
        #expect(arguments.first?.value == .boolean(true))
        #expect(arguments.first?.isFocused == false)
        #expect(invocation.focusedOption.name == "edited")
        #expect(invocation.focusedOption.isFocused)
        #expect(invocation.focusedOption.value == expected)
        #expect(invocation.resolved == nil)
    }

    @Test(arguments: [
        #"{"name":"x","type":4,"value":9007199254740990.1}"#,
        #"{"name":"x","type":4,"value":1.00000000000000001}"#,
        #"{"name":"x","type":4,"value":9007199254740992}"#,
        #"{"name":"x","type":4,"value":"1"}"#,
        #"{"name":"x","type":4,"value":true}"#,
        #"{"name":"x","type":10,"value":1e999}"#,
        #"{"name":"x","type":10,"value":9007199254740994}"#,
        #"{"name":"x","type":3,"value":1}"#,
        #"{"name":"x","type":5,"value":1}"#,
        #"{"name":"x","type":6,"value":123}"#,
        #"{"name":"x","type":11,"value":"18446744073709551616"}"#,
        #"{"name":"x","type":3.00000000000000001,"value":"x"}"#,
        #"{"name":"x","type":3,"value":null}"#,
        #"{"name":"x","type":3,"value":"x","options":[]}"#,
        #"{"name":"x","type":1,"value":1}"#,
        #"{"name":"x","type":1,"options":[{"name":"y","type":2}]}"#,
        #"{"name":"x","type":3,"value":"x","focused":true}"#,
    ])
    func malformedOptionsDoNotCoerceTheirWireValues(_ option: String) throws {
        let data = #"{"id":"400","name":"inspect","type":1,"options":[\#(option)]}"#
        let payload = try observation(interactionDispatch(data: data))
        guard case .malformed(let header) = payload else {
            Issue.record("Expected a malformed option, not a coerced value.")
            return
        }
        #expect(header.id == InteractionID("101"))
        #expect(header.commandID == ApplicationCommandID("400"))
        expectRedacted(payload, markers: [interactionTokenMarker])
    }

    @Test(arguments: [
        #"{"users":{"bad-id":{"id":"201","username":"target","discriminator":"0"}}}"#,
        #"{"users":{"202":{"id":"201","username":"target","discriminator":"0"}}}"#,
        #"{"roles":{"01":{"id":"1"},"1":{"id":"1"}}}"#,
    ])
    func invalidResolutionKeysDoNotResolveAnUnrelatedResource(_ resolved: String) throws {
        let data = #"{"id":"400","name":"inspect","type":1,"resolved":\#(resolved)}"#
        guard case .malformed = try observation(interactionDispatch(data: data)) else {
            Issue.record("Expected malformed resolved data.")
            return
        }
    }

    @Test func noOptionSlashCommandAndEmptyResolutionDecode() throws {
        let data = #"{"id":"400","name":"inspect","type":1,"resolved":{"users":{}}}"#
        let source = #"\#(dmInteractionSource),"context":82"#
        guard case .slashCommand(let invocation) = try observation(interactionDispatch(data: data, source: source)) else {
            Issue.record("Expected a slash command without arguments.")
            return
        }
        #expect(invocation.options.isEmpty)
        #expect(invocation.interaction.contextType == 82)
        #expect(invocation.interaction.context == nil)
        #expect(invocation.resolved?.users == [:])
        #expect(invocation.resolved?.members == nil)
    }

    @Test(arguments: [
        "[]",
        #"[{"name":"a","type":3,"value":"x"},{"name":"b","type":4,"value":1}]"#,
        #"[{"name":"a","type":3,"value":"x","focused":true},{"name":"b","type":4,"value":1,"focused":true}]"#,
        #"[{"name":"a","type":4,"value":"-","focused":true}]"#,
    ])
    func malformedAutocompleteIsNotRunnable(_ options: String) throws {
        let frame = interactionDispatch(type: 4, data: #"{"id":"400","name":"inspect","type":1,"options":\#(options)}"#)
        let parsed = try decodedInteraction(frame, receivedAt: ContinuousClock().now)
        guard case .interactionCreate(.malformed) = parsed.payload else {
            Issue.record("Expected malformed autocomplete.")
            return
        }
        #expect(parsed.interactionReceipt == nil)
    }
}

let interactionTokenMarker = "synthetic-response-token__017_6FK4_MY3Q"
let defaultInteractionCommand = #"{"id":"400","name":"inspect","type":1}"#
let dmInteractionSource = """
"user":{"id":"111","username":"caller","discriminator":"0"},
"channel":{"id":"200","type":3},"authorizing_integration_owners":{"1":"112"}
"""
let guildInteractionSource = """
"guild_id":"300","guild":{"id":"300"},"channel_id":"200","channel":{"id":"200","type":0,"name":"general"},
"member":{"user":{"id":"111","username":"caller","discriminator":"0"},"nick":"Caller","roles":[],
  "permissions":"18446744073709551616","flags":0},
"app_permissions":"9007199254740993","locale":"ja","guild_locale":"en-GB","attachment_size_limit":10000000,
"authorizing_integration_owners":{"0":"300","1":"112","42":"113"},"context":0
"""

func interactionDispatch(
    sequence: Int = 42, type: Int = 2, version: Int = 1, data: String = defaultInteractionCommand,
    source: String = dmInteractionSource + #","context":2"#, token: String = #""\#(interactionTokenMarker)""#
) -> String {
    """
    {"op":0,"s":\(sequence),"t":"INTERACTION_CREATE","d":{"id":"101","application_id":"102",
    "type":\(type),"version":\(version),"token":\(token),"data":\(data),\(source)}}
    """
}

func decodedInteraction(_ frame: String, receivedAt: ContinuousClock.Instant? = nil) throws -> GatewayDispatch {
    guard case .dispatch(let dispatch) = try GatewayPayload.decode(frame, interactionReceivedAt: receivedAt) else {
        throw FixtureError.missingRequest
    }
    return dispatch
}

private func observation(_ frame: String) throws -> DiscordInteractionObservation {
    let dispatch = try decodedInteraction(frame)
    #expect(dispatch.interactionReceipt == nil)
    guard case .interactionCreate(let payload) = dispatch.payload else { throw FixtureError.missingRequest }
    return payload
}

func expectRedacted<Value>(_ value: Value, markers: [String]) {
    var reflected = ""
    dump(value, to: &reflected)
    for output in [reflected, String(describing: value), String(reflecting: value)] {
        let isSafe = markers.allSatisfy { !output.contains($0) }
        #expect(isSafe, "A representation contained synthetic credential material.")
    }
}
