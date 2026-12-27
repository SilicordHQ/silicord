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
Resources without dedicated models, such as embeds and components, expose
their fields through ``DiscordGatewayObject``.

``DiscordGatewayChannelPinsUpdate/lastPinTimestamp`` also distinguishes
omission from null. Reaction add and remove expose `burst` and the original
numeric `type`, even when `reactionType` does not recognize it. Burst colors
are optional on additions. ``DiscordGatewayReactionEmoji`` represents Unicode
emoji and custom emoji whose names are unavailable, neither of which is a
full guild emoji resource.

The v0.2.0 cases replace `.unknown` for these dispatch names. If you exhaustively
switch on ``DiscordGatewayEvent/Payload-swift.enum``, add cases for the new
dispatches or a `default` if you can ignore events you do not handle.

### Working with messages

Use `createMessage(_:in:allowedMentions:)` to send plain text and
`editMessage(_:in:with:)` to edit text or retain existing attachments. Both
suppress mention parsing by default. In a ``DiscordMessageEdit``, `.omitted`
skips a key, `.null` sends JSON null, and `.value` sends the value as supplied.
For example, `.value([])` for retained attachments removes all attachments.
Discord validates the resulting message, so clearing its text can fail if
nothing would remain. For uploads, embeds, components, or flags, use the
low-level route API with your own payload.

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

When configured internally, the Gateway samples a monotonic receipt time
before decoding and tries to admit supported interactions before publishing
their public observations. The handoff defaults to 32 pending receipts and
rejects new arrivals when full without waiting or replacing earlier admissions.
Public buffering, ordering, and Resume are independent of admission. Neither stream guarantees delivery
under overload. No consumer is configured by the public API, so the Gateway
discards private credentials without queueing them.

### Responding to interactions

``DiscordCommandResponder`` has immediate text replies, deferral, and original
and follow-up message operations. Reply, defer, and follow-up creation can request
ephemeral visibility. Discord determines actual visibility; a
``DiscordInteractionResponseMessage`` exposes the returned flags. Edits use the
same omitted, null, and value states as other ``DiscordMessageEdit`` operations,
but do not change visibility. By default, new or edited text does not ping mentions.

Complete a deferred original by editing it with nonempty text before sending a
follow-up. A follow-up requested while that edit is in progress is rejected.
Use ``DiscordAutocompleteResponder`` to return typed choices or an empty result;
it does not expose any messaging or deferral methods. Neither responder is
publicly constructible. Mission 019 will connect the production dispatcher and
router to these capabilities. The public Gateway stream remains observational.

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
skew. The webhook budget is also conservative and never restarts at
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

### Message operations

- ``DiscordMessageCursor``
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
