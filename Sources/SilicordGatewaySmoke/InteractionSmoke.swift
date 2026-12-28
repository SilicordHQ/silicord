import Foundation
import Silicord
import SilicordSmokeSupport
import Synchronization

enum InteractionSmoke {
    enum Failure: Error {
        case missingApplication, wrongScope, timeout, interrupted, collision, mismatch(String), cleanup

        var message: String {
            switch self {
            case .missingApplication: "Set DISCORD_APPLICATION_ID for the dedicated bot in .env."
            case .wrongScope: "Discord did not confirm the configured dedicated application, bot, guild, and text channel."
            case .timeout: "The verification deadline expired; listed unfinished steps were not verified."
            case .interrupted: "The Gateway session ended or changed during verification."
            case .collision: "A temporary command name already exists; no matching command was overwritten."
            case .mismatch(let step): "Verification failed: \(step)."
            case .cleanup: "Some cleanup was unconfirmed; use the local run output to reconcile it."
            }
        }
    }

    struct Names: Sendable {
        let suffix = UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(24)
        var slash: String { "s020-\(suffix)" }
        var user: String { "S020 \(suffix) U" }
        var message: String { "S020 \(suffix) M" }
    }

    static func run(interactive: Bool, contextOnly: Bool) async throws {
        let config = try SmokeConfiguration()
        guard let expectedApplication = config.application, expectedApplication.rawValue != 0 else {
            throw Failure.missingApplication
        }
        let client = try DiscordClient(botToken: config.token, intents: [.guilds])
        let ownership = Mutex<CommandLedger?>(nil)
        let names = Names()
        let result: Result<Void, any Error>
        do {
            try await within(.seconds(45)) {
                let scope = try await verifyScope(client.rest, config: config, application: expectedApplication)
                ownership.withLock { $0 = CommandLedger(scope: scope) }
                print("Verified dedicated REST bot, application, guild, and text channel.")
                let definitions = interactive ? InteractionProbe.definitions(names) : [
                    DiscordApplicationCommandDefinition(.chatInput(description: .init("Silicord verification")), name: .init(names.slash)),
                ]
                try await verifyManagement(definitions, scope: scope, ownership: ownership)
            }
            if interactive, let ledger = ownership.withLock({ $0 }) {
                try await InteractionProbe(scope: ledger.scope, names: names, contextOnly: contextOnly)
                    .run(client, registrations: ledger.registrations)
            }
            result = .success(())
        } catch {
            result = .failure(error)
        }

        await client.shutdown()
        let cleanupNeeded = ownership.withLock { $0?.attempts.isEmpty == false }
        let cleanup = Task.detached {
            try await within(.seconds(20)) {
                if let ledger = ownership.withLock({ $0 }), !ledger.attempts.isEmpty {
                    try await ledger.clean(ownership)
                }
            }
        }
        if case .failure = await cleanup.result {
            let remaining = ownership.withLock { $0?.attempts.map(\.name) ?? [] }
            print("Unconfirmed temporary commands: \(remaining.sorted().joined(separator: ", ")).")
            throw Failure.cleanup
        }
        if cleanupNeeded {
            print("Verified guild command deletion and no remaining owned commands.")
        } else {
            print("No temporary guild commands require cleanup.")
        }
        try result.get()
        try Task.checkCancellation()
    }

    private struct Guild: Decodable { let id: GuildID }

    private static func verifyScope(
        _ rest: DiscordRESTClient, config: SmokeConfiguration, application: ApplicationID
    ) async throws -> RoundTripScope {
        let identity = try await rest.currentUser()
        let route = try DiscordRoute([.literal("applications"), .literal("@me")])
        let current = try await rest.decode(MessageRoundTrip.Application.self, method: .get, from: route)
        let guildRoute = try DiscordRoute([.literal("guilds"), .majorParameter(config.guild.description)])
        let guild = try await rest.decode(Guild.self, method: .get, from: guildRoute)
        let channel = try await rest.channel(config.channel)
        guard identity.id.rawValue != 0, identity.isBot == true, current.id == application,
              current.bot.map({ $0.id == identity.id }) != false, guild.id == config.guild,
              channel.id == config.channel, channel.guildID == guild.id, channel.type == 0 else { throw Failure.wrongScope }
        return RoundTripScope(rest: rest, channel: channel.id, guild: guild.id, bot: identity.id, application: current.id)
    }

