# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. It provides typed Snowflake identifiers, a bot-authenticated REST client, and a single-connection Discord Gateway v10 client.

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state. Build a `DiscordRoute` from fixed literals and parameters; mark top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for raw or empty responses and `decode` for JSON. Non-successful HTTP responses throw `DiscordAPIError`.

For typed operations, use `currentUser()`, `channel(_:)`, `message(_:in:)`, or `createMessage(_:in:allowedMentions:)`. Message creation supports plain text and suppresses all mention categories unless you opt in.

## Gateway

Create a Gateway connection from the bot's REST client using
`DiscordGatewayIntents`. Request only the [intents](https://docs.discord.com/developers/events/gateway#gateway-intents)
you need. `DiscordGatewayIntents(rawValue:)` preserves flags that Silicord does
not yet name, and the factory still accepts a raw `UInt64`.

```swift
let gateway = rest.makeGatewayConnection(intents: [.guildMessages, .directMessages])
let events = try await gateway.start()
var previous: DiscordGatewayEvent?

do {
    for try await event in events {
        let newSession = previous.map { $0.sessionIndex != event.sessionIndex } ?? false
        if newSession || event.droppedEvents(since: previous) > 0 {
            // Invalidate state that depended on the prior session or missed events.
        }
        previous = event
        if case .messageCreate(let received) = event.payload {
            handleMessage(received.message, guild: received.guildID)
        }
    }
} catch {
    await gateway.shutdown()
    throw error
}
await gateway.shutdown()
```

`start()` returns before authentication. Keep the connection alive and call
`shutdown()` to cancel socket activity and retry delays. It closes an open
socket normally to invalidate the session. Ending iteration does not shut down
the connection. To start again, create a new connection from the same REST client.

`READY` exposes bot identity, API version, application ID, and guild IDs, but
not its session ID or resume URL. `RESUMED` marks the end of replay.
`MESSAGE_CREATE` exposes the core message plus optional guild and channel
context and mentioned user IDs. Discord may withhold message content unless
the bot has the privileged `.messageContent` intent. Unknown names are
preserved. Their bodies can be decoded into caller-defined types if the
original JSON envelope is at most 64 KiB; a larger unknown event still has
its name and sequence. A valid dispatch whose known body cannot be decoded
is delivered as `.malformed` and advances the resume cursor. Treat it as
missing event data.

The stream is for one consumer and delivers dispatches in receive order. It
keeps the newest 256 and drops the oldest without blocking the socket.
Call `droppedEvents(since:)` with the previous consumed event, or nil on the
first iteration, to detect local loss before processing the next event.
`sessionIndex` changes on every fresh Identify confirmed by READY, even if
READY itself is dropped. Resume and replay keep the same index. Resume only
recovers events missed at the socket, not local buffer drops. Rebuild any
affected state from an authoritative source. Buffered events can drain before
the stream ends or throws after shutdown or terminal failure.

The connection discovers its endpoint and session-start budget through
authenticated `GET /gateway/bot`. It sends heartbeats with the latest received
sequence and attempts Resume after a missed acknowledgment or another resumable
disconnect. Invalid sessions require a fresh Identify. Jittered retries stop
after 12 consecutive failures without sustained health. Identify limits are
coordinated only within one REST client. Do not run competing clients for
the same bot.

This foundation supports one unsharded connection with uncompressed JSON.
It does not persist sessions or implement compression, ETF, sharding, or voice.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.

For the opt-in read-only REST smoke test, set `DISCORD_BOT_TOKEN`, `DISCORD_TEST_GUILD_ID`, and `DISCORD_TEST_CHANNEL_ID` in the ignored `.env` for the dedicated test bot and guild. Use unquoted or quoted values without inline comments. Run `swift run silicord-rest-smoke --live` from the repository root. It reads only bot identity and the configured channel, verifies the channel's guild, and prints no credentials or response payloads.

For the opt-in Gateway smoke test, run `swift run silicord-gateway-smoke --live`
with the same dedicated `.env`. It verifies the REST bot identity and configured
test channel, opens one Gateway socket with no optional intents, checks READY
against the REST identity and test guild, waits for two heartbeat acknowledgments,
and shuts down. It has a 120-second deadline, never reconnects or touches messages,
and prints neither credentials nor payloads.

## License

[MIT](LICENSE)
