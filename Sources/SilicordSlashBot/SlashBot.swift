import Darwin
import Foundation
import Silicord
import SilicordSmokeSupport

@main
struct SlashBot {
    static func main() async {
        let arguments = Array(CommandLine.arguments.dropFirst())
        guard arguments == ["--deploy"] || arguments == ["--run"] else {
            print("Usage: swift run silicord-slash-bot --deploy | --run")
            exit(1)
        }
        let environment = ProcessInfo.processInfo.environment
        guard let token = environment["DISCORD_BOT_TOKEN"],
              let applicationID = environment["DISCORD_APPLICATION_ID"].flatMap(ApplicationID.init),
              let guildID = environment["DISCORD_TEST_GUILD_ID"].flatMap(GuildID.init) else {
            print("Set DISCORD_BOT_TOKEN, DISCORD_APPLICATION_ID, and DISCORD_TEST_GUILD_ID.")
            exit(1)
        }

        do {
            let client = try DiscordClient(botToken: token, intents: [.guilds])
            let router = try makeRouter(for: applicationID)
            let scope = DiscordApplicationCommandScope.guild(guildID)
            if arguments == ["--deploy"] {
                let deployed = try await router.deploy(using: client.rest, in: scope)
                print("Registered \(deployed.registrations.count) test guild commands.")
                return
            }

            let commands = try await client.rest.applicationCommands(for: applicationID).list(in: scope)
            let names = Set(router.definitions.map { $0.name.value })
            let registrations = commands.compactMap(DiscordCommandRegistration.init).filter {
                $0.kind == .chatInput && $0.scope == scope && names.contains($0.name)
            }
            guard registrations.count == router.definitions.count else {
                print("Run with --deploy to register the example commands in the test guild.")
                exit(1)
            }
            let prepared = try router.prepare(registrations: registrations)
            try await withShutdownSignals {
                try await client.withInteractions(prepared) { session in
                    for await diagnostic in session.diagnostics {
                        print("Interaction \(diagnostic.sequence): \(diagnostic.kind)")
                    }
                }
            }
        } catch is CancellationError {
            // Ctrl-C or SIGTERM ended the execution scope.
        } catch {
            print("The command example failed. Confirm the application IDs, bot configuration, and test guild access.")
            exit(1)
        }
    }

    private static func makeRouter(for applicationID: ApplicationID) throws -> DiscordCommandRouter {
        let fruit = DiscordCommandArgument(
            .string(suggestions: .autocomplete), name: .init("fruit"), description: .init("A fruit"), isRequired: true
        )
        let echo = DiscordApplicationCommandDefinition(
            .chatInput(description: .init("Echo your fruit"), options: .arguments([fruit])), name: .init("silicord-fruit")
        )
        let later = DiscordApplicationCommandDefinition(
            .chatInput(description: .init("Reply after a short wait")), name: .init("silicord-later")
        )
        return try DiscordCommandRouter(applicationID: applicationID, routes: [
            .slash(echo, handlers: [.init(autocomplete: ["fruit": { _, arguments, responder in
                guard case .string(let prefix) = arguments["fruit"] else { return try await responder.respond(with: .empty) }
                let choices = ["apple", "apricot", "banana"].filter { $0.hasPrefix(prefix.lowercased()) }
                try await responder.respond(with: .strings(choices.map { .init(name: .init($0), value: $0) }))
            }]) { _, arguments, responder in
                guard case .string(let fruit) = arguments["fruit"] else { return }
                _ = try await responder.reply("You chose \(fruit).", visibility: .ephemeral)
            }]),
            .slash(later, handlers: [.init(acknowledgment: .deferReply(visibility: .ephemeral)) { _, _, responder in
                try await Task.sleep(for: .milliseconds(250))
                _ = try await responder.editOriginal(.init(content: .value("Done.")))
            }]),
        ])
    }
}
