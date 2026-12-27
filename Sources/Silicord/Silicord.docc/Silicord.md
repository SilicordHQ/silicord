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

### Sending and deleting messages

Call `client.rest.createMessage(_:in:allowedMentions:)` to send plain text.
All mentions are suppressed by default. Use `client.rest.deleteMessage(_:in:)`
to delete one message by its typed identifier and channel. Discord may reject
the operation if the bot lacks permission.

## Topics

### Clients and events

- ``DiscordClient``
- ``DiscordRESTClient``
- ``DiscordGatewayConnection``
- ``DiscordGatewayIntents``
- ``DiscordGatewayEvent``
