# Changelog

## Unreleased

- Initialize the Silicord Swift package for Apple Silicon Macs running macOS 26.6 or later.
- Establish offline Swift Testing, project policies, and MIT licensing.
- Add distinct Snowflake types for user, guild, channel, message, application, and role IDs, with decimal string coding and creation timestamps.
- Add an authenticated Discord v10 REST client with typed routes, JSON bodies and responses, structured API errors, and coordinated rate limits.
- Add typed user, channel, and message operations, safe defaults for message mentions, and an opt-in read-only REST smoke test.
- Add an unsharded Discord Gateway v10 connection with authenticated discovery, heartbeat and session recovery, explicit shutdown, and bounded dispatch metadata streaming.
- Add typed Gateway intents and READY, RESUMED, and MESSAGE_CREATE events. Preserve unknown dispatch names with bounded JSON decoding, and expose local buffer loss and session transitions.
- Add an opt-in read-only Gateway smoke test for authenticated READY and heartbeat acknowledgments.
