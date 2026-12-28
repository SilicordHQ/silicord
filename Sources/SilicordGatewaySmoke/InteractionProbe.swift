import Foundation
import Silicord

struct InteractionProbe: Sendable {
    enum Step: String, CaseIterable, Sendable {
        case now = "immediate reply and original retrieval, edit, deletion"
        case privateReply = "ephemeral reply and deletion"
        case manual = "manual defer, original completion, follow-up CRUD"
        case autocomplete = "partial string autocomplete"
        case automatic = "group/subcommand, typed arguments, resolved user, automatic defer"
        case user = "user context menu and resolved user"
        case message = "message context menu and resolved message"
    }

    let scope: RoundTripScope
    let names: InteractionSmoke.Names
    private let contextOnly: Bool
    private let ledger: ProbeLedger

    init(scope: RoundTripScope, names: InteractionSmoke.Names, contextOnly: Bool) {
        self.scope = scope
        self.names = names
        self.contextOnly = contextOnly
        ledger = ProbeLedger(required: contextOnly ? [.autocomplete, .automatic, .user, .message] : Set(Step.allCases))
    }

    static func definitions(_ names: InteractionSmoke.Names) -> [DiscordApplicationCommandDefinition] {
        let path = DiscordSubcommand(name: .init("auto"), description: .init("Automatic defer"), arguments: [
            .init(.integer(min: 1, max: 10), name: .init("count"), description: .init("An integer"), isRequired: true),
            .init(.user, name: .init("person"), description: .init("Choose the test bot"), isRequired: true),
            .init(.string(suggestions: .autocomplete), name: .init("fruit"), description: .init("Choose apple"), isRequired: true),
        ])
        let options = DiscordCommandOptions.branches([
            .subcommand(.init(name: .init("now"), description: .init("Immediate reply and original CRUD"))),
            .subcommand(.init(name: .init("private"), description: .init("Ephemeral reply"))),
            .subcommand(.init(name: .init("manual"), description: .init("Manual defer and follow-up CRUD"))),
            .group(name: .init("tools"), description: .init("Typed arguments"), subcommands: [path]),
        ])
        return [
            .init(.chatInput(description: .init("Silicord interaction verification"), options: options), name: .init(names.slash)),
            .init(.user, name: .init(names.user)),
            .init(.message, name: .init(names.message)),
        ]
    }

    func run(_ client: DiscordClient, registrations: [DiscordCommandRegistration]) async throws {
        let prepared = try router().prepare(registrations: registrations)
        do {
            try await client.withInteractionProbe(prepared, guild: scope.guild, channel: scope.channel) { session in
                let result: Result<Void, any Error>
                do {
                    try await verify(session, commandIDs: Set(registrations.map(\.commandID)))
                    result = .success(())
                } catch {
                    result = .failure(error)
                }
                await ledger.stop()
                try await InteractionSmoke.within(.seconds(20)) {
                    try await ledger.cleanup()
                }
                print("Verified deletion of all tracked interaction originals and follow-ups.")
                try result.get()
            }
        } catch {
            let report = await ledger.summary()
            print("Unfinished interaction checks: \(report.unfinished.joined(separator: "; ")).")
            if report.unconfirmed > 0 {
                print("Unconfirmed interaction resources: \(report.unconfirmed). No unowned message was deleted.")
            }
            throw error
        }
    }

    private func verify(_ session: DiscordInteractionSession, commandIDs: Set<ApplicationCommandID>) async throws {
        try await withThrowingTaskGroup(of: Void.self) { tasks in
            tasks.addTask {
                var iterator = session.events.makeAsyncIterator()
                guard let first = try await iterator.next(), case .ready(let ready) = first.payload,
                      ready.user.id == scope.bot, ready.user.isBot == true,
                      ready.applicationID == scope.application, ready.guildIDs.contains(scope.guild) else {
                    throw InteractionSmoke.Failure.wrongScope
                }
                await ledger.arm()
                instructions()
                while let event = try await iterator.next() {
                    guard event.sessionIndex == first.sessionIndex, event.name != "RESUMED" else {
                        throw InteractionSmoke.Failure.interrupted
                    }
                    if case .interactionCreate(.malformed(let summary)) = event.payload,
                       summary.applicationID == scope.application, summary.channelID == scope.channel,
                       let commandID = summary.commandID, commandIDs.contains(commandID) {
                        throw InteractionSmoke.Failure.mismatch("typed Gateway interaction decode")
                    }
                }
                throw InteractionSmoke.Failure.interrupted
            }
            tasks.addTask {
                for await diagnostic in session.diagnostics {
                    switch diagnostic.kind {
                    case .missed, .deferralFailed, .rejected:
                        await ledger.notePossibleFallback()
                        print("Scoped interaction diagnostic: \(diagnostic.kind).")
                        throw InteractionSmoke.Failure.mismatch("interaction execution")
                    default: break
                    }
                }
                throw InteractionSmoke.Failure.interrupted
            }
            tasks.addTask {
                for try await _ in ledger.completion {}
            }
            tasks.addTask {
                try await ContinuousClock().sleep(for: .seconds(150))
                throw InteractionSmoke.Failure.timeout
            }
            defer { tasks.cancelAll() }
            try await tasks.next()
        }
    }

