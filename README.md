# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. It currently provides typed Snowflake identifiers and a bot-authenticated Discord REST client. It does not yet provide endpoint models, a Gateway client, or voice support.

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state. Build a `DiscordRoute` from fixed literals and parameters; mark top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for raw or empty responses and `decode` for JSON. Non-successful HTTP responses throw `DiscordAPIError`.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.

## License

[MIT](LICENSE)
