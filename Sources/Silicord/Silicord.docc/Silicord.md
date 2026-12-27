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
