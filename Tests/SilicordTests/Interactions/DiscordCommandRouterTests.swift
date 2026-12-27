import Foundation
import Synchronization
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct DiscordCommandRouterTests {
    @Test func deployedIDsRouteGlobalAndGuildCommandsIndependentlyOfInvocationGuild() async throws {
        let calls = Mutex<[String]>([])
        let fixture = try DispatcherFixture([interactionCallbackReply(), interactionCallbackReply(), interactionCallbackReply(), interactionCallbackReply()])
        let id = DispatcherFixture.application
        let deployment = try makeDeployREST([
            .init(.global, response: record("inspect", id: 500)),
            .init(.guild(guild), response: record("inspect", id: 501, guild: 300)),
        ])
        let router = try DiscordCommandRouter(applicationID: id, routes: [
            .slash(slash("inspect"), handlers: [.init { invocation, _, responder in
                calls.withLock { $0.append(invocation.command.id.description) }
                _ = try await responder.reply("Matched")
            }]),
        ])
        let global = try await router.deploy(using: deployment.0, in: .global)
        let local = try await router.deploy(using: deployment.0, in: .guild(guild))
        #expect(deployment.1.consumed == 2)
        #expect(global.registrations.map(\.commandID) == [ApplicationCommandID(rawValue: 500)])
        #expect(local.registrations.map(\.commandID) == [ApplicationCommandID(rawValue: 501)])

        let prepared = try router.prepare(registrations: global.registrations + local.registrations)
        let run = fixture.start(applicationID: id, plan: prepared.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        try await socket.process(fixture.frame(42, data: #"{"id":"500","name":"inspect","type":1}"#, source: guildInteractionSource))
        try await fixture.waitForRequests(1)
        try await socket.process(fixture.frame(43, data: #"{"id":"501","name":"inspect","type":1,"guild_id":"300"}"#, source: guildInteractionSource))
        try await fixture.waitForRequests(2)
        try await socket.process(fixture.frame(44, data: #"{"id":"501","name":"inspect","type":1}"#, source: guildInteractionSource))
        try await fixture.waitFor(.rejected(.commandMismatch), sequence: 44)
        try await fixture.waitForRequests(3)
        try await socket.process(fixture.frame(45, data: #"{"id":"502","name":"inspect","type":1}"#, source: guildInteractionSource))
        try await fixture.waitFor(.rejected(.unknownCommand), sequence: 45)
        try await fixture.waitForRequests(4)
        try await socket.process(fixture.frame(46, data: #"{"id":"500","name":"inspect","type":1}"#, application: .init(rawValue: 999)))
        try await fixture.waitFor(.rejected(.wrongApplication), sequence: 46)
        #expect(calls.withLock { $0 } == ["500", "501"])
        #expect(await fixture.wire.count == 4)
        #expect(deployment.1.consumed == 2)
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func nestedSlashAutocompleteAndBothContextMenusReachTypedHandlers() async throws {
        let responses = try [
            interactionCallbackReply(), interactionReply(), interactionCallbackReply(), interactionCallbackReply(),
        ]
        let fixture = try DispatcherFixture(responses)
        let calls = Mutex<[String]>([])
        let handlers: [DiscordSlashCommandRoute] = [
            .init(path: ["tools", "search"], autocomplete: ["query": { invocation, args, responder in
                #expect(invocation.focusedOption.name == "query")
                #expect(args["count"] == nil)
                #expect(args["query"] == .string("ap"))
                calls.withLock { $0.append("complete") }
                try await responder.respond(with: .strings([.init(name: .init("Apple"), value: "apple")]))
            }]) { _, args, responder in
                #expect(args["query"] == .string("apple"))
                #expect(args["count"] == .integer(2))
                calls.withLock { $0.append("search") }
                _ = try await responder.reply("Search")
            },
            .init(path: ["help"]) { _, _, _ in Issue.record("Unexpected path") },
        ]
        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [
            .slash(nested(), handlers: handlers),
            .user(.init(.user, name: .init("Inspect"))) { invocation, responder in
                #expect(invocation.targetUser == nil)
                calls.withLock { $0.append("user:\(invocation.targetID)") }
                _ = try await responder.reply("User")
            },
            .message(.init(.message, name: .init("Inspect"))) { invocation, responder in
                #expect(invocation.targetMessage == nil)
                calls.withLock { $0.append("message:\(invocation.targetID)") }
                _ = try await responder.reply("Message")
            },
        ])
        let prepared = try router.prepare(registrations: [
            binding("inspect", id: 400),
            binding("Inspect", id: 401, kind: .user),
            binding("Inspect", id: 402, kind: .message),
        ])
        let run = fixture.start(applicationID: prepared.applicationID, plan: prepared.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        let inputs: [(Int, String)] = [
            (2, nestedData(#"{"name":"count","type":4,"value":2},{"name":"query","type":3,"value":"apple"}"#)),
            (4, nestedData(#"{"name":"query","type":3,"value":"ap","focused":true}"#)),
            (2, #"{"id":"401","name":"Inspect","type":2,"target_id":"901"}"#),
            (2, #"{"id":"402","name":"Inspect","type":3,"target_id":"902"}"#),
        ]
        for (index, input) in inputs.enumerated() {
            let sequence = index + 42
            try await socket.process(fixture.frame(sequence, type: input.0, data: input.1))
            try await fixture.waitForRequests(index + 1)
        }
        #expect(calls.withLock { $0 } == ["search", "complete", "user:901", "message:902"])
        try await expectInteractionRequest(fixture.wire.request(1), method: "POST",
            path: "/interactions/\(fixture.id(43))/\(responseToken)/callback", json: #"{"type":8,"data":{"choices":[{"name":"Apple","value":"apple"}]}}"#)
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func invalidArgumentsAndIncompleteFocusAreRejectedBeforeBusinessLogic() async throws {
        let fixture = try DispatcherFixture(Array(repeating: try interactionCallbackReply(), count: 9))
        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [
            .slash(nested(), handlers: [
                .init(path: ["tools", "search"], autocomplete: ["query": { _, _, _ in Issue.record("Invalid autocomplete ran") }]) {
                    _, _, _ in Issue.record("Invalid command ran")
                },
                .init(path: ["help"]) { _, _, _ in Issue.record("Invalid command ran") },
            ]),
        ])
        let prepared = try router.prepare(registrations: [binding("inspect", id: 400)])
        let run = fixture.start(applicationID: prepared.applicationID, plan: prepared.plan)
        defer { run.cancel() }
        let socket = try await fixture.ready()
        let invalid: [(String, DiscordInteractionRejection)] = [
            (nestedData(""), .missingRequiredArguments),
            (nestedData(#"{"name":"count","type":3,"value":"2"}"#), .invalidArguments),
            (nestedData(#"{"name":"count","type":4,"value":4}"#), .invalidArguments),
            (nestedData(#"{"name":"count","type":4,"value":2},{"name":"count","type":4,"value":2}"#), .invalidArguments),
            (nestedData(#"{"name":"future","type":99,"value":2}"#), .invalidArguments),
            (nestedData(#"{"name":"count","type":4,"value":2},{"name":"localized","type":3,"value":"x"}"#), .invalidArguments),
            (nestedData("", group: "localized"), .invalidCommandPath),
            (#"{"id":"400","name":"localized","type":1}"#, .commandMismatch),
        ]
        for (index, input) in invalid.enumerated() {
            let sequence = index + 42
            try await socket.process(fixture.frame(sequence, data: input.0))
            try await fixture.waitFor(.rejected(input.1), sequence: Int64(sequence))
            try await fixture.waitForRequests(index + 1)
        }
        try await socket.process(fixture.frame(50, type: 4, data: nestedData(#"{"name":"count","type":4,"value":2,"focused":true}"#)))
        try await fixture.waitFor(.rejected(.unhandledAutocomplete), sequence: 50)
        try await fixture.waitForRequests(9)
        try await expectInteractionRequest(fixture.wire.request(8), method: "POST",
            path: "/interactions/\(fixture.id(50))/\(responseToken)/callback", json: #"{"type":8,"data":{"choices":[]}}"#)
        try await socket.process(fixture.frame(51, type: 4, data: nestedData(#"{"name":"query","type":3,"value":"a"}"#)))
        try await fixture.waitFor(.malformed, sequence: 51)
        #expect(await fixture.wire.count == 9)
        await fixture.client.shutdown()
        try await run.value
    }

    @Test func partialDeploymentStopsAtFirstFailureAndProvidesConfirmedBindings() async throws {
        let deployment = try makeDeployREST([
            .init(.guild(guild), response: record("one", id: 501, guild: 300)),
            .init(.guild(guild), status: 400, response: #"{"code":50035,"message":"Invalid form body"}"#),
        ])
        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes:
            ["one", "two", "three"].map { name in
                .slash(slash(name), handlers: [.init { _, _, _ in }])
            }
        )
        do {
            _ = try await router.deploy(using: deployment.0, in: .guild(guild))
            Issue.record("Expected partial deployment failure")
        } catch let error as DiscordCommandDeploymentError {
            #expect(error.failedDefinition.name.value == "two")
            #expect(error.completed.registrations == [binding("one", id: 501, scope: .guild(guild))])
            #expect((error.underlyingError as? DiscordAPIError)?.statusCode == 400)
            let dispatch = try decodedInteraction(interactionDispatch(data: #"{"id":"501","name":"one","type":1,"guild_id":"300"}"#))
            guard case .interactionCreate(let observation) = dispatch.payload else { throw FixtureError.missingRequest }
            _ = try error.completed.plan(for: observation)
        }
        #expect(deployment.1.consumed == 2)
    }

    @Test func preparationRejectsMisboundIDsAndDefinitionsBeforeAnyNetworkUse() throws {
        let handler = DiscordSlashCommandRoute { _, _, _ in }
        let route = DiscordCommandRoute.slash(slash("inspect"), handlers: [handler])
        #expect(throws: DiscordCommandRouterError.duplicateDefinition) {
            try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [route, route])
        }
        #expect(throws: DiscordCommandRouterError.invalidSlashPath) {
            try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [.slash(nested(), handlers: [handler])])
        }
        #expect(throws: DiscordCommandRouterError.wrongHandlerKind) {
            try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [.slash(.init(.user, name: .init("User")), handlers: [handler])])
        }
        #expect(throws: DiscordCommandRouterError.invalidAutocompleteOption) {
            try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [
                .slash(slash("inspect"), handlers: [.init(autocomplete: ["unknown": { _, _, _ in }]) { _, _, _ in }]),
            ])
        }

        let router = try DiscordCommandRouter(applicationID: DispatcherFixture.application, routes: [route])
        #expect(throws: DiscordCommandRouterError.duplicateRegistration) {
            try router.prepare(registrations: [binding("inspect", id: 400), binding("inspect", id: 401)])
        }
        #expect(throws: DiscordCommandRouterError.duplicateRegistration) {
            try router.prepare(registrations: [binding("inspect", id: 400), binding("inspect", id: 400, scope: .guild(guild))])
        }
        #expect(throws: DiscordCommandRouterError.invalidRegistration) {
            try router.prepare(registrations: [.init(
                applicationID: .init(rawValue: 999), commandID: .init(rawValue: 400), scope: .global, name: "inspect", kind: .chatInput
            )])
        }
    }

    private var guild: GuildID { .init(rawValue: 300) }

    private func slash(_ name: String) -> DiscordApplicationCommandDefinition {
        .init(.chatInput(description: .init("Inspect")), name: .init(name))
    }

    private func nested() -> DiscordApplicationCommandDefinition {
        let search = DiscordSubcommand(name: .init("search"), description: .init("Search"), arguments: [
            .init(.integer(min: 1, max: 3), name: .init("count"), description: .init("Count"), isRequired: true),
            .init(.string(suggestions: .autocomplete), name: .init("query"), description: .init("Query")),
        ])
        return .init(.chatInput(description: .init("Inspect"), options: .branches([
            .group(name: .init("tools"), description: .init("Tools"), subcommands: [search]),
            .subcommand(.init(name: .init("help"), description: .init("Help"))),
        ])), name: .init("inspect", localizations: ["fr": "localized"]))
    }

    private func nestedData(_ options: String, group: String = "tools") -> String {
        """
        {"id":"400","name":"inspect","type":1,"options":[{"type":2,"name":"\(group)","options":[
          {"type":1,"name":"search","options":[\(options)]}
        ]}]}
        """
    }

    private func binding(
        _ name: String, id: UInt64, kind: DiscordApplicationCommand.Kind = .chatInput, scope: DiscordApplicationCommandScope = .global
    ) -> DiscordCommandRegistration {
        .init(applicationID: DispatcherFixture.application, commandID: .init(rawValue: id), scope: scope, name: name, kind: kind)
    }

    private func record(_ name: String, id: Int, guild: Int? = nil) -> String {
        let guild = guild.map { #","guild_id":"\#($0)""# } ?? ""
        return #"{"id":"\#(id)","application_id":"102"\#(guild),"name":"\#(name)","version":"800","type":1,"description":"Inspect"}"#
    }

    private func makeDeployREST(_ script: [DeploymentREST.Step]) throws -> (DiscordRESTClient, DeploymentREST) {
        let transport = DeploymentREST(script)
        let rest = try DiscordRESTClient(botToken: fixtureToken, limiter: RESTRateLimiter()) { request in
            try transport.send(request)
        }
        return (rest, transport)
    }
}

private final class DeploymentREST: Sendable {
    struct Step {
        let scope: DiscordApplicationCommandScope
        let status: Int
        let response: String

        init(_ scope: DiscordApplicationCommandScope, status: Int = 201, response: String) {
            self.scope = scope
            self.status = status
            self.response = response
        }
    }

    private let script: [Step]
    private let calls = Mutex(0)

    init(_ script: [Step]) { self.script = script }

    var consumed: Int { calls.withLock { $0 } }

    func send(_ request: URLRequest) throws -> (Data, URLResponse) {
        let index = calls.withLock { count in
            defer { count += 1 }
            return count
        }
        guard script.indices.contains(index) else { throw FixtureError.missingRequest }
        let step = script[index]
        let path = switch step.scope {
        case .global: "/api/v10/applications/102/commands"
        case .guild(let guild): "/api/v10/applications/102/guilds/\(guild)/commands"
        }
        #expect(request.httpMethod == "POST")
        #expect(request.url?.path == path)
        let command = try JSONDecoder().decode(DiscordGatewayObject.self, from: #require(request.httpBody))
        #expect(command.fields["type"] == .integer(1))
        return try httpResponse(request.url, status: step.status, body: step.response)
    }
}
