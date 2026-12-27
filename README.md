# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. Its goal is to cover the officially documented Discord bot APIs, including voice and audio. The current package provides typed Discord Snowflake identifiers with JSON string serialization and creation timestamps. It does not connect to Discord yet.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.

## License

[MIT](LICENSE)
