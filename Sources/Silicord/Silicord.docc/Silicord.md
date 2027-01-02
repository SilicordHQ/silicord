# ``Silicord``

Build Discord bots on Apple Silicon using a shared REST client and a Gateway connection.

## Overview

Use ``DiscordClient`` to compose REST and Gateway operations. It does not start
network activity on initialization. When sharing a bot token across operations,
reuse the same ``DiscordRESTClient`` so rate-limit state is shared.

Use `withEvents` to consume dispatches in the calling task and automatically
shut down the Gateway on exit. With explicit `start()`, await `shutdown()` even
if reading the stream fails or is cancelled. Starting does not wait for READY.
The REST client remains usable after shutdown.

### Recovering consumer state

The event stream keeps the newest 256 dispatches in receive order. Compare
``DiscordGatewayEvent/sessionIndex`` with the previous event's index to detect
a fresh session. Use ``DiscordGatewayEvent/droppedEvents(since:)`` to detect
local buffer loss, even before the first consumed event. Resume does not
recover those drops. A malformed typed payload still occupies its original
place in the stream. Rebuild any state that depended on missing data.

### Message and reaction dispatches

Switch on ``DiscordGatewayEvent/payload`` to handle message creation, update,
single and bulk deletion, reaction addition and removal, pin changes, and
guild emoji list changes. Use the guild or direct message and reaction intents
as appropriate, `.guilds` for guild channel pin updates, and
`.guildExpressions` for guild emoji updates. Direct-message pin updates use
`.directMessages`.

A ``DiscordGatewayMessageUpdate`` is partial. Apart from the message and channel
IDs, a field can be missing. The nullable edit timestamp and referenced message
use ``DiscordGatewayField``: `.omitted` means no data was sent, `.null` means
Discord sent JSON null, and `.value` contains the supplied value. Other fields
use nil for omission. Empty content, empty collections, and false are supplied
values. Content and its related resources may be empty because of Discord's
message content restrictions. Do not treat a partial event as a full snapshot.
Partial updates expose embeds, attachments, and components through
``DiscordGatewayObject`` and keep flags as raw `UInt64` values.

``DiscordGatewayChannelPinsUpdate/lastPinTimestamp`` also distinguishes
omission from null. Reaction add and remove expose `burst` and the original
numeric `type`, even when `reactionType` does not recognize it. Burst colors
are optional on additions. ``DiscordGatewayReactionEmoji`` represents Unicode
emoji and custom emoji whose names are unavailable, neither of which is a
full guild emoji resource.

The v0.2.0 cases replace `.unknown` for these dispatch names. If you exhaustively
switch on ``DiscordGatewayEvent/Payload-swift.enum``, add cases for the new
dispatches or a `default` if you can ignore events you do not handle.

### Guild resource dispatches

Use ``DiscordGatewayIntents/guilds`` (`GUILDS`) for:

- `GUILD_CREATE`, `GUILD_UPDATE`, and `GUILD_DELETE`.
- `CHANNEL_CREATE`, `CHANNEL_UPDATE`, and `CHANNEL_DELETE`.
- `THREAD_CREATE`, `THREAD_UPDATE`, and `THREAD_DELETE`.
- `GUILD_ROLE_CREATE`, `GUILD_ROLE_UPDATE`, and `GUILD_ROLE_DELETE`.

`GUILD_MEMBER_ADD`, `GUILD_MEMBER_UPDATE`, and `GUILD_MEMBER_REMOVE` use the
privileged ``DiscordGatewayIntents/guildMembers`` (`GUILD_MEMBERS`) intent.
Discord sends the bot's own member updates even without that intent.

A ``DiscordGatewayGuildCreate`` can deliver a startup guild, a guild
recovering from an outage, or a newly joined guild. The unavailable form
supplies only the guild ID. ``DiscordGatewayGuildDelete`` distinguishes an
outage from leaving or being removed from a guild. Do not evict a guild on
the assumption that every delete means the bot left.

``DiscordGatewayGuild`` is used by the available create and by updates. It
does not require REST-only fields. Nullable settings distinguish omission,
null, and supplied values; absent values are not changes. Create also exposes
the supplied channels, active visible threads, partial member profiles, and
total member count. The supplied profiles are not a roster. Discord limits
the list based on guild size and intents; without `GUILD_PRESENCES` or for
guilds over 75,000 members, the documented list is limited to the bot and
members in voice channels.

Channel create, update, and delete and thread updates reuse ``DiscordChannel``
because Discord sends channel objects. Missing and null channel properties both
decode as nil, so the object is not a merge patch. Channel and thread updates
are not sent solely for changes to `last_message_id`. ``DiscordGatewayThreadCreate``
adds the optional creation flag, and the channel can include the bot's
membership if it was added to a private thread. ``DiscordGatewayThreadDelete``
is a separate four-field payload rather than a channel object.

