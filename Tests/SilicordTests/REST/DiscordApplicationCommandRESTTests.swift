import Foundation
import Testing
@testable import Silicord

struct DiscordApplicationCommandRESTTests {
    private let application = ApplicationID(rawValue: 41)
    private let guild = GuildID(rawValue: 53)
    private let command = ApplicationCommandID(rawValue: 67)

    @Test(arguments: [false, true])
    func managementUsesScopeAndDocumentedResponseStatuses(guildScoped: Bool) async throws {
        let scope: DiscordApplicationCommandScope = guildScoped ? .guild(guild) : .global
        let prefix = guildScoped ? "/api/v10/applications/41/guilds/53/commands" : "/api/v10/applications/41/commands"
        let record = commandJSON(guildScoped: guildScoped)
        let write = guildScoped
            ? #"{"name":"Inspect User","type":2,"nsfw":false}"#
            : #"{"name":"Inspect User","type":2,"contexts":[0,2],"integration_types":[0,1],"nsfw":false}"#
        let patch = guildScoped
            ? #"{"name_localizations":null,"default_member_permissions":"1844674407370955161600"}"#
            : #"{"name_localizations":null,"default_member_permissions":"1844674407370955161600","contexts":[1]}"#
        let (commands, fixture) = try makeClient([
            .init("GET", prefix, query: "with_localizations=true", body: nil, status: 200, response: "[\(record)]"),
            .init("GET", prefix, body: nil, status: 200, response: "[\(record)]"),
            .init("GET", prefix + "/67", body: nil, status: 200, response: record),
            .init("POST", prefix, body: write, status: 201, response: record),
            .init("POST", prefix, body: write, status: 200, response: record),
            .init("PATCH", prefix + "/67", body: patch, status: 200, response: record),
            .init("DELETE", prefix + "/67", body: nil, status: 204),
            .init("PUT", prefix, body: "[\(write)]", status: 200, response: "[\(record)]"),
            .init("PUT", prefix, body: "[]", status: 200, response: "[]")
        ])
        let definition = DiscordApplicationCommandDefinition(
            .user, name: .init("Inspect User"), installationTypes: [.guild, .user],
            contexts: [.guild, .privateChannel], isAgeRestricted: false
        )
        let bits = try #require(DiscordPermissionBits("1844674407370955161600"))
        let listed = try await commands.list(in: scope)
        let defaultLocaleList = try await commands.list(in: scope, withLocalizations: false)
        let fetched = try await commands.get(command, in: scope)
        let created = try await commands.upsert(definition, in: scope)
        let replaced = try await commands.upsert(definition, in: scope)
        let edited = try await commands.edit(command, in: scope, with: .init(
            .user, nameLocalizations: .null, defaultMemberPermissions: .value(bits), contexts: [.botDM]
        ))
        try await commands.delete(command, in: scope)
        let overwritten = try await commands.bulkOverwrite(in: scope, with: [definition])
        let emptied = try await commands.bulkOverwrite(in: scope, with: [])
        #expect(fetched.id == command)
        #expect(fetched.version == ApplicationCommandVersion(rawValue: 99))
        #expect(fetched.applicationID == application)
        #expect(fetched.guildID == (guildScoped ? guild : nil))
        #expect(fetched.kind == .user)
        #expect(listed == [fetched])
        #expect(defaultLocaleList == listed)
        #expect(created == replaced && replaced == edited)
        #expect(overwritten == [edited])
        #expect(emptied.isEmpty)
        #expect(await fixture.remaining == 0)
    }

