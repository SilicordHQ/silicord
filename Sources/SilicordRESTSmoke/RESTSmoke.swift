import Darwin
import Foundation
import Silicord

@main
struct RESTSmoke {
    static func main() async {
        guard CommandLine.arguments.dropFirst().elementsEqual(["--live"]) else {
            fail("Usage from the repository root: swift run silicord-rest-smoke --live")
        }

        do {
            let configuration = try Configuration()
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
        } catch let error as Configuration.Error {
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

private struct Configuration {
    let token: String
    let guild: GuildID
    let channel: ChannelID

    struct Error: Swift.Error {
        let message: String
    }

    init() throws {
        let url = URL(filePath: ".env")
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            throw Error(message: "Cannot read the dedicated .env from the repository root.")
        }

        let keys: Set<String> = ["DISCORD_BOT_TOKEN", "DISCORD_TEST_GUILD_ID", "DISCORD_TEST_CHANNEL_ID"]
        var values: [String: String] = [:]
        for line in contents.split(whereSeparator: \.isNewline) {
            var setting = line.trimmingCharacters(in: .whitespaces)
            if setting.hasPrefix("export ") { setting = String(setting.dropFirst("export ".count)) }
            let fields = setting.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard fields.count == 2 else { continue }
            let name = fields[0].trimmingCharacters(in: .whitespaces)
            guard keys.contains(name) else { continue }
            guard values[name] == nil else { throw Error(message: "Duplicate \(name) in .env.") }
            var value = fields[1].trimmingCharacters(in: .whitespaces)
            if let quote = value.first, (quote == "\"" || quote == "'"), value.count >= 2, value.last == quote {
                value = String(value.dropFirst().dropLast())
            }
            values[name] = value
        }

        guard let guild = values["DISCORD_TEST_GUILD_ID"].flatMap({ GuildID($0) }), guild.rawValue != 0 else {
            throw Error(message: "Missing or invalid DISCORD_TEST_GUILD_ID in .env.")
        }
        guard let channel = values["DISCORD_TEST_CHANNEL_ID"].flatMap({ ChannelID($0) }), channel.rawValue != 0 else {
            throw Error(message: "Missing or invalid DISCORD_TEST_CHANNEL_ID in .env.")
        }
        guard let token = values["DISCORD_BOT_TOKEN"], !token.isEmpty else {
            throw Error(message: "Missing DISCORD_BOT_TOKEN in .env.")
        }

        self.token = token
        self.guild = guild
        self.channel = channel
    }
}
