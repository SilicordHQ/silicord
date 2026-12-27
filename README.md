# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. It currently provides typed Snowflake identifiers and a bot-authenticated REST client. Gateway and voice support are not implemented.

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state. Build a `DiscordRoute` from fixed literals and parameters; mark top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for raw or empty responses and `decode` for JSON. Non-successful HTTP responses throw `DiscordAPIError`.

For typed operations, use `currentUser()`, `channel(_:)`, `message(_:in:)`, or `createMessage(_:in:allowedMentions:)`. Message creation supports plain text and suppresses all mention categories unless you opt in.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.

For the opt-in read-only REST smoke test, set `DISCORD_BOT_TOKEN`, `DISCORD_TEST_GUILD_ID`, and `DISCORD_TEST_CHANNEL_ID` in the ignored `.env` for the dedicated test bot and guild. Use unquoted or quoted values without inline comments. Run `swift run silicord-rest-smoke --live` from the repository root. It reads only bot identity and the configured channel, verifies the channel's guild, and prints no credentials or response payloads.

## License

[MIT](LICENSE)
