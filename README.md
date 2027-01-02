# Silicord

<img src="assets/silicord.svg" width="96" height="96" alt="Silicord logo: an ivory robot on an orange-to-red background">

Silicord is a Swift library for Discord bots on Apple Silicon Macs. It provides typed Snowflake identifiers, a bot-authenticated REST client, and a single-connection Discord Gateway v10 client. Silicord is pre-1.0, and its public API may evolve in future minor releases.

[Documentation](https://silicord.netlify.app/) · [Discord community](https://discord.gg/Pe9BpwgtZr) · [Examples](https://github.com/SilicordHQ/examples) · [Bot template](https://github.com/SilicordHQ/bot-template) · [Community bot](https://github.com/SilicordHQ/community-bot) ([v0.1.0 release](https://github.com/SilicordHQ/community-bot/releases/tag/v0.1.0))

## Install with SwiftPM

You need Apple Silicon (arm64), macOS 26.6 or later, and an Xcode toolchain with Swift 6.4 or later. Set your package's minimum macOS version to 26.6 or later.
The examples below target Silicord v0.5.0. See the [changelog](CHANGELOG.md#v050) for compatibility notes.

In `Package.swift`, add this to the package's `dependencies`:

```swift
.package(url: "https://github.com/SilicordHQ/silicord.git", exact: "0.5.0")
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
enabled for it, run `swift run silicord-ping-bot` from a matching framework
checkout. Send `!ping` as a user in that channel for a `pong` reply. The example
ignores bot and webhook authors and closes the Gateway on Ctrl-C or SIGTERM.

## REST

Use one `DiscordRESTClient` per bot token so its requests share rate-limit state.
The client supports bot identity, channel lookup, and channel message
creation, retrieval, editing, and deletion.

Received `DiscordMessage` values carry typed embeds, attachment metadata, and
optional message flags. The same model is used for Gateway `MESSAGE_CREATE`
and interaction responses. Unknown flag bits and embed types are preserved.
Decoding does not download attachments. Attachment URLs may be signed; they
are accessible explicitly but omitted from model diagnostics.

`messages(in:cursor:limit:)` fetches a page of channel history, newest first.
To continue toward older messages, pass the last message ID as a `.before`
cursor. `pinnedMessages(in:before:limit:)` uses the current channel pins
endpoint. Pass its `nextCursor` as `before` to continue.

Use `createMessage(_:in:allowedMentions:)` for plain text, or pass a
`DiscordMessageCreate` to `createChannelMessage(_:in:)` to send text, rich
embeds, or both. For example, send an embed without text:

```swift
let embed = try DiscordOutboundEmbed(title: "Build complete")
let message = try await rest.createChannelMessage(.init(embeds: [embed]), in: channelID)
```

Use `editMessage(_:in:with:)` to update text or retain existing attachments.
Use `editChannelMessage(_:in:with:embeds:)` to also replace the entire embed
list with `.value([embed])` or remove all embeds with `.value([])`.
`.omitted` leaves the list unchanged; `.null` sends JSON null. Discord still
requires a valid resulting message, so removing all embeds from an embed-only
message can require adding text in the same edit. Creating and editing
messages suppress mention parsing by default.

Before sending a channel message or interaction response, Silicord limits
message text to 2,000 Unicode scalars and validates up to 10 embeds with a
combined limit of 6,000 Unicode scalars. The embed text count excludes leading and trailing
whitespace in each text field without changing the encoded text. Use
`DiscordOutboundEmbed.validate(_:)` to check the array in a custom payload.
Local validation does not predict Discord's encoded request-size limit.
If Discord returns HTTP 413 (code 40005), reduce the encoded payload size.

Use `pinMessage`, `unpinMessage`, and `bulkDeleteMessages` for channel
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

For other Discord v10 operations, including uploads, components, and flags,
build a `DiscordRoute` from fixed literals and parameters and mark
top-level channel, guild, and webhook IDs as `.majorParameter`. Use `send` for
raw or empty responses and `decode` for JSON. Non-successful HTTP responses
throw `DiscordAPIError`.

### Guilds

Use `rest.guild(guildID, withCounts: true)` for a full guild snapshot and
`rest.currentUserGuilds(after: lastGuildID, limit: 200)` for a page of guilds
the bot belongs to. Omit the bound on the first request. List entries are
partial and include the bot's guild permissions, not channel permissions.
The list also accepts `before`, optional approximate counts, and a `shard`
partition for apps using Discord's large-bot sharding.

Use `guildPreview` for a preview, including of discoverable guilds the bot
hasn't joined. The REST client also reads widget settings, public widget JSON
and PNG, vanity invite usage, welcome screens, and onboarding configuration.

To change settings, pass a `DiscordGuildEdit` to `modifyGuild(_:with:auditLogReason:)`.
For example, set `edit.description = .null` to clear a description, or
`edit.description = .value("New description")` to replace it. An omitted
setting stays unchanged. Discord enforces permissions and feature requirements.
`leaveGuild` removes the authenticated bot from that guild.

### Guild members and roles

Use `rest.guildMember(userID, in: guildID)` for one member. The result has a
`DiscordUser`, assigned role IDs, and a profile with nickname, avatar, membership
timestamps, screening state, timeout, and flags. Partial Gateway and interaction
profiles leave unavailable data unset.

`guildMembers(in:after:limit:)` returns one page. Use the highest user ID in
that page as the next `after` cursor. Discord defaults to one entry, and the
limit can be 1...1000. Listing requires the privileged Guild Members intent
for the bot application, regardless of the Gateway connection's intents.
`searchGuildMembers(in:query:limit:)` matches username or nickname prefixes
and does not use a cursor. Use the bot's user ID with `guildMember` to fetch
its own membership; the separate current-user route requires OAuth2.

Pass a `DiscordGuildMemberEdit` to `modifyGuildMember` to change a nickname,
replace role assignments, change server mute or deafen, move or disconnect a
member in voice, set or clear a timeout, or change editable flags. For example,
`edit.communicationDisabledUntil = .null` removes a timeout; omitting the field
leaves it unchanged. Use `addGuildMemberRole` and `removeGuildMemberRole` for a
single assignment instead of replacing the list. A member edit returns the
updated member, or `nil` for HTTP 204. `removeGuildMember` kicks the member from
the guild.

`guildRoles` and `guildRole` return the same `DiscordRole` used in guild
snapshots, including available tags, modern color data, and exact permission
bits. Use `DiscordGuildRoleSettings` to create or modify a role and
`DiscordGuildRolePositionEdit` to reorder roles. `deleteGuildRole` permanently
deletes a role and removes its assignments.

Role reassignment, role deletion, kicks, and timeout changes affect real users.
All member and role writes support audit-log reasons. Discord checks effective
permissions, hierarchy, managed-role and feature restrictions, and target
eligibility. For example, Manage Roles does not authorize editing higher roles
or granting permissions the bot lacks, and guild owners and administrators
cannot be timed out. REST success does not wait for Gateway delivery. Role
events use the Guilds intent, and events about other members require the
privileged Guild Members intent. Cancellation or a failed response after
sending does not mean the mutation was rolled back.

### Channels

Use `rest.channel(channelID)` to fetch a channel by ID. Its `kind` and
`details` distinguish guild channels (including categories), threads, and
direct messages. `rest.guildChannels(guildID)` lists visible guild channels,
excluding threads. Unknown type codes, flag bits, and permission bits are
preserved.

Use `createGuildChannel`, `modifyChannel`, and `modifyGuildChannelPositions`
to manage guild channels. `modifyThreadChannel` edits an existing thread.
For example, `settings.parentID = .null` removes a category assignment;
`.omitted` leaves it unchanged. Use `setChannelPermissionOverwrite` to create
or replace a role or member overwrite and `deleteChannelPermissionOverwrite`
to remove it. These writes support an audit-log reason. Discord checks
permissions and channel eligibility.

`deleteChannel` permanently deletes a guild channel or thread, or closes a
direct message. Deleting a category detaches its children.

### Threads

Use `startThread(from:in:with:)` to start a thread from a guild text or
announcement message. Use `startThread(in:kind:with:)` for a standalone public
or private thread in a guild text channel, or an announcement thread in an
announcement channel. Private threads can specify whether non-moderators may
invite others. Both calls take `DiscordThreadCreate` and support audit reasons.

```swift
let post = try await rest.createForumPost(
    in: forumChannelID,
    with: .init(thread: .init(name: "Release notes"), content: "What's new"),
    parentType: .guildForum
)
print(post.channel.id, post.message.id)
```

`createForumPost` also works with media channels. It takes optional applied
tags and an audit reason. Discord checks permissions, channel eligibility, and
whether a tag is required. The initial message is plain text with mention
parsing disabled by default. The typed request does not include attachments,
multipart uploads, stickers, embeds, or components. It cannot create posts
that require an upload.

`activeGuildThreads` lists the guild's visible active threads. Use
`publicArchivedThreads`, `privateArchivedThreads`, or
`joinedPrivateArchivedThreads` for archive pages. Match the bot's memberships
to threads by `threadID`, not array position: a thread may have no membership.
If `hasMore` is true, use the last thread's `metadata?.archiveCursor` for the
public or private archive, or its channel ID for the joined private archive.
Keep the timestamp cursor rather than recreating it from a `Date`.

Use `joinThread` and `leaveThread` for the bot, and `addThreadMember` and
`removeThreadMember` for other users. Discord enforces thread visibility,
permissions, and private invitation rules. `threadMember` and
`threadMembers` accept `withMember: true` to include guild profiles. On v10,
the same option enables pagination for `threadMembers`; use the highest
returned user ID as `after`. Listing other members is gated by the
application's privileged Guild Members intent, independently of Gateway Identify.
See Discord's [thread endpoints](https://docs.discord.com/developers/resources/channel#start-thread-from-message).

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
cleared. Partial updates retain their existing raw fields: embeds, attachments,
and components use `DiscordGatewayObject` values, and flags use `UInt64`.

Reaction events preserve the numeric reaction type and burst metadata when
defined for the event. An emoji may have no ID (Unicode) or have a custom ID
but no available name. Guild emoji updates carry the guild's custom emoji list.

In v0.2.0, these events produce new `DiscordGatewayEvent.Payload` cases instead
of `.unknown`. Update exhaustive switches on that public enum or add a
`default` branch if unhandled dispatches can be ignored.

### Guild resource dispatches

| Dispatches | Gateway intent |
| --- | --- |
| `GUILD_CREATE`, `GUILD_UPDATE`, `GUILD_DELETE` | `.guilds` (`GUILDS`) |
| `CHANNEL_CREATE`, `CHANNEL_UPDATE`, `CHANNEL_DELETE` | `.guilds` |
| `THREAD_CREATE`, `THREAD_UPDATE`, `THREAD_DELETE` | `.guilds` |
| `GUILD_ROLE_CREATE`, `GUILD_ROLE_UPDATE`, `GUILD_ROLE_DELETE` | `.guilds` |
| `GUILD_MEMBER_ADD`, `GUILD_MEMBER_UPDATE`, `GUILD_MEMBER_REMOVE` | `.guildMembers` (`GUILD_MEMBERS`, privileged). The bot receives its own member updates without it. |

`.guildCreate` can deliver startup data, a guild becoming available again, or
a newly joined guild. The payload is either `.available` with the supplied
guild and resources or `.unavailable` with just its ID. A `.guildDelete` with
`.unavailable` is an outage, not a removal. `.removed` means the bot left or
was removed. `.guildUpdate` is Gateway data, not a complete REST snapshot.
For its nullable fields and those on `.guildMemberUpdate`,
`DiscordGatewayField` distinguishes omission from explicit null.

The members supplied in `.guildCreate` are not a complete roster. Discord
limits them based on intents and guild size. Without `GUILD_PRESENCES`, or
when the guild has over 75,000 members, Discord documents that only the bot
and members in voice channels are included. `.guildMemberAdd` can be sent for
an existing member, and `.guildMemberRemove` supplies a user but no former
member profile.

Channel changes and thread updates supply a `DiscordChannel`. Its optional
fields may be absent, including a channel's guild ID. `.threadCreate` also
exposes `newlyCreated` when supplied and can arrive when the bot joins an
existing thread. `.threadDelete` supplies only the thread, guild, and parent
IDs and the channel type.

`.threadListSync` includes active visible threads and the bot's memberships.
Omitted `channelIDs` means the whole guild was synced; an empty list does not.
`.threadMemberUpdate` describes the bot's own membership.
`.threadMembersUpdate` carries additions and removals, preserving omitted
and empty lists. With the Guilds intent, Discord delivers updates affecting
the bot in visible threads. To receive other users' membership changes, also
request the privileged Guild Members intent.

These [18 typed cases](CHANGELOG.md#v040) replace `.unknown` in v0.4.0.
Update exhaustive `DiscordGatewayEvent.Payload` switches or add a `default`.
If you matched these dispatch names under `.unknown`, move that logic to the
new cases and read their typed payloads. The public stream still keeps only the
newest 256 dispatches. If `droppedEvents(since:)` reports a gap, reconcile any derived
state against an authoritative source. Resume cannot recover local drops.
Silicord does not maintain a guild cache, hydrate events over REST, or request
members automatically. See Discord's [Gateway Events](https://docs.discord.com/developers/events/gateway-events)
and [Gateway intents](https://docs.discord.com/developers/events/gateway#list-of-intents).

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

### Execute interactions

Use `withInteractions` **instead of** `start()` or `withEvents` on a Gateway
connection that runs interaction handlers. It accepts typed low-level handlers
or a prepared command router.

```swift
try await client.withInteractions(DiscordInteractionHandlers(slash: { _, responder in
    _ = try await responder.reply("Hello!", visibility: .ephemeral)
}))
```

With the optional `observe:` closure, read other Gateway dispatches from
`session.events` and diagnostics from `session.diagnostics`, with one consumer
per stream. Either stream can be ignored without affecting execution.
Diagnostics contain reason codes, IDs, and Gateway sequence numbers, not
tokens, option values, raw payloads, or handler errors. The newest 128 are
retained when the observer falls behind.

### Route and deploy commands

Build a `DiscordCommandRouter` from command definitions and typed handlers.
Explicitly deploy, or prepare from registered IDs you already have:

```swift
let greet = DiscordApplicationCommandDefinition(
    .chatInput(description: .init("Say hello")), name: .init("greet")
)
let router = try DiscordCommandRouter(applicationID: applicationID, routes: [
    .slash(greet, handlers: [.init { _, _, responder in
        _ = try await responder.reply("Hello!", visibility: .ephemeral)
    }]),
])

// Deliberate deployment only. Use .global to register globally.
let deployed = try await router.deploy(using: client.rest, in: .guild(testGuildID))

// Run with that snapshot, or prepare from saved registrations or REST records.
let prepared = try router.prepare(registrations: deployed.registrations)
try await client.withInteractions(prepared)
```

Deploy upserts sequentially in one scope. It never deletes unrelated commands
or replaces a whole scope. On failure, `DiscordCommandDeploymentError.completed`
contains the previously confirmed bindings. Earlier writes are not rolled back,
and a failed HTTP operation may have changed Discord state. Use REST to reconcile
unconfirmed writes. Preparation can combine scopes or bind a subset of definitions.
Startup, READY, Resume, and reconnect never fetch or deploy commands.

The router checks application and registered command ID first, then command
kind, registration scope, name, and branch path. A global command can be invoked
in a guild. Localized names and the invocation guild do not select handlers.
Slash routes use paths such as `[]`, `["subcommand"]`, or `["group", "subcommand"]`.
Every invocable path needs a handler. Unknown, duplicate, unsupported, and
mistyped arguments and missing required arguments are rejected before business
logic runs. Autocomplete only runs the configured handler for a focused option.
Its arguments can be incomplete; final value constraints are checked only on
submission. Resolved resources can still be absent.

### Acknowledgment, load, and shutdown

Commands default to manual acknowledgment. Reply immediately, defer manually, or
set `.deferReply(visibility: .ephemeral)` or `.deferReply(visibility: .channel)`
on a route or low-level handler set. Automatic deferral requires a reserved
worker and must be confirmed before the handler starts. Complete a deferred
original with nonempty text or at least one embed before creating follow-ups.
Autocomplete accepts typed choices or an empty result and never defers. Edits
cannot change visibility, and mentions are suppressed by default.

Use `replyWithMessage(_:visibility:)` for an immediate reply with text, embeds,
or both. Use `createFollowUpMessage(_:visibility:)` for a separate message after
the original is complete. Both accept the same `DiscordMessageCreate` used by
channel messages. To complete a deferred response with an embed, edit the
original rather than sending a follow-up:

```swift
try await responder.deferReply(visibility: .ephemeral)
let summary = try DiscordOutboundEmbed(title: "Build complete")
_ = try await responder.editOriginalMessage(embeds: .value([summary]))
```

On original and follow-up edits, `.value([embed])` replaces the entire embed
list, `.value([])` clears it, and `.omitted` leaves it unchanged. Discord still
requires a valid resulting message. These JSON response APIs do not upload files.

Discord allows 3 seconds for the initial callback and 15 minutes for the token.
Silicord allows at most 2.25 seconds from monotonic frame receipt for the callback,
and 899.5 seconds for token use. Creation time can shorten both. Queueing,
rate-limit waits, and transport count against the callback budget. Neither a
replay nor an acknowledgment resets these deadlines. Once a callback may have
reached Discord, neither a handler nor a fallback can send another. An original
lookup cannot show which callback Discord accepted. Do not blindly repeat a
follow-up POST with an unknown outcome. See [Discord's interaction reference](https://docs.discord.com/developers/interactions/receiving-and-responding).

| Limit per run | Default |
| --- | ---: |
| Pending commands / autocomplete / rejection responses | 32 / 8 / 8 |
| Command / autocomplete / rejection workers | 4 / 2 / 1 |
| Concurrent webhook operations, separate from callbacks | 8 |
| Retained command response states | 1,024 |
| Short-lived response states, one per worker | 7 |
| Tracked application and interaction ID pairs | 4,096 |
| Replay tracking window | 30 seconds |
| Minimum callback budget remaining before a handler starts | 750 ms |

Tune the limits with `DiscordInteractionConfiguration`. Reserved callback
slots keep long-running webhook operations from occupying all local HTTP
capacity, but callbacks still obey rate limits. Small queues favor timely
responses over delivery. Larger queues can absorb bursts but cannot extend the
deadline. Retained command states may fill up before token expiry, even with few
active handlers.

Invalid, overloaded, or expired invocations do not execute business logic.
When time and bounded capacity permit, Silicord attempts an ephemeral error or
busy reply, or empty autocomplete choices. Otherwise it reports a missed
interaction. Malformed observations without a private receipt cannot be
answered. Handler failure is isolated; a known defer can be completed with a
generic error if the original is still loading. Delivery and acknowledgment are
not guaranteed.

Replay tracking survives a transient Gateway reconnect. It uses application and
interaction ID, not Gateway sequence. Once the table is full, new identities
are rejected rather than evicting unexpired identities. A live response state
also prevents new execution for its identity. This is not an exactly-once
guarantee after expiry or process restart.

Cancellation, observer exit, or terminal Gateway shutdown closes admission,
discards queued credentials, revokes capabilities, and cancels and joins
workers. An external `shutdown()` stops the Gateway; await `withInteractions`
for the worker join. Handlers and observers must cooperate with cancellation
and should not leave detached work running. Shutdown latency is not bounded
for noncooperative code. Await the initial response before returning from a
handler. Acknowledged command responders can be used until token expiry or
scope shutdown. Ordinary REST remains usable.

### Run the slash command example

Set `DISCORD_BOT_TOKEN`, `DISCORD_APPLICATION_ID`, and `DISCORD_TEST_GUILD_ID`
in the process environment for the dedicated test bot and guild. Use Gateway
interactions, with no Interactions Endpoint URL set.

```sh
swift run silicord-slash-bot --deploy  # Upsert the two test guild commands.
swift run silicord-slash-bot --run     # Read registered IDs; no deployment.
```

Try `/silicord-fruit` for autocomplete and an immediate reply, and
`/silicord-later` for an ephemeral defer and an original-message edit.
Use Ctrl-C to shut down. The example does not load a credential file.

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
implemented. Interaction execution is Gateway-only and does not handle
component or modal responses. Typed REST operations and dispatches cover only the subset
described above. REST rate-limit coordination does not span processes.

## Verification

Run `swift test` from the repository root. The current tests run offline and require no credentials.
See [release verification](Docs/ReleaseVerification.md) for offline benchmarks,
stress workloads, sanitizer checks, and public API and DocC verification.
The [v0.5.0 qualification](Docs/ReleaseVerification.md#v050-qualification-missions-036-and-037)
records the added cost of decoding and buffering rich fields. The macOS 26.6
floor was verified at build time only; runtime checks used macOS 27.3.1.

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

To verify guild resources, also set `DISCORD_APPLICATION_ID` for the dedicated
bot in the ignored `.env`, then run:

```sh
swift run -c release silicord-gateway-smoke --live --guild-resources
```

This probe checks the configured bot, application, guild, and channel before
writing. It checks guild and member reads, then uses only temporary channels,
threads, a forum post, and a zero-permission role assigned only to the bot.
It verifies matching typed Gateway events and confirms deletion by ID. Allow
75 seconds for verification and another 30 seconds for cleanup. See
[release verification](Docs/ReleaseVerification.md#v040-qualification-mission-028)
for confirmed coverage and skipped checks.

## License

[MIT](LICENSE)
