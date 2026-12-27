import Darwin
import Foundation
import Silicord
import SilicordSmokeSupport

@main
struct RESTSmoke {
    static func main() async {
        guard CommandLine.arguments.dropFirst().elementsEqual(["--live"]) else {
            fail("Usage from the repository root: swift run silicord-rest-smoke --live")
        }

        do {
            let configuration = try SmokeConfiguration()
            let client = try DiscordRESTClient(botToken: configuration.token)
            let identity = try await client.currentUser()
            guard identity.isBot == true else {
                fail("Identity check failed: Discord did not identify the account as a bot.")
            }
            let channel = try await client.channel(configuration.channel)
            guard channel.id == configuration.channel, channel.guildID == configuration.guild else {
                fail("Channel check failed: Discord did not confirm the configured channel and guild relationship.")
            }
            print("Discord REST smoke test passed: bot identity and test channel membership verified.")
        } catch let error as SmokeConfiguration.Error {
            fail(error.message)
        } catch DiscordRESTError.invalidToken {
            fail("Invalid DISCORD_BOT_TOKEN. Expected a bot token without the Bot prefix.")
        } catch let error as DiscordAPIError {
            switch error.statusCode {
            case 401:
                fail("Discord rejected bot authentication (HTTP 401).")
            case 403, 404:
                fail("Discord denied access or could not find the test channel (HTTP \(error.statusCode)). Check the test configuration and permissions.")
            default:
                fail("Discord rejected a read-only smoke request (HTTP \(error.statusCode)).")
            }
        } catch {
            fail("A read-only smoke request failed to connect or returned an unexpected response.")
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