``DiscordGatewayThreadListSync`` reports active threads the bot can see.
Missing `channelIDs` means a guild-wide sync. A supplied list can include
parents with no active threads. Match the bot's memberships to the threads
by ID rather than array position.
``DiscordGatewayThreadMemberUpdate`` describes the bot's own membership.
``DiscordGatewayThreadMembersUpdate`` contains an approximate member count
and separate addition and removal lists; nil is distinct from an empty list.
Added members can include partial guild profiles and a nullable presence
object. These dispatches use the Guilds intent and are limited by thread
visibility. Updates about other users joining or leaving require the privileged
Guild Members intent. With Guilds alone, membership changes are delivered when
the bot is added or removed.

``DiscordGatewayGuildRole`` wraps the shared role object for create and update.
Role delete supplies only the guild and role IDs. Member add carries the
guild ID and a ``DiscordGuildMember``, and can be sent for an existing member.
``DiscordGatewayGuildMemberUpdate`` preserves omitted and null profile fields;
it can also be sent when the embedded user changes.
``DiscordGatewayGuildMemberRemove`` supplies the user, not their former member
profile or the reason for removal.

These dispatches no longer arrive as `.unknown` in v0.4.0. Update exhaustive
payload switches or add a `default`. Malformed bodies still occupy their
original position in the stream. After dropped events, reconcile derived
state instead of treating the remaining stream as authoritative. Silicord
does not cache guild state, hydrate payloads over REST, or request members
automatically. See Discord's [Gateway Events](https://docs.discord.com/developers/events/gateway-events)
and [Gateway intents](https://docs.discord.com/developers/events/gateway#list-of-intents).

### Working with messages

Starting in v0.5.0, a received ``DiscordMessage`` includes ``DiscordEmbed`` values,
``DiscordAttachment`` metadata, and optional ``DiscordMessageFlags``.
REST, Gateway `MESSAGE_CREATE`, and interaction responses share this model.
Unknown embed types and flag bits are preserved. Discord can withhold content,
including embeds and attachments. Reading metadata does not fetch the file.
Signed attachment URLs are available through explicit properties and omitted
from model diagnostics.

Use `createMessage(_:in:allowedMentions:)` to send plain text. For a message
with rich embeds, pass a ``DiscordMessageCreate`` to `createChannelMessage(_:in:)`.
Omit the text for an embed-only message. Use `editMessage(_:in:with:)` to edit
text or retain existing attachments. Use `editChannelMessage(_:in:with:embeds:)`
to also edit the message's embeds. Creating and editing messages suppress
mention parsing by default.

For `embeds` and the fields in ``DiscordMessageEdit``, `.omitted` skips the
key, `.null` sends JSON null, and `.value` sends the supplied value. An embed
array replaces the entire list; `.value([])` removes all embeds. Discord
validates the resulting message, so removing its only content can fail.
The typed message APIs do not upload files or construct components.

``DiscordOutboundEmbed`` initialization checks the individual field limits.
Typed channel and interaction message creation and editing check the shared
[Discord limits](https://docs.discord.com/developers/resources/message#embed-limits)
of 10 embeds and 6,000 combined embed text characters. Silicord counts Unicode
scalars for both the 2,000-scalar message text limit and the embed text limits.
For embed text only, Silicord excludes leading and trailing whitespace
in each field from the count but encodes the original text. If you build
your own payload, use `DiscordOutboundEmbed.validate(_:)` to check the complete
embed array. Passing these checks does not guarantee Discord accepts the
encoded request; HTTP 413 (code 40005) is a separate request-size rejection.

`messages(in:cursor:limit:)` returns one page of newest-first messages. Pass
the last message ID as `.before` to continue toward older messages.
`pinnedMessages(in:before:limit:)` returns a ``DiscordPinnedMessagePage``.
Use its ``DiscordPinnedMessagePage/nextCursor`` to continue. The cursor
preserves Discord's pin timestamp exactly, without reconstructing it from a
Foundation date or from the message's creation time.

`deleteMessage(_:in:)` deletes one message by ID. `bulkDeleteMessages` requires
2 to 100 distinct message IDs from a guild channel. The local age check uses
the Snowflake creation time and the local clock; Discord applies its own
two-week cutoff. Bulk deletion, pinning, and unpinning accept an optional
audit-log reason. Discord determines permissions and channel eligibility.
All typed operations use the same REST rate limiter.

### Reactions and custom emojis

Pass a ``DiscordReactionEmoji`` with raw Unicode, such as `.unicode("❤️")`, or
a custom emoji name and ``EmojiID``. Do not pass percent escapes or Discord
message markup. ``DiscordCustomEmoji/reactionEmoji`` supplies the name and ID
from a guild or application emoji. Use `createReaction` and `deleteOwnReaction`
for the bot's reactions, `deleteUserReaction` for a specific user, and
`deleteAllReactions` to clear a message or a single emoji. Discord enforces
permissions for each operation.

Use ``DiscordRESTClient/reactionUsers(for:on:in:type:after:limit:)`` for a page
of users. To continue, pass the last user's ID as `after` and keep the same
emoji and reaction type. Discord defaults to 25 users who reacted normally.

Use the guild and application emoji APIs to manage custom emojis. Upload an
already-encoded 128×128 image as ``DiscordEmojiImage``. Silicord enforces the
256 KiB raw file limit and builds a typed data URI. It does not decode or
resize images. Guild emoji creation takes a role allowlist, and modification
can omit roles, send null, or replace the list, including with an empty list.
Application emoji updates accept only a name. Guild emoji operations share
one in-flight slot and cooldown per guild because Discord's quota headers for
these routes may be inaccurate.

### Working with guilds

Use ``DiscordRESTClient/guild(_:withCounts:)`` for a full REST snapshot. A
page from ``DiscordRESTClient/currentUserGuilds(before:after:limit:shard:withCounts:)``
contains only ``DiscordPartialGuild`` entries, with base permissions relative
to the bot and no channel overwrites. Request approximate counts as needed.
For bots using large-bot sharding, page through each REST shard partition.

``DiscordRESTClient/guildPreview(_:)`` also works outside the bot's guilds
when the target is discoverable. Metadata reads cover widget settings, widget
JSON and PNG, vanity invite usage, welcome screens, and onboarding. Widget
members are anonymized and their IDs cannot be used as user Snowflakes.

Pass a ``DiscordGuildEdit`` to ``DiscordRESTClient/modifyGuild(_:with:auditLogReason:)``.
Leave settings omitted to avoid sending them, use `.null` for explicit null,
or `.value` to replace a nullable setting. Discord checks permissions and
feature requirements. Use ``DiscordRESTClient/leaveGuild(_:)`` to remove the bot.
These requests use the same authentication and rate limiter as other REST calls.

### Managing guild members and roles

Use ``DiscordRESTClient/guildMember(_:in:)`` to fetch a ``DiscordGuildMember``.
The result has a user and assigned role IDs. Its profile, also used for partial
Gateway and interaction payloads, keeps missing data unset instead of substituting
empty lists, false, or zero. A guest may have no join timestamp. Read known flags
through ``DiscordGuildMemberFlags`` without losing unfamiliar bits.

``DiscordRESTClient/guildMembers(in:after:limit:)`` lists one page. To continue,
set `after` to the highest user ID from the last page. The application must have
access to the privileged `GUILD_MEMBERS` intent, even for REST-only clients.
``DiscordRESTClient/searchGuildMembers(in:query:limit:)`` matches username or
nickname prefixes without a cursor. Both limits are 1...1000, defaulting to 1
on Discord. To get the bot's member, pass its user ID to the ordinary member
endpoint. Get Current User Guild Member requires the `guilds.members.read`
OAuth2 scope and is not exposed by this bot client.

Pass a ``DiscordGuildMemberEdit`` to
``DiscordRESTClient/modifyGuildMember(_:in:with:auditLogReason:)``.
`.omitted` sends no key. Use `.null` to clear a nickname, disconnect a member
from voice, or end a timeout, and `.value([])` to clear assignable roles. Prefer
``DiscordRESTClient/addGuildMemberRole(_:to:in:auditLogReason:)`` or
``DiscordRESTClient/removeGuildMemberRole(_:from:in:auditLogReason:)`` when
changing only one assignment. A member edit returns the updated member on
HTTP 200 or `nil` on HTTP 204. A missing body on HTTP 200 is an error.
``DiscordRESTClient/removeGuildMember(_:from:auditLogReason:)`` kicks the member.

Both ``DiscordRESTClient/guildRoles(_:)`` and ``DiscordRESTClient/guildRole(_:in:)``
return the same ``DiscordRole`` type used in a guild snapshot. Role tags use null
markers for Booster, purchasable, and linked roles; absence means the tag is not
set. Use ``DiscordGuildRoleSettings`` for creation or editing, with
``DiscordGuildRoleColors`` for modern color settings. Role icons and enhanced
colors depend on guild features. Reordering with
``DiscordRESTClient/modifyGuildRolePositions(in:with:auditLogReason:)``
returns the guild's roles. ``DiscordRESTClient/deleteGuildRole(_:in:auditLogReason:)``
permanently deletes a role and removes its assignments.

Discord is authoritative for permissions and role hierarchy. Manage Roles only
allows assigning, changing, or sorting roles below the bot's highest role, and
the bot cannot grant permissions it lacks. Managed roles may be restricted.
Kicking and changing another member's nickname also depend on the target's
highest role. Voice changes require the relevant voice permissions and state;
moving requires both Move Members and permission to connect to the destination.
Timeouts require Moderate Members and cannot target owners or administrators.
Editing member flags requires Manage Guild, Manage Roles, or all three of
Moderate Members, Kick Members, and Ban Members. Silicord does not resolve these
conditions from cached state or fetch them as a preflight.

Member and role writes support audit-log reasons and share the REST limiter.
Kicks, reassignment, role deletion, and timeouts have real consequences. REST
success does not wait for Gateway events. Role events use `GUILDS`, and member
updates and removals for other users use the privileged `GUILD_MEMBERS` intent.
Cancellation or a failure after sending does not imply rollback; read the
resource to reconcile uncertain state. See Discord's
[Guild Resource](https://docs.discord.com/developers/resources/guild),
[Permissions](https://docs.discord.com/developers/topics/permissions), and
[Gateway intents](https://docs.discord.com/developers/events/gateway#list-of-intents).

### Managing channels

Use ``DiscordRESTClient/channel(_:)`` to fetch a ``DiscordChannel``. The original
numeric `type` remains available. Use `kind` for typed comparisons and switch on
`details` to read guild, thread, or direct-message metadata. Guild details cover
categories, voice and stage settings, and forum and media tags and configuration.
Missing data is not filled with defaults. A forum's last activity can point to
a thread rather than a message.

``DiscordRESTClient/guildChannels(_:)`` only returns guild channels visible to
the bot and does not include threads. To create a channel, use
``DiscordGuildChannelCreate``. To change one, use ``DiscordGuildChannelEdit``
with ``DiscordRESTClient/modifyChannel(_:with:currentType:auditLogReason:)``.
For nullable settings, `.omitted` sends no key, `.null` sends JSON null, and
`.value` sends a replacement. Pass the channel's current kind for additional
range checks without another network request. Use ``DiscordThreadEdit`` to
edit an existing thread.

Channel creation, edits, and reordering require Manage Channels in the applicable
scope. Bulk reordering can include at most one parent change per call. Moving a
channel requires access to it and permissions at the destination; syncing
overwrites also requires Manage Roles. To edit an individual overwrite, pass a
``DiscordChannelOverwriteEdit`` to
``DiscordRESTClient/setChannelPermissionOverwrite(_:in:auditLogReason:)``.
This is a replacement: omitted or null allow and deny bitsets default to zero
on Discord. Setting or deleting an overwrite requires Manage Roles. A thread
inherits its parent channel's overwrites.

``DiscordRESTClient/deleteChannel(_:auditLogReason:)`` permanently deletes a
guild channel or thread, or closes a direct message. Deleting a category
detaches its children. An error after a request was sent does not prove that
Discord left the resource unchanged. All channel writes here support audit-log
reasons and use the shared REST limiter. Discord determines effective
permissions and feature eligibility.

See Discord's [Channel Resource](https://docs.discord.com/developers/resources/channel)
and [guild channel operations](https://docs.discord.com/developers/resources/guild#get-guild-channels).
Group-DM management is not part of the bot client.

### Managing threads

Use ``DiscordThreadCreate`` with `startThread(from:in:with:parentType:auditLogReason:)`
to start a public or announcement thread from a message. Discord reuses the
message ID as the thread ID. Without a source message, use
`startThread(in:kind:with:parentType:auditLogReason:)`. The
``DiscordStandaloneThreadKind`` selects public or private threads in a guild
text channel, or announcement threads in an announcement channel. Only private
threads can set `invitable`. Discord checks Create Public Threads or Create
Private Threads as appropriate. When you already know the parent channel kind,
pass it for local validation without another request.

Use ``DiscordForumPostCreate`` with `createForumPost` for forum and media
channels. Pass up to five tags; Discord checks if the tags are usable or
required. The result is a ``DiscordForumPost`` containing the thread channel
and the first message. This operation requires Send Messages on the parent,
not Create Public Threads. The JSON request only supports plain text, with
mention parsing disabled unless opted in. It does not send attachments,
multipart uploads, stickers, explicit embeds, or components, so it cannot
create posts that require an upload. All three creation operations support
audit reasons. An error or cancellation after sending does not prove
Discord did not create the thread.

`activeGuildThreads` returns a non-paginated ``DiscordActiveThreadList``
of the visible active threads. The three archive endpoints return a
``DiscordArchivedThreadPage``, with a `hasMore` flag and optional page
limits of 2...100. For public and private archives, take the last thread's
``DiscordThreadMetadata/archiveCursor`` as the next `before` value when
`hasMore` is true. ``DiscordThreadArchiveCursor`` retains the original
timestamp text, including fractional precision and offset. Joined private
archives are sorted by thread ID instead; continue with the last channel ID.
All three archive endpoints require Read Message History. Listing private
archives beyond the bot's joined threads also requires Manage Threads. Match
the bot's membership entries to threads by `threadID`, not array position.
The arrays are independent and a thread may have no membership entry.

`joinThread` and `leaveThread` change the bot's own membership.
`addThreadMember` requires the ability to send messages in the thread and
respects its invitation rules. `removeThreadMember` requires Manage Threads
or that the bot created the private thread. Use an active thread for these
writes. Only creation, not membership changes, accepts audit reasons.

`threadMember` fetches one membership by user ID; Discord returns a 404 if
the user is not a member. `threadMembers` returns a list. Both can request a
guild profile on each ``DiscordThreadMember`` using `withMember: true`.
In v10, listing is paginated only with that option enabled; use a limit of
1...100 (default 100) and pass the highest user ID from the previous page
as `after`. Discord gates member listing by the application's privileged
Guild Members intent, regardless of Gateway Identify. Neither REST listings
nor Gateway dispatches mutate a Silicord cache or trigger member hydration.

See Discord's [thread permissions and visibility](https://docs.discord.com/developers/topics/threads#permissions)
and [v10 HTTP API specification](https://github.com/discord/discord-api-spec/blob/main/specs/openapi.json).

### Managing application commands

Call ``DiscordRESTClient/applicationCommands(for:)`` with the application's ID,
not the bot user's ID. Use ``DiscordApplicationCommandScope`` to select global
or guild registration. Guild commands are available immediately in their guild;
Discord refreshes global commands as they propagate.

A ``DiscordApplicationCommandDefinition`` describes a slash, user, or message
command. A slash command has either a list of arguments or a list of subcommands
and groups. Only string, integer, and number arguments can have choices or
autocomplete.
Use ``DiscordApplicationCommandPatch`` to edit an existing command by ID. Omitted
fields stay unchanged, null clears nullable fields, and supplied arrays and
dictionaries replace the existing values. Only global writes send installation
types or invocation contexts. Use ``DiscordPermissionBits`` to preserve decimal
permission values without narrowing them to a machine integer.

An ``DiscordApplicationCommand`` is a server record, not a writable definition.
It retains numeric command and option types even when their corresponding kinds
are unknown. List operations request full localization dictionaries by default.

``DiscordApplicationCommandREST/bulkOverwrite(in:with:)`` replaces the entire
selected scope, including command types not present in the replacement list.
An empty list deletes every command in that scope. Prefer upsert for individual
definitions and edit for ID-targeted changes. Renaming or deleting a command can
remove its permission overrides. Silicord can read guild overrides; editing them
requires an authorized user Bearer token and is outside the bot REST API here.
No requests to deploy or reconcile commands run on Gateway startup or Resume.

Writes check Discord's Unicode name rules, text lengths, localization keys and
collisions, option shape and order, and value bounds before sending. Text lengths
are measured in Unicode scalars. The aggregate size check counts the longest
translation per field and string choice values. Discord determines any contribution
of numeric choices to the character budget, eligibility under app installation
settings, remaining creation quota, and validity against fields left unchanged by a
patch. Attachment filters check filenames, not file contents.
See [Discord's command reference](https://docs.discord.com/developers/interactions/application-commands).

### Observing interactions

Switch on `.interactionCreate(let observation)` in
``DiscordGatewayEvent/payload`` to observe slash commands, user and message
context menus, and autocomplete. Use the interaction metadata for the
invocation guild, channel, and caller. Use the invoked command's registration
scope to distinguish globally and guild-registered commands. A global command
can be invoked in a guild. The caller may differ from the authorizing user
installation owner. A guild-install owner of `.botDM` is not a guild ID.

A ``DiscordInteractionOption`` retains its original type code. Known options
decode as nested branches, exact integers, doubles, booleans, strings, or
typed references. Unknown types are marked unsupported without interpreting
their values. Autocomplete reports the focused option and only the arguments
Discord supplied. Look up references in ``DiscordInteractionResolvedData``;
an omitted map or absent entry means Discord did not resolve that reference.
Partial resolved resources are not complete REST snapshots and decoding does
not request missing data over HTTP.

Replace any decoding of `INTERACTION_CREATE` as `.unknown` with the typed
observation, and add `.interactionCreate` or a `default` to exhaustive payload
switches. `.unsupported` and `.malformed` observations carry only safely decoded
identifiers and type codes. No interaction goes through the raw fallback.
Public observations have no response credentials or response methods.

### Executing and routing interactions

Call `DiscordClient.withInteractions` instead of `start()` or `withEvents`.
Pass ``DiscordInteractionHandlers`` for typed interactions or a
``DiscordPreparedCommandRouter`` to resolve registered IDs and validate
arguments. The optional observer receives a ``DiscordInteractionSession``
with the ordinary Gateway stream and sanitized diagnostics. Consume either
stream, both, or neither. The diagnostic stream retains the newest 128
reports and does not include tokens, handler errors, or raw payloads.

Define commands with ``DiscordApplicationCommandDefinition`` and connect each
to a ``DiscordCommandRoute``. Slash commands use one ``DiscordSlashCommandRoute``
per invocable path: the empty path, a subcommand, or a group and subcommand.
Use canonical names in paths and autocomplete keys. Slash handlers receive
validated ``DiscordCommandArguments``. Autocomplete receives the focused option
and partial arguments; required arguments can be absent and final choice,
length, and range checks apply only on submission. An unregistered focus
does not invoke a handler. Malformed observations that never produce a
private receipt cannot be answered.

```swift
let definition = DiscordApplicationCommandDefinition(
    .chatInput(description: .init("Say hello")), name: .init("hello")
)
let router = try DiscordCommandRouter(applicationID: applicationID, routes: [
    .slash(definition, handlers: [.init { _, _, responder in
        _ = try await responder.reply("Hello!", visibility: .ephemeral)
    }])
])
let prepared = try router.prepare(registrations: savedRegistrations)
try await client.withInteractions(prepared)
```

Prepare a ``DiscordCommandRouter`` using existing ``DiscordCommandRegistration``
values, or deploy it deliberately with `router.deploy(using: client.rest, in: scope)`.
Use `.global` or `.guild(guildID)`. Deployment sequentially upserts definitions
without deleting or bulk-overwriting commands. On failure,
`DiscordCommandDeploymentError.completed` contains previously confirmed bindings.
Earlier writes are not rolled back; reconcile any unconfirmed write using REST.
Preparation can bind a subset of commands or combine multiple scopes.
Startup, READY, Resume, and reconnect never fetch or deploy command definitions.

The router checks application ID, registered command ID, registration scope,
command kind, and canonical name and path. Invocation guild and translated
names do not select handlers.

### Admission, replay, and shutdown

The private ingress timestamps frames before decoding and never waits for
handlers or observers. Defaults are 32 pending commands, 8 autocomplete
requests, and 8 best-effort rejection responses. Four structured workers handle
commands, two handle autocomplete, and one attempts rejection responses.
Up to 8 webhook operations run apart from the 7 reserved callback slots.
Up to 1,024 command response states and 7 short-lived worker states may be
retained. Tune these limits with ``DiscordInteractionConfiguration``.
Larger queues can absorb bursts but cannot extend response deadlines.

A handler needs at least 750 ms of remaining callback budget by default.
Rejected invocations do not run business logic. When time and capacity permit,
Silicord attempts an ephemeral busy or error reply, or empty autocomplete
choices. Otherwise it reports a missed interaction. Load shedding prioritizes
timely starts over delivery. Delivery and acknowledgments are not guaranteed.

Deduplication keys on application and interaction IDs and survives reconnect.
By default the bounded table tracks 4,096 identities for 30 seconds. New
identities are rejected rather than evicting unexpired entries. A retained
response state also protects its identity from new dispatch. There is no
exactly-once guarantee after expiry or across a process restart.

Cancellation, observer exit, and terminal Gateway shutdown close admission,
discard queued credentials, cancel and join workers, and revoke responders.
A stalled observer or transient reconnect does not stop admitted work. Handler
errors do not terminate the scope. Call `client.shutdown()` to stop the Gateway
and await the interaction scope for the worker join. Handlers and the observer
must cooperate with cancellation. Noncooperative code can delay shutdown.
Ordinary REST remains usable.

### Responding to interactions

``DiscordCommandResponder`` can reply immediately or defer. For text, embeds,
or both, pass a ``DiscordMessageCreate`` to `replyWithMessage(_:visibility:)`
or `createFollowUpMessage(_:visibility:)`. Reply, defer, and follow-up creation can request
ephemeral visibility. Discord determines actual visibility; a
``DiscordInteractionResponseMessage`` exposes the returned flags. Edits use the
same omitted, null, and value states as other ``DiscordMessageEdit`` operations,
but do not change visibility. Use `editOriginalMessage(_:embeds:)` or
`editFollowUpMessage(_:with:embeds:)` to replace the embed list or clear it
with `.value([])`. By default, new or edited text
does not ping mentions.
Use the response's ``DiscordInteractionResponseMessage/message`` to read embeds,
attachments, and typed flags.

Complete a deferred original by editing it with nonempty text or at least one
embed. Until Discord confirms that edit, Silicord rejects follow-up creation.
An accepted edit completes the defer even if the response body cannot be decoded.
Use ``DiscordAutocompleteResponder`` to return typed choices or an empty result;
it does not expose any messaging or deferral methods. Neither responder is
publicly constructible. The public Gateway stream remains observational.

Choose manual acknowledgment (the default) or
`DiscordCommandAcknowledgment.deferReply(visibility:)`. Automatic deferral
requires a reserved worker and must be confirmed before the handler starts.
Autocomplete never defers. Await an initial response before returning from the
handler. An error fallback can complete a confirmed deferred original that is
still loading but cannot replace an ambiguous callback.

One initial callback is reserved before any HTTP admission or suspension.
Known HTTP success still acknowledges the interaction if cancellation or a
missing response body prevents reading the message. A proven pre-send failure
can release the reservation. Once a callback might have reached Discord, another
callback is unsafe. An original message lookup is allowed when the acknowledgment
outcome is unknown but does not establish which callback Discord accepted. A
possibly transmitted follow-up POST is not repeated. For a user-install-only
interaction, ambiguous and in-flight follow-ups occupy local slots without proving
Discord created those messages. Discord can report a limit earlier than the local
count suggests.

Silicord budgets at most 2.25 seconds from monotonic receipt for the initial
callback, including admission, retry waits, and network execution. Interaction
creation time can shorten this budget with a small allowance for wall-clock
skew. Discord allows 3 seconds for acknowledgment and 15 minutes for token
use. Silicord caps token use at 899.5 seconds and never restarts the clock at
acknowledgment. The separate webhook rate limiter uses opaque local token
identities and never attaches bot authorization. Terminal shutdown revokes
capabilities; a transient reconnect does not reset a response owner. Responders
and errors do not expose credentials, and Swift and Foundation do not guarantee
memory erasure.

See [Discord's interaction reference](https://docs.discord.com/developers/interactions/receiving-and-responding)
and [Discord's rate limit reference](https://docs.discord.com/developers/topics/rate-limits).

## Topics

### Clients and events

- ``DiscordClient``
- ``DiscordRESTClient``
- ``DiscordGatewayConnection``
- ``DiscordGatewayIntents``
- ``DiscordGatewayEvent``

### Message lifecycle dispatches

- ``DiscordGatewayMessageUpdate``
- ``DiscordGatewayField``
- ``DiscordGatewayObject``
- ``DiscordGatewayMessageDelete``
- ``DiscordGatewayMessageDeleteBulk``
- ``DiscordGatewayChannelPinsUpdate``

### Reaction and emoji dispatches

- ``DiscordGatewayMessageReactionAdd``
- ``DiscordGatewayMessageReactionRemove``
- ``DiscordGatewayMessageReactionRemoveAll``
- ``DiscordGatewayMessageReactionRemoveEmoji``
- ``DiscordGatewayGuildEmojisUpdate``
- ``DiscordGatewayReactionEmoji``
- ``DiscordGatewayReactionSummary``
- ``DiscordGatewayMember``

### Guild resource events

- ``DiscordGatewayGuildCreate``
- ``DiscordGatewayGuild``
- ``DiscordGatewayGuildDelete``
- ``DiscordGatewayThreadCreate``
- ``DiscordGatewayThreadDelete``
- ``DiscordGatewayGuildRole``
- ``DiscordGatewayGuildRoleDelete``
- ``DiscordGatewayGuildMemberAdd``
- ``DiscordGatewayGuildMemberUpdate``
- ``DiscordGatewayGuildMemberRemove``

### Message operations

- ``DiscordMessage``
- ``DiscordEmbed``
- ``DiscordOutboundEmbed``
- ``DiscordAttachment``
- ``DiscordMessageFlags``
- ``DiscordMessageCursor``
- ``DiscordMessageCreate``
- ``DiscordMessageEdit``
- ``DiscordMessageEditField``
- ``DiscordMessageRequestError``
- ``DiscordPinnedMessagePage``
- ``DiscordMessagePin``
- ``DiscordPinCursor``

### Reactions and emojis

- ``DiscordReactionEmoji``
- ``DiscordReactionType``
- ``DiscordCustomEmoji``
- ``DiscordEmojiImage``
- ``DiscordGuildEmojiRoles``
- ``DiscordEmojiRequestError``

### Guild resources and settings

- ``DiscordGuild``
- ``DiscordPartialGuild``
- ``DiscordGuildPreview``
- ``DiscordGuildIncidents``
- ``DiscordRole``
- ``DiscordSticker``
- ``DiscordGuildWidgetSettings``
- ``DiscordGuildWidget``
- ``DiscordGuildWidgetImageStyle``
- ``DiscordGuildVanityURL``
- ``DiscordGuildWelcomeScreen``
- ``DiscordGuildOnboarding``
- ``DiscordGuildEdit``
- ``DiscordGuildField``
- ``DiscordGuildImage``
- ``DiscordGuildFeature``
- ``DiscordGuildVerificationLevel``
- ``DiscordGuildNotificationLevel``
- ``DiscordGuildContentFilter``
- ``DiscordGuildSystemChannelFlags``
- ``DiscordGuildRequestError``

### Guild members and roles

- ``DiscordGuildMember``
- ``DiscordPartialGuildMember``
- ``DiscordGuildMemberFlags``
- ``DiscordGuildMemberEdit``
- ``DiscordGuildMemberRequestError``
- ``DiscordGuildRoleSettings``
- ``DiscordGuildRoleColors``
- ``DiscordGuildRolePositionEdit``
- ``DiscordGuildRoleRequestError``

### Channel resources and settings

- ``DiscordChannel``
- ``DiscordChannelType``
- ``DiscordChannelFlags``
- ``DiscordGuildChannel``
- ``DiscordChannelVoiceSettings``
- ``DiscordChannelForumSettings``
- ``DiscordForumTag``
- ``ForumTagID``
- ``DiscordDefaultReaction``
- ``DiscordThreadChannel``
- ``DiscordThreadMetadata``
- ``DiscordThreadMember``
- ``DiscordThreadCreate``
- ``DiscordStandaloneThreadKind``
- ``DiscordForumPostCreate``
- ``DiscordForumPost``
- ``DiscordActiveThreadList``
- ``DiscordArchivedThreadPage``
- ``DiscordThreadArchiveCursor``
- ``DiscordThreadRequestError``
- ``DiscordDirectMessageChannel``
- ``DiscordGuildChannelCreate``
- ``DiscordGuildChannelEdit``
- ``DiscordGuildChannelSettings``
- ``DiscordGuildChannelPositionEdit``
- ``DiscordForumTagEdit``
- ``DiscordThreadEdit``
- ``DiscordChannelPermissionOverwrite``
- ``DiscordChannelOverwriteTarget``
- ``DiscordChannelOverwriteEdit``
- ``DiscordChannelRequestError``

### Application commands

- ``ApplicationCommandID``
- ``DiscordApplicationCommandREST``
- ``DiscordApplicationCommandScope``
- ``DiscordApplicationCommandDefinition``
- ``DiscordCommandArgument``
- ``DiscordApplicationCommandPatch``
- ``DiscordApplicationCommand``
- ``DiscordApplicationCommandPermissions``
- ``DiscordApplicationCommandValidationError``

### Interaction execution and routing

- ``DiscordInteractionHandlers``
- ``DiscordInteractionConfiguration``
- ``DiscordInteractionSession``
- ``DiscordInteractionDiagnostic``
- ``DiscordCommandAcknowledgment``
- ``DiscordCommandRouter``
- ``DiscordPreparedCommandRouter``
- ``DiscordCommandRegistration``
- ``DiscordCommandRoute``
- ``DiscordSlashCommandRoute``
- ``DiscordCommandArguments``
- ``DiscordCommandDeploymentError``

### Interaction observations

- ``InteractionID``
- ``DiscordInteractionObservation``
- ``DiscordInteractionMetadata``
- ``DiscordInteractionInstallationOwners``
- ``DiscordInteractionSummary``
- ``DiscordInvokedCommand``
- ``DiscordSlashCommandInvocation``
- ``DiscordUserCommandInvocation``
- ``DiscordMessageCommandInvocation``
- ``DiscordAutocompleteInvocation``
- ``DiscordInteractionOption``
- ``DiscordInteractionResolvedData``

### Interaction responses

- ``DiscordCommandResponder``
- ``DiscordAutocompleteResponder``
- ``DiscordAutocompleteChoices``
- ``DiscordInteractionVisibility``
- ``DiscordInteractionResponseMessage``
- ``DiscordInteractionResponseError``
