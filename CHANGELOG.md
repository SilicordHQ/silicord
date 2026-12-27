# Changelog

## Unreleased

- Define slash, user, and message commands with typed options, subcommands, choices, autocomplete configuration, localization, and attachment filters.
- List, fetch, upsert, edit, delete, and explicitly overwrite global and guild application commands. Read guild command permissions using bot authentication.
- Decode slash commands, user and message context menus, and autocomplete with typed options, invocation context, and partial resolved resources.
- `INTERACTION_CREATE` now produces token-free `.interactionCreate` observations, including unsupported and malformed variants, instead of raw `.unknown` events. Update exhaustive payload switches or add a default branch.
- Add a bounded private interaction handoff before public event buffering. It rejects arrivals when full without delaying the Gateway.
- Add command and choice-only autocomplete responders, including original and follow-up message operations. Token-authenticated HTTP, bounded rate limiting, acknowledgment deadlines, and response ownership are isolated from bot REST.
- Run typed handlers or a prepared router with `DiscordClient.withInteractions`, independently of Gateway event consumption.
- Bound interaction queues, workers, callbacks, and response state. Reject late or overloaded work with best-effort responses and sanitized diagnostics. Suppress tracked replays across reconnects.
- Route by registered command ID and validate slash options, subcommands, and autocomplete. Bind existing IDs or explicitly upsert global or guild definitions without deleting unrelated commands.
- Add manual and visibility-specific automatic deferral policies, supervised shutdown, and a slash command example with separate deploy and run modes.

## v0.2.0

- List channel messages with typed before, after, and around cursors.
- Edit message text and retain existing attachments with distinct omitted, null, and value fields. Mention parsing is disabled by default.
- Bulk-delete recent messages, pin and unpin messages, and page through the current Discord channel pins endpoint.
- Add, remove, and list message reactions using Unicode or custom emojis, with typed pagination for normal and burst reacting users.
- List, fetch, upload, modify, and delete guild and application emojis. Preserve animation metadata and coordinate guild emoji cooldowns per guild.
- Add typed Gateway message updates, single and bulk deletions, reaction add and all three removal events, channel pin updates, and guild emoji updates. Partial message updates preserve omitted, null, and supplied fields according to the schema.
- Existing exhaustive switches on `DiscordGatewayEvent.Payload` need to handle the new cases or add a default branch. These dispatches no longer arrive as `.unknown`.

## v0.1.0

- Initialize the Silicord Swift package for Apple Silicon Macs running macOS 26.6 or later.
- Establish offline Swift Testing, project policies, and MIT licensing.
- Add distinct Snowflake types for user, guild, channel, message, application, and role IDs, with decimal string coding and creation timestamps.
- Add an authenticated Discord v10 REST client with typed routes, JSON bodies and responses, structured API errors, and coordinated rate limits.
- Add typed user, channel, and message operations, safe defaults for message mentions, and an opt-in read-only REST smoke test.
- Add an unsharded Discord Gateway v10 connection with authenticated discovery, heartbeat and session recovery, explicit shutdown, and bounded dispatch metadata streaming.
- Add typed Gateway intents and READY, RESUMED, and MESSAGE_CREATE events. Preserve unknown dispatch names with bounded JSON decoding, and expose local buffer loss and session transitions.
- Add an opt-in read-only Gateway smoke test for authenticated READY and heartbeat acknowledgments.
- Add `DiscordClient` for scoped or explicit Gateway lifecycle management with a shared REST client, typed message deletion, and a runnable ping bot.
- Add an opt-in live message round trip that verifies Gateway delivery and REST fetch, then cleans up only its test message.
- Keep late REST rate-limit replies on the right bucket and resume promptly when the Gateway requests a reconnect.
- Add offline release verification and performance workloads.
