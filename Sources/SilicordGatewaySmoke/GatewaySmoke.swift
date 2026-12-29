import Darwin
import Foundation
import Silicord
import SilicordSmokeSupport

@main
struct GatewaySmoke {
    static func main() async {
        let options = Array(CommandLine.arguments.dropFirst())
        if options == ["--live", "--guild-resources"] {
            do {
                try await withShutdownSignals { try await GuildResourceSmoke.run() }
            } catch let error as SmokeConfiguration.Error {
                fail(error.message)
            } catch let error as GuildResourceSmoke.Failure {
                fail(error.message)
            } catch let error as DiscordAPIError {
                fail(error.description)
            } catch {
                fail("Guild resource verification did not complete.")
            }
            return
        }
        if options == ["--live", "--interaction-management"] || options == ["--live", "--interactions"]
            || options == ["--live", "--interactions", "--context-only"] {
            do {
                try await withShutdownSignals {
                    try await InteractionSmoke.run(
                        interactive: options.contains("--interactions"), contextOnly: options.contains("--context-only")
                    )
                }
            } catch let error as SmokeConfiguration.Error {
                fail(error.message)
            } catch let error as InteractionSmoke.Failure {
                fail(error.message)
            } catch let error as DiscordAPIError {
                fail("Discord rejected an interaction verification request: \(error.description)")
            } catch is CancellationError {
                fail("Interaction verification was cancelled.")
            } catch {
                fail("Interaction verification failed without a confirmed result.")
            }
            return
        }
        if CommandLine.arguments.dropFirst().elementsEqual(["--live", "--round-trip"]) {
            do {
                try await withShutdownSignals { try await MessageRoundTrip.run() }
                print("Discord integration round trip completed. See verified and skipped operations above.")
            } catch let error as SmokeConfiguration.Error {
                fail(error.message)
            } catch let error as MessageRoundTrip.Failure {
                fail(error.message)
            } catch let error as DiscordAPIError {
                fail("Discord rejected an integration request: \(error.description)")
            } catch is CancellationError {
                fail("The integration round trip was cancelled.")
            } catch {
                fail("The integration round trip failed.")
            }
            return
        }
        guard CommandLine.arguments.dropFirst().elementsEqual(["--live"]) else {
            fail("Usage from the repository root: swift run silicord-gateway-smoke --live [--guild-resources | --round-trip | --interaction-management | --interactions [--context-only]]")
        }

        do {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try await verify() }
                group.addTask {
                    try await ContinuousClock().sleep(for: .seconds(120))
                    throw Failure.timedOut
                }
                defer { group.cancelAll() }
                try await group.next()
            }
            print("Discord Gateway smoke passed: bot identity, test channel access, READY identity, two heartbeat ACKs, and normal shutdown.")
        } catch let error as SmokeConfiguration.Error {
            fail(error.message)
        } catch let error as Failure {
            fail(error.message)
        } catch let error as DiscordAPIError {
            fail("A read-only Discord request failed (HTTP \(error.statusCode)).")
        } catch DiscordGatewayError.terminalClose(let code) {
            fail("Discord closed the Gateway connection (code \(code)).")
        } catch DiscordGatewayError.discoveryRejected(let status) {
            fail("Discord rejected Gateway discovery (HTTP \(status)).")
        } catch DiscordGatewayError.sessionStartLimit {
            fail("No Gateway session starts remain; the smoke test did not Identify.")
        } catch {
            fail("The Gateway smoke test could not complete.")
        }
    }

    private static func verify() async throws {
        let configuration = try SmokeConfiguration()
        let client = try DiscordRESTClient(botToken: configuration.token)
        let identity = try await client.currentUser()
        guard identity.isBot == true else { throw Failure.notBot }
        let channel = try await client.channel(configuration.channel)
        guard channel.id == configuration.channel, channel.guildID == configuration.guild else {
            throw Failure.wrongChannel
        }

        let connection = client.makeGatewayConnection(intents: [])
        do {
            let probe = try await connection.startProbe()
            try await verifyReady(probe.events, identity: identity.id, guild: configuration.guild)

            var acks = probe.heartbeatAcknowledgments.makeAsyncIterator()
            for _ in 0..<2 {
                guard await acks.next() != nil else { throw Failure.missingAcknowledgments }
            }
            try Task.checkCancellation()
        } catch {
            await connection.shutdown()
            throw error
        }
        await connection.shutdown()
    }

    private static func verifyReady(
        _ events: AsyncThrowingStream<DiscordGatewayEvent, any Error>, identity: UserID, guild: GuildID
    ) async throws {
        for try await event in events where event.name == "READY" {
            guard case .ready(let ready) = event.payload else { throw Failure.malformedReady }
            guard ready.user.id == identity, ready.guildIDs.contains(guild) else { throw Failure.wrongIdentity }
            return
        }
        throw Failure.missingReady
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(EXIT_FAILURE)
    }

    private enum Failure: Error {
        case timedOut, notBot, wrongChannel, missingReady, malformedReady, wrongIdentity, missingAcknowledgments

        var message: String {
            switch self {
            case .timedOut: "The Gateway smoke test reached its 120-second deadline."
            case .notBot: "Discord did not identify the authenticated REST account as a bot."
            case .wrongChannel: "Discord did not confirm the configured channel and guild relationship."
            case .missingReady: "The Gateway connection ended before READY."
            case .malformedReady: "Discord sent a READY without usable public fields."
            case .wrongIdentity: "Gateway READY did not confirm the REST bot identity and test guild."
            case .missingAcknowledgments: "The Gateway connection ended before two heartbeat acknowledgments."
            }
        }
    }
}
