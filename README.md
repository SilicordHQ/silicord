# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. It provides typed Snowflake identifiers, a bot-authenticated REST client, and a single-connection Discord Gateway v10 client.

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state. Build a `DiscordRoute` from fixed literals and parameters; mark top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for raw or empty responses and `decode` for JSON. Non-successful HTTP responses throw `DiscordAPIError`.

For typed operations, use `currentUser()`, `channel(_:)`, `message(_:in:)`, or `createMessage(_:in:allowedMentions:)`. Message creation supports plain text and suppresses all mention categories unless you opt in.

## Gateway

Create a Gateway connection from the bot’s REST client. Pass the bitwise union of the
[Gateway intents](https://docs.discord.com/developers/events/gateway#gateway-intents) the bot needs.

```swift
let gateway = rest.makeGatewayConnection(intents: 1) // GUILDS
let events = try await gateway.start()
do {
    for try await event in events {
        // READY starts a new session; RESUMED follows replay in an existing session.
        handleDispatch(name: event.name, sequence: event.sequence)
    }
} catch {
    await gateway.shutdown()
    throw error
}
await gateway.shutdown()
```

`start()` launches the connection without waiting for `READY`. Keep the connection
alive and call `shutdown()` when the bot should go offline, even if no task is
consuming events. Shutdown cancels discovery, socket activity, and retry delays;
an open socket is closed normally to invalidate its session. A connection is
single-use. To start again, create a new connection from the same REST client.

The stream is for one consumer and exposes dispatch names and sequence numbers,
not event bodies. It buffers the newest 256 dispatches, dropping the oldest on
overflow. The consumer can miss `READY` or `RESUMED` if it falls behind; dropping
events does not affect the wire-level resume cursor. On shutdown or terminal
failure, buffered events can drain before the stream ends or throws. Ending
iteration does not shut down the socket.

The connection discovers its endpoint and session-start budget through
authenticated `GET /gateway/bot`. It refreshes the short-lived discovery snapshot
when needed. It sends heartbeats with the latest received sequence and attempts
Resume after a missed acknowledgment or another resumable disconnect. Invalid
sessions and close codes that invalidate the session instead require a fresh
Identify. Retries use jittered backoff and stop after 12 consecutive failures
without sustained health. The client limits Identify to one in a five-second
window and stops when no session starts remain. These controls are local to
one REST client; do not run competing clients for the same bot.

This foundation supports one unsharded connection, uncompressed JSON, and
dispatch metadata. It does not persist sessions, implement compression, ETF,
sharding, voice, or expose event bodies.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.

For the opt-in read-only REST smoke test, set `DISCORD_BOT_TOKEN`, `DISCORD_TEST_GUILD_ID`, and `DISCORD_TEST_CHANNEL_ID` in the ignored `.env` for the dedicated test bot and guild. Use unquoted or quoted values without inline comments. Run `swift run silicord-rest-smoke --live` from the repository root. It reads only bot identity and the configured channel, verifies the channel's guild, and prints no credentials or response payloads.

## License

[MIT](LICENSE)