    private func instructions() {
        print("READY. Use the official Discord client in the configured test text channel. Finish within 150 seconds.")
        print("Submit each command once. Replies are temporary.")
        if !contextOnly {
            print("""
            /\(names.slash) now
            /\(names.slash) private   (only you should see the reply)
            /\(names.slash) manual
            """)
        }
        print("""
        /\(names.slash) tools auto count:3 person:<the dedicated test bot> fruit:<paste ap>
        Choose Apple from the suggestions, then submit. Do not submit ap as the final value.
        Right-click the dedicated test bot, then Apps > \(names.user).
        Right-click one of your own existing messages, then Apps > \(names.message).
        """)
        fflush(nil)
    }

    private func router() throws -> DiscordCommandRouter {
        let definitions = Self.definitions(names)
        return try DiscordCommandRouter(applicationID: scope.application, routes: [
            .slash(definitions[0], handlers: [
                .init(path: ["now"]) { invocation, _, reply in
                    try await check(.now, invocation.interaction, reply) {
                        let text = marker(.now)
                        let original = try await reply.reply(text)
                        try expect(original, text: text, ephemeral: false)
                        try expect(try await reply.original(), text: text, ephemeral: false, id: original.message.id)
                        let edited = text + " edited"
                        try expect(try await reply.editOriginal(.init(content: .value(edited))), text: edited, ephemeral: false,
                                   id: original.message.id)
                    }
                },
                .init(path: ["private"]) { invocation, _, reply in
                    try await check(.privateReply, invocation.interaction, reply) {
                        let text = marker(.privateReply)
                        try expect(try await reply.reply(text, visibility: .ephemeral), text: text, ephemeral: true)
                    }
                },
                .init(path: ["manual"]) { invocation, _, reply in
                    try await check(.manual, invocation.interaction, reply) {
                        try await reply.deferReply()
                        let text = marker(.manual)
                        try expect(try await reply.editOriginal(.init(content: .value(text))), text: text, ephemeral: false)
                        await ledger.followUpUnconfirmed(invocation.interaction.id)
                        let follow = try await reply.createFollowUp(text + " follow-up")
                        await ledger.followUpKnown(invocation.interaction.id, follow.message.id)
                        try expect(follow, text: text + " follow-up", ephemeral: false)
                        try expect(try await reply.followUp(follow.message.id), text: text + " follow-up", ephemeral: false,
                                   id: follow.message.id)
                        try expect(try await reply.editFollowUp(follow.message.id, with: .init(content: .value(text + " edited follow-up"))),
                                   text: text + " edited follow-up", ephemeral: false, id: follow.message.id)
                        try await reply.deleteFollowUp(follow.message.id)
                        await ledger.followUpDeleted(invocation.interaction.id)
                    }
                },
                .init(path: ["tools", "auto"], acknowledgment: .deferReply(visibility: .ephemeral), autocomplete: ["fruit": { invocation, args, reply in
                    guard case .string(let prefix) = args["fruit"], "apple".hasPrefix(prefix.lowercased()) else {
                        try await reply.respond(with: .empty)
                        return
                    }
                    guard invocation.focusedOption.name == "fruit" else { throw InteractionSmoke.Failure.mismatch("focus") }
                    try await reply.respond(with: .strings([.init(name: .init("Apple"), value: "apple")]))
                    await ledger.verified(.autocomplete)
                }]) { invocation, args, reply in
                    try await check(.automatic, invocation.interaction, reply) {
                        guard args["count"] == .integer(3) else {
                            throw InteractionSmoke.Failure.mismatch("nested count was not the integer 3")
                        }
                        guard args["person"] == .user(scope.bot) else {
                            throw InteractionSmoke.Failure.mismatch("nested person did not identify the dedicated test bot")
                        }
                        guard args["fruit"] == .string("apple") else {
                            throw InteractionSmoke.Failure.mismatch("nested fruit was not the Apple choice")
                        }
                        guard invocation.resolved?.users?[scope.bot]?.id == scope.bot else {
                            throw InteractionSmoke.Failure.mismatch("nested resolved user missing the selected test bot")
                        }
                        let text = marker(.automatic)
                        try expect(try await reply.editOriginal(.init(content: .value(text))), text: text, ephemeral: true)
                    }
                },
            ]),
            .user(definitions[1]) { invocation, reply in
                try await check(.user, invocation.interaction, reply) {
                    guard invocation.targetID == scope.bot, invocation.targetUser?.id == scope.bot else {
                        throw InteractionSmoke.Failure.mismatch("resolved user context target")
                    }
                    let text = marker(.user)
                    try expect(try await reply.reply(text, visibility: .ephemeral), text: text, ephemeral: true)
                }
            },
            .message(definitions[2]) { invocation, reply in
                try await check(.message, invocation.interaction, reply) {
                    guard let target = invocation.targetMessage, target.id == invocation.targetID, target.channelID == scope.channel,
                          target.author?.id.rawValue == invocation.interaction.caller.id.rawValue else {
                        throw InteractionSmoke.Failure.mismatch("resolved message context target")
                    }
                    let text = marker(.message)
                    try expect(try await reply.reply(text, visibility: .ephemeral), text: text, ephemeral: true)
                }
            },
        ])
    }