    private static func verifyManagement(
        _ definitions: [DiscordApplicationCommandDefinition], scope: RoundTripScope, ownership: borrowing Mutex<CommandLedger?>
    ) async throws {
        let management = scope.rest.applicationCommands(for: scope.application)
        let registrationScope = DiscordApplicationCommandScope.guild(scope.guild)
        let before = try await management.list(in: registrationScope)
        let names = Set(definitions.map(\.name.value))
        guard before.allSatisfy({ !names.contains($0.name) }) else { throw Failure.collision }

        for definition in definitions {
            let attempt = CommandLedger.Attempt(definition)
            ownership.withLock { $0?.attempts.append(attempt) }
            let command: DiscordApplicationCommand
            do {
                command = try await management.upsert(definition, in: registrationScope)
            } catch let error as DiscordAPIError where MessageRoundTrip.definitelyRejected(error) {
                ownership.withLock { $0?.attempts.removeAll { $0.name == attempt.name } }
                throw error
            }
            guard attempt.matches(command, scope: scope), !before.contains(where: { $0.id == command.id }),
                  let registration = DiscordCommandRegistration(command) else { throw Failure.mismatch("created command identity") }
            ownership.withLock { $0?.registrations.append(registration) }
        }

        let registrations = ownership.withLock { $0?.registrations ?? [] }
        let listed = try await management.list(in: registrationScope)
        for registration in registrations {
            let found = try await management.get(registration.commandID, in: registrationScope)
            guard DiscordCommandRegistration(found) == registration,
                  listed.contains(where: { DiscordCommandRegistration($0) == registration }) else {
                throw Failure.mismatch("list or fetch registered identity")
            }
        }
        guard let slash = registrations.first, slash.kind == .chatInput else { throw Failure.mismatch("missing owned slash command") }
        let editedDescription = "Silicord verification (edited)"
        let edited = try await management.edit(slash.commandID, in: registrationScope, with: .init(.chatInput(description: editedDescription)))
        guard DiscordCommandRegistration(edited) == slash, edited.description == editedDescription else {
            throw Failure.mismatch("edit response or scope")
        }
        print("Verified guild command upsert, list, fetch, and description edit (\(registrations.count) temporary commands).")

        _ = try await MessageRoundTrip.available("guild command permission list") {
            let permissions = try await management.permissions(in: scope.guild)
            guard permissions.allSatisfy({ $0.guildID == scope.guild && $0.applicationID == scope.application }) else {
                throw Failure.mismatch("guild command permissions scope")
            }
            print("Verified guild command permission list.")
        }
        do {
            _ = try await MessageRoundTrip.available("temporary command permission read") {
                let permissions = try await management.permissions(for: slash.commandID, in: scope.guild)
                guard permissions.guildID == scope.guild, permissions.applicationID == scope.application,
                      permissions.target == .command(slash.commandID) else {
                    throw Failure.mismatch("command permission identity")
                }
                print("Verified command-specific permission read.")
            }
        } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10066 {
            print("Skipped command-specific permission read: Discord reported no permission overrides.")
        }
    }

    static func within(
        _ duration: Duration, _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let deadline = ContinuousClock().now.advanced(by: duration)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await ContinuousClock().sleep(until: deadline)
                throw Failure.timeout
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
}

private struct CommandLedger: Sendable {
    struct Attempt: Sendable {
        let name: String
        let kind: DiscordApplicationCommand.Kind
        let earliest = Date().addingTimeInterval(-5)
        let latest = Date().addingTimeInterval(50)

        init(_ definition: DiscordApplicationCommandDefinition) {
            name = definition.name.value
            kind = switch definition.kind {
            case .chatInput: .chatInput
            case .user: .user
            case .message: .message
            }
        }

        func matches(_ record: DiscordApplicationCommand, scope: RoundTripScope) -> Bool {
            record.name == name && record.kind == kind && record.applicationID == scope.application && record.guildID == scope.guild

        }
    }

    let scope: RoundTripScope
    var attempts: [Attempt] = []
    var registrations: [DiscordCommandRegistration] = []

    func clean(_ ownership: borrowing Mutex<Self?>) async throws {
        let commands = scope.rest.applicationCommands(for: scope.application)
        let registrationScope = DiscordApplicationCommandScope.guild(scope.guild)
        let all = try await commands.list(in: registrationScope)
        var observed = Set<String>()
        for attempt in attempts {
            let known = registrations.first { $0.name == attempt.name }
            let candidates = all.filter { $0.name == attempt.name && $0.kind == attempt.kind }
            if known != nil { observed.insert(attempt.name) }
            // A lost POST reply plus an empty list cannot rule out a late create.
            if candidates.isEmpty { continue }
            guard candidates.count == 1, let record = candidates.first, attempt.matches(record, scope: scope),
                  known.map({ $0 == DiscordCommandRegistration(record) })
                    ?? (record.id.creationDate >= attempt.earliest && record.id.creationDate <= attempt.latest) else { continue }
            observed.insert(attempt.name)
            do {
                try await commands.delete(record.id, in: registrationScope)
            } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10063 {
                continue // Confirm absence with the final scoped list.
            } catch {
                print("Could not confirm deletion of one tracked command; checking final guild list.")
            }
        }
        let after = try await commands.list(in: registrationScope)
        ownership.withLock { ledger in
            ledger?.attempts.removeAll { attempt in
                observed.contains(attempt.name) && after.allSatisfy { candidate in
                    (candidate.name != attempt.name || candidate.kind != attempt.kind)
                        && !registrations.contains { $0.name == attempt.name && $0.commandID == candidate.id }
                }
            }
        }
        guard ownership.withLock({ $0?.attempts.isEmpty == true }) else { throw InteractionSmoke.Failure.cleanup }
    }
}
