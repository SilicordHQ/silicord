# Changelog

## v0.5.0

- Use the same release-versioned `DiscordBot` User-Agent for bot REST and interaction HTTP requests.
- Read typed embeds, attachment metadata, and optional message flags on received messages from REST, Gateway `MESSAGE_CREATE`, and interaction responses. Unknown embed types and flag bits are preserved. Reading attachment metadata does not download files.
- Construct standalone `DiscordOutboundEmbed` values with per-field validation. Use `DiscordOutboundEmbed.validate(_:)` to check a complete outgoing array for custom payloads.
- Create channel messages with text, rich embeds, or both. Replace or clear embeds in channel message edits, with local validation and mention parsing disabled by default.
- Send rich interaction replies and follow-ups, complete deferred replies with embeds alone, and replace or clear embeds in original and follow-up edits. Edits preserve visibility.
- Existing text APIs and Gateway payload cases remain available; no v0.5.0 switch migration is needed. Received message equality now includes rich fields. The API comparison found no removed declarations. Binary compatibility is not guaranteed.
- Local validation counts Unicode scalars: up to 2,000 in message text and 6,000 across up to 10 embeds, excluding leading and trailing whitespace in each embed text field without changing the encoded text. Discord can separately reject the encoded request with HTTP 413 (code 40005), even when local text validation passes.
- Requires Apple Silicon, macOS 26.6 or later, and Swift 6.4 or later. macOS 26.6 was checked at build time only; tests ran on macOS 27.3.1. See [release verification](Docs/ReleaseVerification.md#v050-qualification-missions-036-and-037) for measured decoding and memory costs and scoped live results.

## v0.4.0

- Fetch and edit guild snapshots, list the bot's guilds with pagination and optional counts, and leave a guild.
- Read guild previews, widget settings and public widgets, vanity invite usage, welcome screens, and onboarding configuration.
- Preserve unknown guild feature identifiers and setting values, exact permission bitsets, and omitted versus null guild edits.
- Decode guild channels, categories, threads, and direct messages with typed details while retaining the existing channel lookup API.
- List visible guild channels; create, edit, reorder, and delete channels; and set or remove role and member permission overwrites with exact permission bitsets.
- Start threads from messages or without a source message, edit existing threads, and create forum or media posts with a plain-text initial message and safe mention defaults. Rich content and uploads are not part of typed post creation.
- List visible active threads and page through archived threads using exact timestamp or thread ID cursors. Join, leave, add, remove, fetch, and list thread memberships, including v10 pagination with guild member expansion.
- Fetch, page through, search, and edit guild members. Add or remove individual role assignments and kick members. Partial member profiles preserve omissions and unknown flag bits. Member edits distinguish HTTP 204 from a missing snapshot on HTTP 200.
- List, fetch, create, edit, reorder, and delete guild roles. Preserve role tags, modern colors, and exact permission bitsets, and distinguish omitted fields from explicit nulls in member and role writes.
- Add 18 typed `DiscordGatewayEvent.Payload` cases:
  - Guilds: `.guildCreate`, `.guildUpdate`, `.guildDelete`.
  - Channels: `.channelCreate`, `.channelUpdate`, `.channelDelete`.
  - Roles: `.guildRoleCreate`, `.guildRoleUpdate`, `.guildRoleDelete`.
  - Members: `.guildMemberAdd`, `.guildMemberUpdate`, `.guildMemberRemove`.
  - Threads: `.threadCreate`, `.threadUpdate`, `.threadDelete`, `.threadListSync`, `.threadMemberUpdate`, `.threadMembersUpdate`.
- Distinguish guild outages from removal and preserve partial resources and omitted collections without caching state or fetching members. Other users' thread membership changes require the privileged Guild Members intent.
- Update exhaustive payload switches to handle the new cases or add a default branch. Move handlers for these dispatch names out of `.unknown` and into the typed cases. The 256-event buffer and interaction admission are unchanged.
- Requires Apple Silicon, macOS 26.6 or later, and Swift 6.4 or later. Typed APIs cover a subset of Discord v10. Gateway sharding, compression, and voice are not supported.
- Typed resource decoding costs more than the previous unknown-event path, especially for large buffered snapshots and mixed resource/interaction traffic. See [release verification](Docs/ReleaseVerification.md#v040-qualification-mission-028) for measurements and scoped live coverage.

## v0.3.0

- Define slash, user, and message commands with typed options, subcommands, choices, autocomplete configuration, localization, and attachment filters.
- List, fetch, upsert, edit, delete, and explicitly overwrite global and guild application commands. Read guild command permissions using bot authentication.
- Decode slash commands, user and message context menus, and autocomplete with typed options, invocation context, and partial resolved resources.
- `INTERACTION_CREATE` now produces token-free `.interactionCreate` observations, including unsupported and malformed variants, instead of raw `.unknown` events. Update exhaustive payload switches or add a default branch.
- Admit interactions through a private, bounded Gateway handoff. Public events are token-free observations and do not drive execution.
- Reply immediately or defer with public or ephemeral visibility. Retrieve, edit, or delete original responses and create, retrieve, edit, or delete follow-ups. Autocomplete uses a choice-only responder. Interaction HTTP is isolated from bot REST.
- Use `DiscordClient.withInteractions` instead of `start()` or `withEvents` to run typed handlers or a prepared command router. Public event consumption is optional.
- Bound interaction queues, workers, callbacks, and response state. Enforce acknowledgment deadlines and reject late or overloaded work with best-effort responses and sanitized diagnostics. Suppress tracked replays across reconnects.
- Route by registered command ID and validate slash options, subcommands, and autocomplete. Bind existing IDs or explicitly upsert global or guild definitions without deleting unrelated commands.
- Add manual and visibility-specific automatic deferral policies, supervised shutdown, and a slash command example with separate deploy and run modes.
- Platform requirements are unchanged: Apple Silicon, macOS 26.6 or later, and Swift 6.4 or later.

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