    private func check(
        _ step: Step, _ metadata: DiscordInteractionMetadata, _ reply: DiscordCommandResponder,
        _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let allowed = await ledger.begin(metadata.id, reply: reply)
        do {
            guard allowed else { throw InteractionSmoke.Failure.mismatch("invocation outside the active verification window") }
            try await InteractionSmoke.within(.seconds(12)) {
                try await operation()
                try await ContinuousClock().sleep(for: .milliseconds(700))
                try await reply.deleteOriginal()
                await ledger.originalDeleted(metadata.id)
            }
            await ledger.end()
            await ledger.verified(step)
        } catch {
            await ledger.end()
            await ledger.failed(step, error: error)
            throw error
        }
    }

    private func marker(_ step: Step) -> String { "Silicord \(names.suffix) \(step.rawValue)" }

    private func expect(
        _ reply: DiscordInteractionResponseMessage, text: String, ephemeral: Bool, id: MessageID? = nil
    ) throws {
        let message = reply.message
        guard message.id.rawValue != 0, id == nil || message.id == id, message.channelID == scope.channel,
              message.content == text, !message.mentionsEveryone, reply.isEphemeral == ephemeral else {
            throw InteractionSmoke.Failure.mismatch("Discord interaction response body, identity, or visibility")
        }
    }
}

private actor ProbeLedger {
    private struct Resources {
        let reply: DiscordCommandResponder
        var original = true
        var followUpUnconfirmed = false
        var followUp: MessageID?
    }

    private let required: Set<InteractionProbe.Step>
    private var armed = false
    private var active = 0
    private var finished: Set<InteractionProbe.Step> = []
    private var tracked: [InteractionID: Resources] = [:]
    private var possibleFallbacks = 0
    nonisolated let completion: AsyncThrowingStream<Void, any Error>
    private let signal: AsyncThrowingStream<Void, any Error>.Continuation

    init(required: Set<InteractionProbe.Step>) {
        self.required = required
        (completion, signal) = AsyncThrowingStream.makeStream()
    }

    func arm() { armed = true }
    func stop() { armed = false }
    func notePossibleFallback() { possibleFallbacks += 1 }

    func begin(_ id: InteractionID, reply: DiscordCommandResponder) -> Bool {
        tracked[id] = Resources(reply: reply)
        active += 1
        return armed
    }

    func end() { active -= 1 }
    func originalDeleted(_ id: InteractionID) { tracked[id]?.original = false }
    func followUpUnconfirmed(_ id: InteractionID) { tracked[id]?.followUpUnconfirmed = true }
    func followUpKnown(_ id: InteractionID, _ followUp: MessageID) {
        tracked[id]?.followUp = followUp
        tracked[id]?.followUpUnconfirmed = false
    }
    func followUpDeleted(_ id: InteractionID) { tracked[id]?.followUp = nil }

    func verified(_ step: InteractionProbe.Step) {
        guard required.contains(step), finished.insert(step).inserted else { return }
        print("Verified \(step.rawValue).")
        fflush(nil)
        if finished == required { signal.finish() }
    }

    func failed(_ step: InteractionProbe.Step, error: any Error) {
        if let check = error as? InteractionSmoke.Failure {
            signal.finish(throwing: check)
        } else if let response = error as? DiscordInteractionResponseError {
            signal.finish(throwing: InteractionSmoke.Failure.mismatch("\(step.rawValue): \(response)"))
        } else {
            signal.finish(throwing: InteractionSmoke.Failure.mismatch(step.rawValue))
        }
    }

    func cleanup() async throws {
        while active > 0 { try await ContinuousClock().sleep(for: .milliseconds(25)) }
        for (id, resources) in tracked {
            if let followUp = resources.followUp {
                if (try? await resources.reply.deleteFollowUp(followUp)) != nil { followUpDeleted(id) }
            }
            if resources.original {
                if (try? await resources.reply.deleteOriginal()) != nil { originalDeleted(id) }
            }
        }
        guard summary().unconfirmed == 0 else { throw InteractionSmoke.Failure.cleanup }
    }

    func summary() -> (unfinished: [String], unconfirmed: Int) {
        let unfinished = InteractionProbe.Step.allCases.filter { required.contains($0) && !finished.contains($0) }.map(\.rawValue)
        let pending = tracked.values.reduce(possibleFallbacks) { total, entry in
            total + (entry.original ? 1 : 0) + (entry.followUp != nil || entry.followUpUnconfirmed ? 1 : 0)
        }
        return (unfinished, pending)
    }
}
