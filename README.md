# Silicord

Silicord is a Swift library for Discord bots on Apple Silicon Macs. It provides typed Snowflake identifiers, a bot-authenticated REST client, and a single-connection Discord Gateway v10 client. Silicord is pre-1.0, and its public API may evolve in future minor releases.

## Install with SwiftPM

You need Apple Silicon (arm64), macOS 26.6 or later, and an Xcode toolchain with Swift 6.4 or later. Set your package's minimum macOS version to 26.6 or later.

In `Package.swift`, add this to the package's `dependencies`:

```swift
.package(url: "https://github.com/itssuross/silicord.git", exact: "0.2.0")
```

Add the library product to your bot target's `dependencies`:

```swift
.product(name: "Silicord", package: "silicord")
```

## Bot client

`DiscordClient` combines one authenticated REST client and one Gateway connection.
Create it with a bot token or an existing REST client. Use `client.rest` and
`client.gateway` to access the lower-level APIs.

```swift
import Silicord

func runPingBot(token: String, channel: ChannelID) async throws {
    let client = try DiscordClient(botToken: token, intents: [.guildMessages, .messageContent])
    try await client.withEvents { events in
        for try await event in events {
            guard case .messageCreate(let received) = event.payload,
                  received.message.channelID == channel,
                  case .user = received.message.author.id,
                  received.message.author.isBot != true,
                  received.message.content == "!ping" else { continue }
            _ = try await client.rest.createMessage("pong", in: channel)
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
enabled for it, run `swift run silicord-ping-bot` from a checkout of the `v0.2.0`
tag. Send `!ping` as a user in that channel for a `pong` reply. The example
ignores bot and webhook authors and closes the Gateway on Ctrl-C or SIGTERM.

## REST

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state.
The client supports bot identity, channel lookup, and single-message fetch,
plain-text creation, and deletion.

`messages(in:cursor:limit:)` fetches a page of channel history, newest first.
To continue toward older messages, pass the last message ID as a `.before`
cursor. `pinnedMessages(in:before:limit:)` uses the current channel pins
endpoint. Pass its `nextCursor` as `before` to continue.

Use `editMessage(_:in:with:)` to update text or retain a subset of existing
attachments. The patch distinguishes omitted fields, explicit nulls, and
empty values. Creating and editing messages suppress mention parsing by
default. Use `pinMessage`, `unpinMessage`, and `bulkDeleteMessages` for channel
moderation. Bulk deletion requires 2 to 100 distinct recent messages in a guild
channel. Discord remains authoritative for permissions and message validity.

Use `createReaction`, `deleteOwnReaction`, `deleteUserReaction`, and
`deleteAllReactions` to manage reactions. Pass raw Unicode or a custom emoji's
name and `EmojiID`; the client handles URL encoding. `reactionUsers` lists
normal or burst reactions. Pass the last user's ID as `after` to continue.

The guild and application emoji APIs list, fetch, upload, modify, and delete
custom emojis. `DiscordEmojiImage` accepts encoded JPEG, PNG, GIF, WebP, or AVIF
data up to 256 KiB and does not resize or transcode it. Discord validates the
image and permissions. Only guild emoji mutations support role restrictions
and audit-log reasons.

For other Discord v10 operations, including edit uploads, embeds, components,
and flags, build a `DiscordRoute` from fixed literals and parameters and mark
top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for
raw or empty responses and `decode` for JSON. Non-successful HTTP responses
throw `DiscordAPIError`.

### Application commands

Use `rest.applicationCommands(for: applicationID)` to manage slash, user,
and message commands. Supply the application's ID, not the bot user's ID.
For example, to register a slash command in a test guild:

```swift
let commands = rest.applicationCommands(for: applicationID)
let definition = DiscordApplicationCommandDefinition(
    .chatInput(description: .init("Show the bot's status")),
    name: .init("status")
)
let registered = try await commands.upsert(definition, in: .guild(guildID))
```

Use `.global` for global registration. Global updates may take time to
reach users. `bulkOverwrite(in:with:)` replaces the entire selected scope,
including other command types; passing an empty array deletes every
command in that scope. Guild permission overrides can be read, not
written, with bot authentication. Starting the Gateway does not deploy
commands, and command management does not respond to interactions.

## Gateway

Use `DiscordGatewayIntents` to request only the
[intents](https://docs.discord.com/developers/events/gateway#gateway-intents)
you need. The underlying REST-to-Gateway factory also accepts a raw `UInt64`.

`READY` exposes bot identity, API version, application ID, and guild IDs, but
not its session ID or resume URL. `RESUMED` marks the end of replay.
`MESSAGE_CREATE` exposes the core message plus optional guild and channel
context and mentioned user IDs. Typed dispatches also cover `MESSAGE_UPDATE`,
`MESSAGE_DELETE`, `MESSAGE_DELETE_BULK`, all four `MESSAGE_REACTION_*` events,
`CHANNEL_PINS_UPDATE`, and `GUILD_EMOJIS_UPDATE`. Request the guild or direct
message and reaction intents as appropriate, `.guilds` for guild channel pin
updates, and `.guildExpressions` for guild emoji changes. Direct-message pin
updates use `.directMessages`.

`MESSAGE_UPDATE` provides a partial message, not a complete `DiscordMessage`.
Only the message and channel IDs are required. Omitted fields are distinct
from supplied empty strings, empty arrays, or false. Nullable edit and
reference fields use `DiscordGatewayField` to distinguish omitted, null, and
supplied values. Pin updates use the same states for the last pin timestamp.
Discord may withhold message content unless the bot has the privileged
`.messageContent` intent; an empty value does not prove that content was
cleared. Nested resources without dedicated types, such as embeds and
components, are available as `DiscordGatewayObject` values.

Reaction events preserve the numeric reaction type and burst metadata when
defined for the event. An emoji may have no ID (Unicode) or have a custom ID
but no available name. Guild emoji updates carry the guild's custom emoji list.

In v0.2.0, these events produce new `DiscordGatewayEvent.Payload` cases instead
of `.unknown`. Update exhaustive switches on that public enum or add a
`default` branch if unhandled dispatches can be ignored.

### Interaction observations

`INTERACTION_CREATE` delivers `.interactionCreate` with a token-free
`DiscordInteractionObservation`. It distinguishes slash commands, user and
message context menus, and autocomplete. The invocation guild is separate from
the command's registration scope. The caller is also separate from the user or
guild whose installation authorized the interaction.

Options preserve nested branches, typed values, and the focused autocomplete
argument without filling in missing arguments. User, channel, role, mentionable,
and attachment IDs can be present without resolved objects. Resolved data uses
typed IDs and partial resources; it never triggers REST lookups.

If you previously decoded `INTERACTION_CREATE` from `.unknown`, switch to
`.interactionCreate(let observation)`. Update exhaustive switches on
`DiscordGatewayEvent.Payload`, or add a `default` for dispatches you can ignore.
Unsupported interaction variants and malformed interaction bodies expose only
decodable identifiers and numeric codes, never raw JSON or response tokens.
Observations cannot be used to obtain a responder.

### Interaction response capabilities

`DiscordCommandResponder` implements immediate text replies, deferral, and
original and follow-up message operations. Reply, defer, and follow-up creation
can request ephemeral visibility. Edits reuse `DiscordMessageEdit` and cannot
change visibility. Mentions are suppressed by default.
`DiscordAutocompleteResponder` only accepts typed string, integer, number,
or empty choices. Neither responder can be constructed by a caller. The
production dispatcher and router will supply these capabilities in Mission 019;
`start()` and `withEvents` still only expose observations.

Each interaction has one acknowledgment shared by all copies of a responder.
If the outcome is unknown, do not issue another callback or blindly repeat a
follow-up POST. A successful original lookup can show that a message exists,
but cannot prove which callback Discord accepted. Complete a deferred original
with `editOriginal` and nonempty text before creating follow-ups. The library
rejects follow-ups while that edit is pending rather than using Discord's
deprecated first-follow-up behavior.

The HTTP path uses the interaction credential, never bot authorization.
Rate-limit scheduling is separate from bot REST. Queueing, rate-limit waits,
and transport execution share one conservative deadline for acknowledgment.
Replay does not grant fresh time, and acknowledging does not extend the
interaction token's lifetime.

### Dispatch buffering and recovery

Other unsupported dispatch names are preserved. Their bodies can be decoded
into caller-defined types if the original JSON envelope is at most 64 KiB;
a larger unknown event still has its name and sequence. A valid dispatch whose
known body cannot be decoded still advances the resume cursor. Treat it as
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

## Current limitations

Only one unsharded Gateway connection using uncompressed JSON is supported.
Sessions are not persisted. Compression, ETF, sharding, and voice are not
implemented. Typed REST operations and dispatches cover only the subset
described above. REST rate-limit coordination does not span processes.

## Verification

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

To run the **write-enabled integration** in the dedicated test guild and text
channel, run `swift run silicord-gateway-smoke --live --round-trip` with the
same `.env`. Do not run it concurrently with another client for the test bot.
Before writes, the test checks the REST bot and application against Gateway
READY and checks that the configured text channel belongs to the test guild.
It opens one socket with guild, message, reaction, and expression intents,
with no privileged intents.

The test creates three uniquely marked messages with mentions suppressed. It
checks history, editing, Unicode reactions and reacting users, two pages of pins,
and single and bulk deletion against the corresponding typed events. It also
exercises list, create, fetch, rename, and delete for a temporary guild emoji
and a temporary application emoji, checking guild emoji events. The test
prints explicit skips for Discord permission or capacity denials on optional
operations. It does not modify permissions or existing messages or emojis.

Verification has a 90-second deadline, and cleanup has a separate 20-second
deadline. Cleanup uses tracked IDs or an exact, unique match within the
verified scope if a create response was lost. It checks for pin notices
authored by the bot that reference this run's messages, and reports any
unconfirmed cleanup. Forced process termination can interrupt cleanup.

## License

[MIT](LICENSE)