    @Test func serializesNestedOptionsChoicesAndAllThreeCommandKinds() async throws {
        let response = commandJSON(guildScoped: false, type: 3)
        let expected = """
            [
              {"type":1,"name":"tools","description":"Tools","description_localizations":{"fr":"Outils"},
               "default_member_permissions":null,
               "options":[
                 {"type":2,"name":"manage","description":"Manage","options":[
                   {"type":1,"name":"check","description":"Check","name_localizations":{"fr":"vérifier"},
                    "options":[
                      {"type":4,"name":"code","description":"Value","required":true,"min_value":-1,"max_value":2,
                       "choices":[{"name":"One","name_localizations":{"es-ES":"Uno"},"value":1}]},
                      {"type":10,"name":"score","description":"Value","required":false,"min_value":0.1,"autocomplete":true},
                      {"type":3,"name":"query","description":"Value","required":false,"min_length":0,"max_length":6000,
                       "choices":[{"name":"A","value":"a"}]},
                      {"type":11,"name":"document","description":"Value","required":false,"file_types":[".PDF","image","video","audio"]},
                      {"type":7,"name":"channel","description":"Value","required":false,"channel_types":[0,15]},
                      {"type":5,"name":"active","description":"Value","required":false},
                      {"type":6,"name":"member","description":"Value","required":false},
                      {"type":8,"name":"role","description":"Value","required":false},
                      {"type":9,"name":"target","description":"Value","required":false}
                    ]}
                 ]},
                 {"type":1,"name":"about","description":"About"}
               ]},
              {"type":2,"name":"Inspect"},
              {"type":3,"name":"Inspect","name_localizations":{"fr":"Examiner le message"}}
            ]
            """
        let (commands, fixture) = try makeClient([
            .init("PUT", "/api/v10/applications/41/commands", body: expected, status: 200, response: "[\(response)]"),
            .init("POST", "/api/v10/applications/41/commands",
                  body: #"{"type":3,"name":"Inspect","name_localizations":{"fr":"Examiner le message"}}"#,
                  status: 201, response: response)
        ])
        func arg(_ kind: DiscordCommandArgument.Kind, _ name: String, required: Bool = false) -> DiscordCommandArgument {
            .init(kind, name: .init(name), description: .init("Value"), isRequired: required)
        }
        let subcommand = DiscordSubcommand(
            name: .init("check", localizations: ["fr": "vérifier"]), description: .init("Check"), arguments: [
                arg(.integer(min: -1, max: 2, suggestions: .choices([
                    .init(name: .init("One", localizations: ["es-ES": "Uno"]), value: 1)
                ])), "code", required: true),
                arg(.number(min: 0.1, suggestions: .autocomplete), "score"),
                arg(.string(minLength: 0, maxLength: 6000, suggestions: .choices([
                    .init(name: .init("A"), value: "a")
                ])), "query"),
                arg(.attachment(filters: [.fileExtension(".PDF"), .image, .video, .audio]), "document"),
                arg(.channel(types: [0, 15]), "channel"),
                arg(.boolean, "active"), arg(.user, "member"), arg(.role, "role"), arg(.mentionable, "target")
            ]
        )
        let slash = DiscordApplicationCommandDefinition(
            .chatInput(description: .init("Tools", localizations: ["fr": "Outils"]), options: .branches([
                .group(name: .init("manage"), description: .init("Manage"), subcommands: [subcommand]),
                .subcommand(.init(name: .init("about"), description: .init("About")))
            ])), name: .init("tools"), defaultMemberPermissions: .null
        )
        let message = DiscordApplicationCommandDefinition(.message, name: .init("Inspect", localizations: [
            "fr": "Examiner le message"
        ]))
        _ = try await commands.bulkOverwrite(in: .global, with: [slash, .init(.user, name: .init("Inspect")), message])
        #expect(try await commands.upsert(message, in: .global).kind == .message)
        #expect(await fixture.remaining == 0)
    }

    @Test func patchesOmitClearAndReplaceWithoutReadingFirst() async throws {
        let path = "/api/v10/applications/41/commands/67"
        let response = commandJSON(guildScoped: false, type: 1)
        let (commands, fixture) = try makeClient([
            .init("PATCH", path, body: "{}", status: 200, response: response),
            .init("PATCH", path, body: """
                {"description_localizations":null,"name_localizations":{},"default_member_permissions":null,"options":[]}
                """, status: 200, response: response),
            .init("PATCH", path, body: """
                {"name":"renamed","description":"Description","description_localizations":{"fr":"Résumé"},"nsfw":false}
                """, status: 200, response: response)
        ])
        _ = try await commands.edit(command, in: .global, with: .init(.chatInput()))
        _ = try await commands.edit(command, in: .global, with: .init(
            .chatInput(descriptionLocalizations: .null, options: .arguments([])),
            nameLocalizations: .value([:]), defaultMemberPermissions: .null
        ))
        _ = try await commands.edit(command, in: .global, with: .init(
            .chatInput(description: "Description", descriptionLocalizations: .value(["fr": "Résumé"])),
            name: "renamed", isAgeRestricted: false
        ))
        #expect(await fixture.remaining == 0)
    }

