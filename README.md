# Silicord

Silicord is a Swift-native Discord bot framework in development for Apple Silicon Macs. It provides typed Snowflake identifiers, a bot-authenticated REST client, and a single-connection Discord Gateway v10 client.

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state. Build a `DiscordRoute` from fixed literals and parameters; mark top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for raw or empty responses and `decode` for JSON. Non-successful HTTP responses throw `DiscordAPIError`.

For typed operations, use `currentUser()`, `channel(_:)`, `message(_:in:)`, `createMessage(_:in:allowedMentions:)`, or `deleteMessage(_:in:)`. Message creation supports plain text and suppresses all mention categories unless you opt in.

## Bot client

`DiscordClient` combines one authenticated REST client and one Gateway connection.
Create it with a bot token or an existing REST client. Use `client.rest` and
`client.gateway` to access the lower-level APIs.

```swift
let client = try DiscordClient(botToken: token, intents: [.guildMessages, .messageContent])
try await client.withEvents { events in
    for try await event in events {
        if case .messageCreate(let received) = event.payload {
            handleMessage(received.message, guild: received.guildID)
        }
    }
}
```

`withEvents` shuts down the Gateway when the consumer returns or throws. The
consumer runs in the calling task and must cooperate with cancellation. For
explicit ownership, use `start()` and `shutdown()`. Start returns before READY;
ending iteration alone does not stop a manually started connection. The
Gateway is single-use. To start again, create a client reusing the same REST
client, which remains usable after shutdown.

### Run the ping bot

Provide `DISCORD_BOT_TOKEN` and `DISCORD_TEST_CHANNEL_ID` in the process
environment using your secret manager or local shell configuration. Do not put
the token in source or pass it as a command-line argument. With the bot allowed
to read and send messages in the specified channel and the [Message Content intent](https://docs.discord.com/developers/events/gateway#message-content-intent)
enabled for it, run `swift run silicord-ping-bot`. Send `!ping` as a user in
that channel for a `pong` reply. The example ignores bot and webhook authors
and closes the Gateway on Ctrl-C or SIGTERM.

## Gateway

Use `DiscordGatewayIntents` to request only the
[intents](https://docs.discord.com/developers/events/gateway#gateway-intents)
you need. The underlying REST-to-Gateway factory also accepts a raw `UInt64`.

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
disconnect. When a failure streak starts with a server-requested reconnect
and a resumable session, the client resumes without backoff. A non-resumable
session requires a fresh Identify. Retries stop after 12 consecutive failures
without sustained health. Identify limits are coordinated only within one
REST client. Do not run competing clients for the same bot.

This foundation supports one unsharded connection with uncompressed JSON.
It does not persist sessions or implement compression, ETF, sharding, or voice.

## Requirements

- Apple Silicon (arm64) and macOS 26.6 or later
- Xcode with Swift 6.4 or later

Run `swift test` from the repository root. The current tests run offline and require no credentials.
See [release verification](Docs/ReleaseVerification.md) for offline benchmarks,
stress workloads, sanitizer checks, and public API and DocC verification.

For the opt-in read-only REST smoke test, set `DISCORD_BOT_TOKEN`, `DISCORD_TEST_GUILD_ID`, and `DISCORD_TEST_CHANNEL_ID` in the ignored `.env` for the dedicated test bot and guild. Use unquoted or quoted values without inline comments. Run `swift run silicord-rest-smoke --live` from the repository root. It reads only bot identity and the configured channel, verifies the channel's guild, and prints no credentials or response payloads.

For the opt-in Gateway smoke test, run `swift run silicord-gateway-smoke --live`
with the same dedicated `.env`. It verifies the REST bot identity and configured
test channel, opens one Gateway socket with no optional intents, checks READY
against the REST identity and test guild, waits for two heartbeat acknowledgments,
and shuts down. It has a 120-second deadline, never reconnects or touches messages,
and prints neither credentials nor payloads.

To run the **write-enabled message round trip** in the dedicated test channel,
run `swift run silicord-gateway-smoke --live --round-trip` with the same `.env`.
The bot needs permission to view the channel, send messages, and read message
history. The test opens one socket with `.guildMessages` and no privileged
intents, waits for READY, posts one uniquely marked message with mentions
suppressed, verifies the Gateway event and REST fetch, then deletes the message.
Verification has a 45-second deadline and cleanup has a separate 12-second
deadline. On failure or cancellation it attempts cleanup using the verified ID,
or looks for an exact author, channel, and marker match in recent history if
the create response was lost. It reports unconfirmed cleanup explicitly. Forced
process termination can interrupt cleanup.

## License

[MIT](LICENSE)
