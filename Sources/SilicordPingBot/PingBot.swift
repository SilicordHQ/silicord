import Darwin
import Foundation
import Silicord
import SilicordSmokeSupport

@main
struct PingBot {
    static func main() async {
        let environment = ProcessInfo.processInfo.environment
        guard let token = environment["DISCORD_BOT_TOKEN"],
              let channel = environment["DISCORD_TEST_CHANNEL_ID"].flatMap(ChannelID.init),
              channel.rawValue != 0 else {
            fail("Set DISCORD_BOT_TOKEN and DISCORD_TEST_CHANNEL_ID in the process environment.")
        }

        do {
            let bot = try DiscordClient(botToken: token, intents: [.guildMessages, .messageContent])
            try await withShutdownSignals {
                try await bot.withEvents { events in
                    for try await event in events {
                        guard case .messageCreate(let created) = event.payload,
                              created.message.channelID == channel,
                              case .user = created.message.author.id,
                              created.message.author.isBot != true,
                              created.message.content == "!ping" else { continue }
                        _ = try await bot.rest.createMessage("pong", in: channel)
                    }
                }
            }
        } catch is CancellationError {
            return
        } catch {
            fail("The bot stopped after a Gateway or REST failure.")
        }
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(EXIT_FAILURE)
    }
}