    @Test func decodesNullableLocalizationsAndFutureTypes() async throws {
        let response = """
            {"id":"67","application_id":"41","name":"future","description":"Description","version":"99","type":72,
             "name_localizations":null,"description_localizations":{},"name_localized":"futur",
             "default_member_permissions":"1844674407370955161600","integration_types":[0,42],"contexts":[2,73],
             "handler":55,
             "options":[
               {"type":99,"name":"mystery","description":"Unknown","name_localized":"mystère","channel_types":[42]},
               {"type":10,"name":"precise","description":"Number","description_localized":"Nombre",
                "choices":[{"name":"One","name_localizations":null,"name_localized":"Un","value":1}]},
               {"type":4,"name":"integer","description":"Integer","choices":[{"name":"Max","value":9007199254740991}]}
             ]}
            """
        let (commands, _) = try makeClient([
            .init("GET", "/api/v10/applications/41/commands/67", body: nil, status: 200, response: response)
        ])
        let record = try await commands.get(command, in: .global)
        #expect(record.type == 72 && record.kind == nil && record.handler == 55)
        #expect(record.nameLocalizations == .null && record.descriptionLocalizations == .value([:]))
        #expect(record.localizedName == "futur")
        #expect(record.defaultMemberPermissions.suppliedValue?.description == "1844674407370955161600")
        #expect(record.contexts == .value([2, 73]) && record.installationTypes == [0, 42])
        let options = try #require(record.options)
        try #require(options.count == 3)
        #expect(options[0].type == 99 && options[0].kind == nil)
        #expect(options[0].localizedName == "mystère" && options[0].channelTypes == [42])
        #expect(options[1].localizedDescription == "Nombre")
        let choice = try #require(options[1].choices?.first)
        #expect(choice.value == .number(1) && choice.nameLocalizations == .null && choice.localizedName == "Un")
        #expect(options[2].choices?.first?.value == .integer(9_007_199_254_740_991))

        let omitted = try JSONDecoder().decode(DiscordApplicationCommand.self, from: Data(
            #"{"id":"67","application_id":"41","name":"default","description":"Default","version":"99"}"#.utf8
        ))
        #expect(omitted.kind == .chatInput && omitted.contexts == .omitted)
        #expect(omitted.defaultMemberPermissions == .omitted && omitted.nameLocalizations == .omitted)
        #expect(DiscordPermissionBits("1٢") == nil)
        #expect(DiscordPermissionBits("-1") == nil)
    }

