import Foundation
import Silicord

package struct SmokeConfiguration {
    package let token: String
    package let guild: GuildID
    package let channel: ChannelID
    package let application: ApplicationID?

    package struct Error: Swift.Error {
        package let message: String
    }

    package init() throws {
        let url = URL(filePath: ".env")
        guard let contents = try? String(contentsOf: url, encoding: .utf8) else {
            throw Error(message: "Cannot read the dedicated .env from the repository root.")
        }

        let keys: Set<String> = ["DISCORD_BOT_TOKEN", "DISCORD_APPLICATION_ID", "DISCORD_TEST_GUILD_ID", "DISCORD_TEST_CHANNEL_ID"]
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
        self.application = values["DISCORD_APPLICATION_ID"].flatMap { ApplicationID($0) }
    }
}