    @Test func readsGuildPermissionsUsingBotAuthorizationAndDistinguishesTargets() async throws {
        let appRules = """
            {"id":"41","application_id":"41","guild_id":"53","permissions":[
              {"id":"53","type":1,"permission":false},
              {"id":"52","type":3,"permission":true}
            ]}
            """
        let commandRules = """
            {"id":"67","application_id":"41","guild_id":"53","permissions":[
              {"id":"71","type":2,"permission":true},
              {"id":"72","type":3,"permission":false},
              {"id":"73","type":8,"permission":true}
            ]}
            """
        let path = "/api/v10/applications/41/guilds/53/commands"
        let (commands, fixture) = try makeClient([
            .init("GET", path + "/permissions", body: nil, status: 200, response: "[\(appRules),\(commandRules)]"),
            .init("GET", path + "/67/permissions", body: nil, status: 200, response: commandRules)
        ])
        let all = try await commands.permissions(in: guild)
        let specific = try await commands.permissions(for: command, in: guild)
        try #require(all.count == 2)
        #expect(all[0].target == .application(application) && all[1] == specific)
        #expect(specific.target == .command(command))
        #expect(all[0].permissions.map { $0.target(in: guild) } == [.role(.init(rawValue: 53)), .allChannels])
        #expect(specific.permissions.map { $0.target(in: guild) } == [
            .user(.init(rawValue: 71)), .channel(.init(rawValue: 72)), .unknown(type: 8, id: 73)
        ])
        #expect(specific.permissions.map(\.isAllowed) == [true, false, true])
        #expect(await fixture.remaining == 0)
    }

    @Test func propagatesAPIValidationDecodingAndCancellationErrors() async throws {
        let (commands, fixture) = try makeClient([
            .init("GET", "/api/v10/applications/41/commands/67", body: nil, status: 404,
                  response: #"{"code":10063,"message":"Unknown application command"}"#),
            .init("GET", "/api/v10/applications/41/commands/67", body: nil, status: 200, response: "{}")
        ])
        do {
            _ = try await commands.get(command, in: .global)
            Issue.record("Expected DiscordAPIError")
        } catch let error as DiscordAPIError {
            #expect(error.statusCode == 404 && error.code == 10063)
        }
        await #expect(throws: DiscordRESTError.decodingFailed) {
            try await commands.get(command, in: .global)
        }
        await #expect(throws: DiscordApplicationCommandValidationError.invalidName) {
            try await commands.upsert(.init(.message, name: .init("")), in: .global)
        }
        await #expect(throws: DiscordApplicationCommandValidationError.duplicateCommand) {
            let definition = DiscordApplicationCommandDefinition(.user, name: .init("Inspect"))
            return try await commands.bulkOverwrite(in: .global, with: [definition, definition])
        }
        #expect(await fixture.remaining == 0)
        #expect(await fixture.unexpected == 0)

        let gated = try RESTFixture()
        let task = Task { try await gated.client.applicationCommands(for: application).list(in: .global) }
        defer { task.cancel() }
        try await gated.waitForRequests(1)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    private func commandJSON(guildScoped: Bool, type: Int = 2) -> String {
        let guildField = guildScoped ? #","guild_id":"53""# : ""
        return """
            {"id":"67","application_id":"41","type":\(type),"name":"inspect","description":"","version":"99"\(guildField)}
            """
    }

    private func makeClient(
        _ expectations: [CommandRequestFixture.Expected]
    ) throws -> (DiscordApplicationCommandREST, CommandRequestFixture) {
        let fixture = CommandRequestFixture(expectations)
        let client = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter(), transport: fixture.send)
        return (client.applicationCommands(for: application), fixture)
    }
}

private actor CommandRequestFixture {
    struct Expected: Sendable {
        let method: String
        let path: String
        let query: String?
        let body: String?
        let status: Int
        let response: String

        init(_ method: String, _ path: String, query: String? = nil, body: String?, status: Int, response: String = "") {
            self.method = method
            self.path = path
            self.query = query
            self.body = body
            self.status = status
            self.response = response
        }
    }

    private var expectations: ArraySlice<Expected>
    private(set) var unexpected = 0
    var remaining: Int { expectations.count }

    init(_ expectations: [Expected]) {
        self.expectations = expectations[...]
    }

    func send(_ request: URLRequest) async throws -> (Data, URLResponse) {
        guard let expected = expectations.popFirst() else {
            unexpected += 1
            Issue.record("Unexpected HTTP request")
            throw FixtureError.missingRequest
        }
        #expect(request.httpMethod == expected.method)
        #expect(request.url?.host == "discord.com")
        #expect(request.url?.path == expected.path)
        #expect(request.url?.query == expected.query)
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bot \(fixtureToken)")
        if let body = expected.body {
            #expect(request.value(forHTTPHeaderField: "Content-Type") == "application/json")
            let actual = try canonicalJSON(try #require(request.httpBody))
            let expected = try canonicalJSON(Data(body.utf8))
            #expect(actual == expected)
        } else {
            #expect(request.httpBody == nil)
        }
        return try httpResponse(request.url, status: expected.status, body: expected.response)
    }

    private func canonicalJSON(_ data: Data) throws -> String {
        let value = try JSONSerialization.jsonObject(with: data)
        return String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
    }
}
