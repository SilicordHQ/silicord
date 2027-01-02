# Release verification

Run from the repository root on Apple Silicon with the project toolchain. The offline checks do not load credentials, contact Discord, publish, or require a third-party package.

When preparing a release, add its `## vMAJOR.MINOR.PATCH` heading at the top of
the release entries in `CHANGELOG.md` and set `version` in
[`SilicordRelease.swift`](../Sources/Silicord/SilicordRelease.swift) to match,
without the `v` prefix. Update the README's SwiftPM pin to match.
REST and interaction requests share the resulting
`DiscordBot` User-Agent. Run `Scripts/verify-release.sh --identity-only` for a
quick check against the latest changelog release without building. The full
script runs this check first.

```sh
swift build -c debug -Xswiftc -warnings-as-errors
swift test -c debug -Xswiftc -warnings-as-errors
swift build -c release -Xswiftc -warnings-as-errors
swift test -c release -Xswiftc -warnings-as-errors
Scripts/verify-release.sh
```

The script checks a separate local SwiftPM consumer using only the public library product, the macOS 26.6 deployment floor, the Intel compile-time rejection, documentation generation with warnings as errors, exhaustive Gateway switch migration for guild resource and thread membership events, and offline startup guards for all four executables. The DocC archive and verification logs are under the run directory it prints.

Run the sanitizers separately. They use separate scratch directories and do not affect release measurements.

```sh
swift test --scratch-path .build/asan --sanitize address
swift test --scratch-path .build/tsan --sanitize thread
```

To run the workload under either sanitizer, repeat its command with `SILICORD_WORKLOAD=resources` and add `--skip-build --filter ReleaseWorkloads`.

## Historical v0.1.0 verification

The Mission 008 debug, release, ASan, and TSan suites each passed 93 offline
correctness tests (one opt-in workload test skipped). ASan and TSan also ran the
resource workload in separate processes without sanitizer findings. These runs
do not provide leak detection or cover system transport internals. Xcode scheme
enumeration reported local CoreDevice and CoreSimulator version mismatches;
the SwiftPM builds and standalone DocC conversion did not rely on those components.

### Measurements

After building the release tests, run the workloads one at a time without other builds or profilers. The benchmark suite is skipped unless explicitly selected.

```sh
(
    set -e
    for workload in snowflake rest-decode rest-scheduler gateway gateway-soak resources idle; do
        SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter ReleaseWorkloads
    done
)
```

Mission 008 sample, 2026-12-27: MacBook Air Mac16,13, Apple M4 (4 performance and 6 efficiency cores), 16 GB RAM, macOS 26.7.5 (25G450), Xcode 27.3 (27C47), Apple Swift 6.4.4. Five measured repetitions after one warm-up per workload. The table shows median run throughput with the min–max range, medians of the run p50 and p95 values, and maximum process peak RSS. There are no performance pass/fail targets.

| Workload | Operations/run | Operations/s (range) | p50 / p95 (µs) | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: |
| Snowflake decimal parse | 524,288 | 26.98M (26.31–27.12M) | 0.0368 / 0.0371 | 34.6 |
| Snowflake JSON encode | 524,288 | 2.60M (2.24–2.71M) | 0.382 / 0.393 | 34.6 |
| REST message decode (310 B) | 65,536 | 195.6k (193.7–200.4k) | 5.06 / 5.33 | 35.4 |
| REST limiter | 8,192 | 138.1k (135.6–139.2k) | 199 / 432 | 36.1 |
| Gateway burst to delivery | 16,384 | 79.4k (78.5–79.7k) | 808 / 1,533 | 45.8 |

- Snowflake uses 256 values including zero and `UInt64.max`; serialization reuses a `JSONEncoder`. Each sample is a batch time divided by 256, not a per-call latency percentile. Warm-up: 16,384 operations each.
- REST decode uses a fresh `JSONDecoder` on the same message, including a fractional timestamp, as the client does after receiving bytes. Latency is also a 256-operation batch average. Warm-up: 4,096 messages.
- The limiter exercises the production scheduler with 64 concurrent operations per wave, 16 channel keys, synthetic headers, and the default 50-start budget. It advances a manual clock once all 50 permitted starts finish and 14 are queued. Latency is real time from task submission to the limiter through completion. This measures scheduler overhead, not a Discord request rate or its actual cooldown latency. Warm-up: 512 operations.
- Gateway uses real connection, dispatch decoder, and stream code with a fixture socket. Each burst injects 128 ordered `MESSAGE_CREATE` frames. Latency is from burst start to delivery of each frame; no dispatches were dropped in the throughput workload. Warm-up: 1,024 events. Frame construction and initial handshake are excluded.
- Timing uses macOS `ContinuousClock`. Darwin `proc_pidinfo` and `getrusage` report whole-test-process RSS and lifetime peak RSS, including Swift Testing, Foundation, fixtures, and sample buffers. Snowflake parse and encode share a process. These are not incremental allocation or network measurements.

### Resource observations

One Gateway connection delivered 6,270,592 small unknown dispatches in order
over 30.0 seconds without drops, while answering six solicited heartbeats.
RSS at five-second checkpoints was 37.64–37.97 MiB, and shutdown left no
pending socket work or timers. This is a small-frame soak, not a throughput
result comparable to the typed message benchmark.

The release resource workload filled the default 256-entry REST queue, rejected one extra request, cancelled all 256 waiters, and admitted a replacement. Across 240 Gateway start/shutdown cycles it processed 246,000 dispatches and observed 184,560 expected local buffer drops. It verified the exact newest 256 per cycle, cancelled an event consumer, joined concurrent shutdown calls, and checked for pending socket continuations or timers and surviving connection/socket instances. Every 40th cycle used 60 KiB unknown bodies instead of small frames. Post-shutdown RSS at cycles 40 through 240 was 67.0, 67.8, 67.9, 68.0, 68.0, and 68.0 MiB. This is an observed plateau over this finite workload, not proof of absence of leaks.

Over three real-clock idle intervals of 10.05–10.22 s with one open fixture transport and no heartbeat due, total process CPU from `getrusage` was 0.54–0.63 ms per interval (0.0054–0.0062% of one core), at 36.22–36.28 MiB RSS. This measures the quiescent driver and Swift runtime, not URLSession, TLS, traffic, or work around heartbeat ticks. The stress and throughput runs also replace the native transports. Neither the macOS 26.6 runtime itself nor live Discord interoperability was exercised.

## v0.2.0 verification

Debug, release, ASan, and TSan each passed 128 offline correctness tests,
with the opt-in workload test skipped in those suite runs. Both normal
builds passed with warnings as errors. `Scripts/verify-release.sh` passed
independent SwiftPM consumption, the arm64 and macOS 26.6 deployment checks,
DocC generation with warnings as errors, and the three example startup
guards. The installed runtime was macOS 26.7.5; macOS 26.6 was checked as a
deployment target, not exercised as a runtime.

Use the same release and sanitizer commands above. Run the mixed-resource
workload under each sanitizer in its own process as well:

```sh
SILICORD_WORKLOAD=resources-mixed swift test --scratch-path .build/asan --sanitize address --skip-build --filter ReleaseWorkloads
SILICORD_WORKLOAD=resources-mixed swift test --scratch-path .build/tsan --sanitize thread --skip-build --filter ReleaseWorkloads
```

Both `resources` and `resources-mixed` passed separately under both sanitizers,
with no reported findings. The mixed run took 12.2 s under ASan and 83.3 s
under TSan. The former one-minute workload deadline stopped the initial TSan
run; the opt-in workload now has a three-minute deadline without reducing
its work. These runs do not establish leak freedom or cover native transports.

The write-enabled integration is separate from offline verification. Run
`swift run silicord-gateway-smoke --live --round-trip` only with the dedicated
test bot, guild, and text channel configured as described in the [README](../README.md#verification).

The independent SwiftPM consumer in `Scripts/verify-release.sh` compiles a
switch that adopts the new message lifecycle cases and uses `default` for
events it does not handle. A downstream switch covering only the v0.1.0 cases
without a default was also type-checked against v0.2.0 and rejected as
nonexhaustive. These dispatch names no longer arrive as `.unknown`.

### Dedicated live integration

The first run verified message creation, history, editing, and reactions, but
timed out waiting for a pin event. The integration and API guidance incorrectly
used the guild message intent for that event. Discord's
[Gateway intent table](https://docs.discord.com/developers/events/gateway#gateway-intents)
places guild pin updates under `.guilds`. Cleanup was confirmed on that run.

With the corrected intents, the integration matched the REST bot and
application to Gateway READY and confirmed the channel's guild in REST and
READY. It then verified:

- Message creation, fetch and before-cursor history, editing, and typed
  `MESSAGE_CREATE` and `MESSAGE_UPDATE`.
- Unicode normal reaction creation, reacting-user listing, removal, and typed
  `MESSAGE_REACTION_ADD` and `MESSAGE_REACTION_REMOVE`.
- Pinning, two one-item pages using the returned pin timestamp cursor,
  unpinning, and typed `CHANNEL_PINS_UPDATE`.
- Single and bulk deletion of this run's messages and typed
  `MESSAGE_DELETE` and `MESSAGE_DELETE_BULK`.
- List, create, fetch, rename and delete for both temporary emoji types, with
  typed `GUILD_EMOJIS_UPDATE` on guild create, rename and delete. The fixture
  was a generated 128×128 PNG.

No configured integration steps were skipped. Cleanup was confirmed with
no tracked resources outstanding. The test did not modify permissions or
existing resources, deliberately induce rate limits or network failures,
or exercise third-party users' reaction mutations. Live results cover one
guild text channel and one bot application, not all contexts.

### Benchmark method

To repeat the historical workload shapes and the new decoding and stress
workloads, build release tests, then run each workload in its own process with
no other builds, profilers, or live tests running:

```sh
swift test -c release -Xswiftc -warnings-as-errors
for workload in snowflake rest-decode rest-scheduler gateway gateway-soak resources idle gateway-update gateway-reactions resources-mixed; do
    SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter ReleaseWorkloads
done
```

To distinguish a version change from host variability, repeat the common
workloads on a separate checkout of v0.1.0 commit `742c87d` under the same
conditions. The current and historical release checks use the same Apple M4
host, macOS 26.7.5, Xcode 27.3, and Swift 6.4.4.

The new decoding workloads use the production Gateway JSON dispatch decoder
without the socket, heartbeat driver, or stream. Each measures five runs of
65,536 frames in 256-frame batches after a 4,096-frame warm-up. The update
workload alternates a text edit and a structured embed/component update. The
reaction workload rotates guild burst add, remove with an unavailable custom
name, remove-all, and remove-emoji dispatches. The reported p50 and p95 are
batch mean decode durations, not single-frame or end-to-end latencies. RSS is
for the whole test process.

The mixed resource workload keeps the original 240 lifecycle cycles and
burst sizes. Each burst mixes typed updates and reactions with unknown events;
every 40th cycle includes synthetic 60 KiB nested typed updates and retained
unknown frames. It checks typed dispatches, receive order, local loss,
session indices, cancellation, timer and socket teardown, and released
connection and socket instances. The large frames are stress fixtures, not
claims about Discord's usual payload sizes.

### Paired benchmark results

Mission 013 sample, 2026-12-27. The v0.1.0 control was rebuilt from
`742c87d` and measured next to v0.2.0 on the same host. The common workloads
use the historical operation counts and warm-ups above. The throughput
columns show median operations/s and min–max across five runs. Latencies are
medians of the run percentiles, and peak RSS is the largest observed.

| Workload | v0.1.0 control (range) | v0.2.0 (range) | v0.1.0 p50 / p95 (µs) | v0.2.0 p50 / p95 (µs) | Peak RSS control / v0.2.0 (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Snowflake decimal parse | 6.50M (6.11–6.63M) | 6.34M (5.79–6.72M) | 0.203 / 0.207 | 0.204 / 0.208 | 34.5 / 35.0 |
| Snowflake JSON encode | 592k (580–603k) | 599k (590–656k) | 2.09 / 2.28 | 2.04 / 2.20 | 34.5 / 35.0 |
| REST message decode | 38.45k (37.86–39.02k) | 37.54k (35.91–37.95k) | 25.96 / 34.92 | 27.16 / 34.95 | 35.2 / 35.7 |
| REST limiter | 33.40k (31.55–35.32k) | 31.63k (30.42–34.64k) | 745 / 2,193 | 828 / 2,221 | 36.1 / 36.3 |
| Gateway burst to delivery | 17.30k (15.98–17.34k) | 16.62k (16.49–16.75k) | 3,597 / 7,790 | 3,744 / 8,011 | 44.9 / 45.5 |

The paired medians range from 5.3% lower to 1.2% higher for v0.2.0;
all five measured ranges overlap. Both versions were substantially slower in
this paired sample than in the historical sample, even for the unchanged
Snowflake parsing and encoding code. An earlier Mission 013 run at `505ce68`
also measured 80.8k Gateway events/s, versus 16.6k in the paired v0.2.0 run.
Host variability is larger than the observed version differences. These
samples do not establish a performance regression or improvement.

The 30-second soak delivered 1,306,624 ordered dispatches in v0.2.0 versus
1,266,816 in the paired control, without drops and with six heartbeat
responses in each run. The v0.2.0 RSS checkpoints were 37.33–37.44 MiB
versus 36.59–36.77 MiB in the control. The much higher historical soak
count above is not representative of this sample.

The legacy resource workload processed 246,000 dispatches with exactly
184,560 expected local drops in each version. Post-shutdown RSS at cycle
240 was 67.06 MiB in v0.2.0 and 66.39 MiB in the paired control. The
historical v0.1.0 sample reached 68.0 MiB at the same checkpoint.

Across three v0.2.0 idle samples of 10.24–10.57 s, process CPU was
0.50–0.76 ms (0.0049–0.0071% of one core) and RSS was 36.78–36.83 MiB.
The paired control's one sample used 0.85 ms at 36.22 MiB. The historical
samples used 0.54–0.63 ms. These are measurements of the fixture transport
and idle driver, not of native WebSocket or TLS behavior.

### New typed workloads

| Decode workload | Envelope sizes (bytes) | Operations/s (range) | p50 / p95 (µs) | Median RSS / peak RSS (MiB) |
| --- | --- | ---: | ---: | ---: |
| Message update | 245, 360 | 6.14k (5.87–6.22k) | 163.07 / 182.64 | 35.91 / 36.13 |
| Reaction dispatches | 465, 176, 124, 160 | 36.12k (34.13–36.61k) | 27.71 / 36.26 | 35.77 / 36.06 |

There is no typed v0.1.0 equivalent. The update mix includes dynamically
decoded nested JSON resources; the reaction mix includes both richer
member context and short removal dispatches. Do not compare these decode
rates directly with the socket-to-delivery benchmark.

The release mixed resource run completed 246,000 dispatches in 18.3 s,
with 184,560 expected drops. Post-shutdown RSS stayed at 49.13–49.22 MiB
across the six checkpoints, with a 49.22 MiB peak. It retains a different
mix of typed objects and raw unknown envelopes from the legacy stress run;
the RSS difference does not measure a memory improvement.

## v0.3.0 verification

Mission 020 ran on an Apple M4 MacBook Air (Mac16,13, 16 GiB), macOS 26.7.5
(25G450), Xcode 27.3 (27C47), and Apple Swift 6.4.4. macOS 26.6 was verified
as the deployment floor, not as the running OS.

The review followed the private receipt from decoding and monotonic timestamping
through queue admission, application and interaction identity checks, command
validation, acknowledgment reservation, HTTP completion, expiry, and shutdown.
It checked that public observations and diagnostics do not carry response
credentials, interaction requests do not share bot REST authorization or
rate-limit state, and ambiguous callbacks are not retried by handlers or
fallbacks. The independent consumer builds typed interaction handlers, a
prepared router, and an exhaustive payload switch; removing the
`.interactionCreate` branch reproduces the expected compiler error.
This verifies the migration from raw `.unknown` decoding without contacting Discord.

### Live command and interaction verification

Run only against the dedicated test application, guild, and text channel.
Set `DISCORD_APPLICATION_ID` alongside the existing `DISCORD_BOT_TOKEN`,
`DISCORD_TEST_GUILD_ID`, and `DISCORD_TEST_CHANNEL_ID` in the ignored local
`.env`. Do not print or copy the file into a log. The bot must receive
interactions via Gateway, and an operator must already have access to the test
text channel through the official Discord client. Do not run another client for
the test bot concurrently.

```sh
swift run -c release silicord-gateway-smoke --live --interaction-management
swift run -c release silicord-gateway-smoke --live --interactions
# To repeat only autocomplete, the nested command, and the two context menus:
swift run -c release silicord-gateway-smoke --live --interactions --context-only
```

Management needs no operator input. It verifies the authenticated bot and
configured application, guild, and text channel before any write. It checks
that the generated names are absent before upsert, verifies returned IDs and
scopes, and edits only the description of its own slash command. It reads
permissions but never changes them. Each run uses new random names and does
not deploy globally, overwrite a scope, or modify existing permissions.

For interactive verification, wait until an operator is ready before beginning
provisioning. After matching Gateway READY to the verified REST scope, the
program prints the exact temporary names and actions. In the configured test
channel, submit `now`, `private`, and `manual` once each. For `tools auto`,
set `count` to `3`, select the test bot as `person`, paste `ap` into
`fruit`, and select **Apple** before submitting. Then use the printed user
command on the test bot and the message command on one of your own existing
messages. The program checks the typed invocations and resolved entities; the
existing message is not edited or deleted. It inspects HTTP response identity,
text and visibility, suppresses mentions, and removes its own responses. It
does not script a normal Discord account or synthesize live interactions.

Setup and management have a 45-second deadline, and the interactive session
has 150 seconds from Gateway start. A handler check has a separate 12-second
budget. Response cleanup has up to 20 seconds while responders are usable;
guild command cleanup has another 20 seconds independent of the original task.
Timeout or operator unavailability is not a pass. Let cleanup complete before
restarting, use only the new printed names, and reconcile reported unconfirmed
resources before another attempt. Never delete by prefix alone. An interrupt or terminal Gateway error can revoke responders before response
cleanup. Forced termination can also prevent command cleanup. The probe does not attempt to
recover unknown follow-up IDs by deleting unrelated messages.

Verified on 2026-12-28: the separate management run and both interactive runs
matched the dedicated scope and confirmed guild upsert, list, fetch, edit, and
delete. Guild permission listing succeeded; the per-command read returned
HTTP 404 / code 10066 because the temporary command had no permission override.
No permission write was attempted. The first interactive run verified
immediate and ephemeral replies, manual deferral, original retrieval/edit/delete,
and follow-up creation/retrieval/edit/delete. Its first nested check did not
pass; the temporary resources were cleaned up and the harness was rerun with
more precise input checks and prefix autocomplete suggestions. The second run
verified typed autocomplete, the grouped slash command with integer, user, and
string arguments, automatic ephemeral deferral, and both context menus with
resolved targets. No owned command, original response, or follow-up remained
unconfirmed in these runs. Ambiguous registration with no exact confirmed
match remains unconfirmed, even when a guild list is empty. Global deployment, induced failure, and induced rate limiting
were not attempted live; those paths remain fixture-tested.

See [Discord's application command reference](https://docs.discord.com/developers/interactions/application-commands)
and [interaction response reference](https://docs.discord.com/developers/interactions/receiving-and-responding).

### Offline and resource commands

Use the debug and release builds, both complete offline suites, and
`Scripts/verify-release.sh` above. Run sanitizer builds separately from
measurement and use a separate test process for each resource workload:

```sh
for pair in asan:address tsan:thread; do
    name=${pair%:*}
    kind=${pair#*:}
    swift test --build-system native --scratch-path ".build/v030-$name" --sanitize "$kind" -Xswiftc -warnings-as-errors
    for workload in resources resources-mixed; do
        SILICORD_WORKLOAD=$workload swift test --build-system native --scratch-path ".build/v030-$name" \
            --sanitize "$kind" --skip-build --filter ReleaseWorkloads
    done
    SILICORD_WORKLOAD=interaction-resources swift test --build-system native --scratch-path ".build/v030-$name" \
        --sanitize "$kind" --skip-build --filter InteractionWorkloads
done
```

The interaction resource workload fills the default 32 command, 8 autocomplete,
and 8 rejection queues with cooperative workers occupied, holds an overload
callback, and checks that an additional autocomplete is missed without blocking
the heartbeat. It then repeats six focused scenarios 24 times. These check
retained state and identity saturation and expiry, webhook and callback isolation,
command and autocomplete overload, replay after Resume, terminal and caller
cancellation, responder revocation, and empty fixture transport and timer state
after shutdown. This covers local bounds, not native socket or URLSession leaks.

### Paired performance methodology

Use a detached v0.2.0 worktree and the same local Swift toolchain for both packages.
Build beforehand. Run single processes sequentially, with the same fixture and
workload shape, and avoid running builds, sanitizers, or profilers alongside
measurements:

```sh
git worktree add --detach .build/v030-control be0d2a8
swift test --package-path .build/v030-control -c release -Xswiftc -warnings-as-errors
swift test -c release -Xswiftc -warnings-as-errors
for workload in snowflake rest-decode rest-scheduler gateway gateway-update gateway-reactions; do
    SILICORD_WORKLOAD=$workload swift test --package-path .build/v030-control -c release --skip-build --filter ReleaseWorkloads
    SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter ReleaseWorkloads
    SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter ReleaseWorkloads
    SILICORD_WORKLOAD=$workload swift test --package-path .build/v030-control -c release --skip-build --filter ReleaseWorkloads
done
for workload in gateway-soak resources resources-mixed idle; do
    SILICORD_WORKLOAD=$workload swift test --package-path .build/v030-control -c release --skip-build --filter ReleaseWorkloads
    SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter ReleaseWorkloads
done
for workload in interaction-decode interaction-encode interaction-route interaction-ack interaction-dispatch interaction-mixed interaction-idle; do
    SILICORD_WORKLOAD=$workload swift test -c release --skip-build --filter InteractionWorkloads
done
```

Common throughput workloads alternate process order (control, candidate,
candidate, control), taking five measured runs after a warm-up in each
process. The soak, resource and ordinary idle checks are paired once each.
The interaction workloads use only synthetic credentials and fixture HTTP and
Gateway transports. Decode alternates four envelopes; encoding measures Swift
definition validation plus JSON generation; routing measures an already bound
router with already decoded nested slash and autocomplete input, without
invoking handlers. Those latency samples are batch means.

The acknowledgment workload times actor reservation and callback through the
HTTP scheduler with a fixture reply, and reports the duplicate callback guard
separately. Its throughput includes both checks. Dispatch uses the default
worker and state limits, a prepared router, and bursts of 16 interactions:
12 slash commands with a defer and 4 autocomplete requests with empty choices.
Mixed traffic adds 16 ordinary message creates and 16 unknown dispatches to
the same burst. It times burst injection to handler entry and handler entry to
confirmed fixture callback separately; message delivery is timed from burst
injection. The idle interaction run uses three ten-second quiescent Gateway
intervals. CPU and RSS are whole-process measurements. None of these latencies
estimate Discord network latency or a sustainable Discord request rate.

### Contemporaneous v0.2.0 comparison

Rates are thousands of operations/s, with the median and observed min–max of
ten measurements. Latencies are medians of run p50/p95, in microseconds.
Peak RSS is the largest whole-test-process peak across the runs.

| Workload | v0.2.0 rate (range) | v0.3.0 candidate rate (range) | Rate change | p50 / p95, control → candidate (µs) | Peak RSS, control → candidate (MiB) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Snowflake decimal parse | 27,869.71 (26,617.26 to 29,350.78) | 27,855.99 (27,109.00 to 28,744.12) | <0.1% | 0.037 / 0.037 → 0.037 / 0.037 | 35.11 → 35.91 |
| Snowflake JSON encode | 2,717.89 (2,620.22 to 2,805.06) | 2,713.32 (2,666.29 to 2,747.44) | -0.2% | 0.370 / 0.387 → 0.372 / 0.388 | 35.11 → 35.91 |
| REST message decode | 194.91 (191.90 to 198.30) | 197.17 (191.51 to 198.59) | +1.2% | 5.132 / 5.249 → 5.082 / 5.197 | 35.80 → 36.62 |
| REST scheduler | 135.88 (134.14 to 139.08) | 134.98 (132.20 to 137.36) | -0.7% | 202.896 / 438.417 → 204.188 / 441.646 | 36.61 → 37.58 |
| Gateway message burst delivery | 80.30 (79.17 to 80.92) | 79.80 (77.75 to 81.55) | -0.6% | 801.396 / 1521.250 → 805.625 / 1529.126 | 46.33 → 47.47 |
| Message update decode | 29.49 (29.34 to 29.64) | 29.50 (29.33 to 29.61) | <0.1% | 33.909 / 34.450 → 33.854 / 34.583 | 36.33 → 37.22 |
| Reaction mix decode | 174.57 (172.49 to 176.28) | 173.60 (170.71 to 174.98) | -0.6% | 5.720 / 5.855 → 5.753 / 5.918 | 36.17 → 37.11 |

Across the combined samples the rate changes were within 1.2%. The two
process pairs gave different signs for unchanged Snowflake code and REST
decoding. The candidate Gateway burst medians were 0.5% and 1.1% lower
in their respective pairs, and reaction decoding ranged from effectively
unchanged to 1.5% lower. Peak test-process RSS was about 0.8–1.1 MiB higher.
These are observed differences, not equivalence bounds or attribution to one
change. Build layout, host scheduling, temperature, and the number of test
processes all affect the comparison. No performance adjustment was made on
the basis of range overlap.

The 30-second Gateway soak delivered 6,132,480 dispatches in the control
and 5,991,552 in the candidate (2.3% fewer in this single pair), with no
drops and all six heartbeat responses in both. Whole-process peak RSS was
38.27 and 39.42 MiB. Both versions processed 246,000 dispatches and observed
the same 184,560 expected drops in each resource workload. At cycle 240,
legacy RSS was 68.44 → 69.34 MiB and mixed RSS was 50.53 → 51.38 MiB.
Legacy workload times were 1.17 → 1.19 s; mixed times were 3.87 → 3.98 s.
Ordinary fixture idle used 0.72 → 0.94 ms of CPU across the ten-second
windows, with RSS of 36.88 → 37.94 MiB. The one-pair resource and idle
readings are descriptive only.

### New interaction measurements

Five measured release runs after a warm-up. Rates are thousands of operations/s.
A mixed run feeds three Gateway frames per interaction; the mixed throughput
row counts only the interactions. Peak RSS is for the entire test process.

| Workload | Operations/run | Rate (range) | p50 / p95 (µs) | Peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: |
| Typed interaction decode, 811/495/446/366 bytes | 16,384 | 55.35 (54.94–55.87) | 18.129 / 18.473 | 36.92 |
| Definition validation and JSON encoding | 8,192 | 35.48 (35.31–35.91) | 28.334 / 28.967 | 36.62 |
| Prepared route lookup and argument validation | 32,768 | 2,536.38 (2,482.97–2,579.41) | 0.397 / 0.418 | 36.83 |
| Response reservation and fixture callback | 512 | 37.97 (35.72–39.02) | 23.042 / 25.917 | 40.17 |
| Gateway burst to handler entry, interactions only | 1,024 | 30.06 (29.44–30.35) | 267.042 / 498.167 | 42.80 |
| Gateway burst to handler entry, mixed traffic | 1,024 | 16.39 (16.22–16.61) | 506.125 / 930.875 | 43.28 |

The duplicate acknowledgment guard took 2.250 / 2.500 µs (p50/p95) with
no second HTTP call. Handler entry to fixture callback completion took
26.042 / 36.750 µs in the interaction-only run and 25.750 / 31.708 µs in
the mixed run. The mixed ordinary message delivery took 461.583 / 888.541 µs
from burst injection. Process CPU per 64 measured bursts was 78.04 ms
(77.20–81.01) for interactions and 110.76 ms (109.31–114.27) for mixed
traffic. These figures include fixture scheduling and measurement overhead.

Across three quiescent interaction windows of 10.01–10.66 s, CPU was
0.45–0.86 ms (0.0044–0.0086% of one core) and RSS was 38.28–38.66 MiB.
There was no fixture heartbeat due or HTTP callback during those windows.

The default queues shed excess load without delaying the Gateway heartbeat.
The synthetic burst timings leave headroom under the default 750 ms
starting budget, but the fixture HTTP exchange is not representative of
network delay or real handler workloads. Dedicating capacity to autocomplete
and callbacks worked under controlled saturation; retained command states
and deduplication also rejected new work at their configured bounds and
recovered after expiry. The dispatch samples do not represent sustained
traffic with command states held to token expiry; retention can fill before
workers saturate. The measurements support leaving the defaults as they are.

### Offline outcomes

The debug, release, ASan, and TSan suite runs each reported 204 tests in
24 suites, with the two opt-in workload entries skipped (202 correctness
tests executed). The six separate sanitizer resource runs passed with no
reported findings. ASan's legacy and mixed workloads took 3.96 s and 11.90 s;
TSan's took 8.31 s and 19.17 s. The interaction stress run took 0.23 s under
ASan and 0.52 s under TSan, including default queue saturation. The release
stress run took 0.09 s; post-cycle RSS was 40.95 MiB at cycle 24. Both
sanitizer runners linked their corresponding Clang runtime. The fixture
workloads and RSS samples do not establish leak freedom.

Debug and release builds and the independent SwiftPM consumer passed with
warnings as errors. The offline script verified arm64, rejected the older
deployment target and Intel compilation, and exercised the slash example's
usage and missing-configuration guards, including both explicit modes.
Standalone DocC conversion passed with warnings as errors. The native SwiftPM
backend emitted a toolchain deprecation notice in sanitizer runs, not a project
diagnostic.

### Readiness

No production protocol or concurrency defect was reproduced in the checked
paths. The live probe is scoped to its temporary command IDs and its verified
guild and channel before any callback admission. The frozen feature scope
and execution defaults are unchanged. Mission 020 passed the local release checks and applicable dedicated-guild
integration at `3a7f563`. Mission 021 changed only documentation and reran
both builds, both offline suites, and `Scripts/verify-release.sh` for the
v0.3.0 release. The sanitizer, benchmark, and live evidence above comes
from Mission 020. Live global registration, induced Discord rate limits or network
failure, and a macOS 26.6 runtime were not tested.

## v0.4.0 qualification (Mission 028)

Candidate starts from Mission 027 at `1e05614b60aee4bf69f2614930b350328874a66d`.
The published baseline is the annotated `v0.3.0` tag
`ec495c2a6257d6942476b56ef7fd1794e42a4f03`, pointing to
`ac74bcd4f06e9d5569d4e934052e25fabe6ef2d3`. Both were checked against origin.
Runs used an AC-powered Apple M4 MacBook Air (Mac16,13, 4 performance and
6 efficiency cores, 16 GB), arm64 macOS 26.7.5 (25G450), Xcode 27.3 (27C47),
Swift 6.4.4, and the macOS 27.3 SDK. The declared deployment target is 26.6;
no tests ran on a 26.6 runtime.

### Integration and migration

The review checked endpoint and response contracts against Discord's
[Guild](https://docs.discord.com/developers/resources/guild),
[Channel](https://docs.discord.com/developers/resources/channel),
[Gateway events](https://docs.discord.com/developers/events/gateway-events),
[Gateway lifecycle](https://docs.discord.com/developers/events/gateway),
[permissions](https://docs.discord.com/developers/topics/permissions), and
[rate limit](https://docs.discord.com/developers/topics/rate-limits) references.
It traced guild and channel major keys through the existing limiter, percent
encoding of audit reasons and query values, 200 versus 204 handling, queue
and in-flight cancellation, exact permission strings and archive cursors,
and partial and unavailable data. It also checked receive order and cursor
advancement for malformed resource bodies, replay before RESUMED, local
buffer loss reporting, and private interaction admission independent of
the public event consumer.

`DiscordChannel` keeps the existing lookup, numeric type, and shared fields.
Update exhaustive `DiscordGatewayEvent.Payload` switches for the guild,
channel, thread, role, and member lifecycle and thread sync and membership
cases, or add a default branch. Code that handled these names under
`.unknown` must move to the typed cases. Omitted nested guild IDs are not
fabricated. Resume cannot recover dispatches dropped by the local buffer.
The independent consumer exercises the new API and checks that switches
missing the new cases do not compile. Swift's API digester reported 18 added
payload cases and no removed or renamed declarations, changed signatures, or
other source compatibility diagnostics. This is a SwiftPM source compatibility
check, not a binary ABI guarantee.

### Dedicated live verification

Run from the repository root against only the configured test guild. Set
`DISCORD_BOT_TOKEN`, `DISCORD_APPLICATION_ID`, `DISCORD_TEST_GUILD_ID`, and
`DISCORD_TEST_CHANNEL_ID` in the ignored `.env`. Do not run another client
for the test bot concurrently.

```sh
swift run -c release silicord-gateway-smoke --live --guild-resources
```

The probe checks REST bot, application, guild and channel scope, then compares
those identities with Gateway READY before writing. It requests only the
standard Guilds and Guild Messages intents. Verification has a 75-second
deadline and cleanup a separate 30-second deadline. The ledger records each
create attempt before sending and records its exact ID after verifying the
response. An ambiguous create is recovered only by an exact, unique match
within its resource scope. Neither an empty discovery result nor a generic
404 confirms absence. Deletion is confirmed by the exact Discord unknown
channel or unknown role code. Forced termination can interrupt cleanup;
reconcile any resource markers reported as unconfirmed before retrying.

Verified on 2026-12-29 using warning-as-error debug builds of the smoke tool:

| Area | Verified live |
| --- | --- |
| Scope and reads | REST and Gateway identities, full guild with counts, bot guild list, guild preview, channel and role lists, bot member fetch, member list and search, widget settings |
| Channels | Temporary category and two text channels, get by ID, edit topic, swap order within the temporary category, delete and confirm absence |
| Roles and members | Create a zero-permission role, fetch, rename, assign only to the bot, read back assignment, remove, read back removal, delete and confirm absence |
| Threads | Create a standalone public thread, discover it in active threads, rename, join, fetch bot membership, leave, confirm membership absence, archive, list archive and reuse the exact before cursor, delete and confirm absence |
| Forum | Create a temporary forum, post a plain-text starter, verify nested message and typed message event, delete post thread and forum, confirm absence |
| Gateway | READY plus 24 identity-scoped matches in one uninterrupted session: GUILD_CREATE, role create/update/delete, bot member updates on role assignment/removal, channel create/update/delete, thread create/update/delete and bot thread membership changes, and forum MESSAGE_CREATE |

The read-only REST smoke also passed. The first guild probe stopped before
any writes when the disabled widget PNG returned HTTP 404 / code 10004. The
next run covered roles, channels and public threads but skipped forum based
on older Community guidance. Discord's
[server cleanup report](https://discord.com/blog/introducing-the-community-server-cleanup-report-for-august-2025)
and the final live run confirmed that this guild could create a forum without
enabling Community. Both write runs confirmed removal of every owned resource:
one role, three channels and one thread in the first write run; one role, four
channels and two threads in the final run. Deleting the forum thread removed
its starter message with the thread. No existing resource was edited.

Skipped live: public widget JSON and PNG (disabled), vanity URL usage (feature
absent), welcome screen and onboarding (non-Community guild). No permission
denial occurred in the successful final run. Private thread archives,
message-backed thread creation, membership changes involving other users,
`THREAD_LIST_SYNC`, `THREAD_MEMBER_UPDATE`, guild update or removal,
induced rate limits, forced reconnects, and interactive commands were not
exercised live in this mission. Typed post creation does not support media
uploads. Applicable contracts remain covered by fixtures. No permanent setting, intent,
credential, or privilege was changed.

### Reproduction

From the candidate root, use the debug/release commands and release script
at the top of this file. Run builds, sanitizers, and measurements separately.
On a restricted runner that rejects nested SwiftPM sandboxing, use an approved
normal shell with SwiftPM sandboxing still enabled.

```sh
for item in asan:address tsan:thread; do
    name=${item%:*}
    sanitizer=${item#*:}
    swift test --build-system native --scratch-path ".build/m028-$name" \
        --sanitize "$sanitizer" -Xswiftc -warnings-as-errors
    for entry in resources:ReleaseWorkloads resources-mixed:ReleaseWorkloads \
        interaction-resources:InteractionWorkloads guild-resource-buffer:GuildResourceWorkloads; do
        workload=${entry%:*}
        suite=${entry#*:}
        SILICORD_WORKLOAD=$workload swift test --build-system native --scratch-path ".build/m028-$name" \
            --sanitize "$sanitizer" -Xswiftc -warnings-as-errors --skip-build --filter "$suite"
    done
done

filter='GatewayGuildResourceEventTests|GatewayThreadEventTests|GatewayInteractionIngressTests|GatewayRecoveryTests|DiscordGatewayConnectionTests|DiscordRESTClientTests|DiscordChannelOperationTests|DiscordGuildMemberRoleTests|RESTRateLimiterTests|RESTRateLimiterHardeningTests|InteractionDispatcherTests|InteractionResponseLifecycleTests|InteractionResponseDeadlineTests'
for cfg in debug release; do
    for pass in $(seq 1 20); do
        swift test -c "$cfg" --skip-build --filter "$filter" || exit
    done
done
```

For the comparison, extract the **tag**, not its parent branch or an old
measurement. Add only the shared fixture workload adapters below to the
control's tests. The control library sources and manifest remain unmodified.

```sh
mkdir -p .build
control=$(mktemp -d .build/m028-control.XXXXXX)
git archive v0.3.0 | tar -xf - -C "$control"
swift test --package-path "$control" -c release -Xswiftc -warnings-as-errors
for file in GuildResourceWorkloads.swift InteractionWorkloads.swift; do
    cp "Tests/SilicordTests/Verification/$file" "$control/Tests/SilicordTests/Verification/"
done
swift test --package-path "$control" -c release -Xswiftc -warnings-as-errors
swift test -c release -Xswiftc -warnings-as-errors

sdk=$(xcrun --sdk macosx --show-sdk-path)
control_bin=$(swift build --package-path "$control" -c release --show-bin-path)
candidate_bin=$(swift build -c release --show-bin-path)
xcrun swift-api-digester -dump-sdk -module Silicord -I "$control_bin" \
    -sdk "$sdk" -target arm64-apple-macosx26.6 -o "$control/v030-api.json"
xcrun swift-api-digester -diagnose-sdk -module Silicord -I "$candidate_bin" \
    -sdk "$sdk" -target arm64-apple-macosx26.6 -baseline-path "$control/v030-api.json"

sample() {
    SILICORD_WORKLOAD=$3 SILICORD_RESOURCE_CONTROL=$2 \
        swift test --package-path "$1" -c release --skip-build --filter "$4"
}
for entry in snowflake rest-decode rest-scheduler gateway gateway-update gateway-reactions \
    resources resources-mixed idle; do
    sample "$control" 1 "$entry" ReleaseWorkloads
    sample . 0 "$entry" ReleaseWorkloads
    sample . 0 "$entry" ReleaseWorkloads
    sample "$control" 1 "$entry" ReleaseWorkloads
done
```

Repeat the same control/candidate/candidate/control order for
`interaction-decode`, `interaction-encode`, `interaction-route`,
`interaction-ack`, `interaction-dispatch`, `interaction-mixed`,
`interaction-guild-mixed`, and `interaction-resources` using
`InteractionWorkloads`, and for `guild-resource-decode` and
`guild-resource-buffer` using `GuildResourceWorkloads`. Run `gateway-soak`
(`ReleaseWorkloads`) and `interaction-idle` (`InteractionWorkloads`) once
per side; each process supplies multiple checkpoints or windows. Run
`guild-rest-snapshot` (`GuildSnapshotWorkload`) twice on the candidate only;
v0.3.0 has no typed REST guild snapshot. Record median and range across
measured trials, not just the best run. No workloads connect to Discord.

### Comparative performance

Measurements ran sequentially on AC power, with no overlapping builds or
sanitizers. Throughput rows report the median and min–max across ten timed
trials per side (five after warm-up in each of two processes). The paired
control uses the same Swift release configuration and inputs. Latency
percentiles for batch decoders are percentiles of per-operation batch averages,
not individual network latencies. The fixtures and synthetic clocks do not
measure live Discord throughput or latency.

| Shared workload | v0.3.0 ops/s, median (range) | v0.4.0 ops/s, median (range) | Median change |
| --- | ---: | ---: | ---: |
| Snowflake parse | 27.81M (27.27–28.70M) | 27.75M (26.73–28.25M) | −0.2% |
| Snowflake JSON encode | 2.65M (2.33–2.70M) | 2.69M (2.62–2.75M) | +1.4% |
| REST message decode, 310 B | 197.6k (188.7–200.5k) | 196.2k (183.5–197.8k) | −0.7% |
| REST scheduler | 136.0k (134.5–140.0k) | 135.4k (133.5–137.3k) | −0.4% |
| Gateway message dispatch and delivery | 79.8k (78.1–80.5k) | 79.4k (78.4–80.4k) | −0.5% |
| Gateway message update decode | 29.23k (28.84–29.47k) | 29.22k (28.70–29.64k) | <0.1% |
| Gateway reaction decode | 174.1k (172.9–175.4k) | 169.2k (162.2–173.7k) | −2.8% |
| Interaction envelope decode | 55.03k (53.03–55.68k) | 54.67k (51.93–55.65k) | −0.6% |
| Command validation and encoding | 34.91k (34.21–35.38k) | 35.06k (34.30–35.37k) | +0.4% |
| Prepared interaction routing | 2.50M (2.35–2.56M) | 2.42M (2.26–2.51M) | −3.2% |
| Interaction fixture acknowledgment | 36.72k (34.36–38.01k) | 36.24k (34.55–38.21k) | −1.3% |
| Interaction-only dispatch to handler | 30.45k (29.53–32.92k) | 30.34k (29.42–34.16k) | −0.4% |
| Interaction dispatch mixed with messages and unknown events | 16.77k (16.47–17.95k) | 16.65k (16.19–18.06k) | −0.7% |

REST scheduler p95 was 439 µs (431–448) on the control and 441 µs
(435–447) on the candidate. Ordinary Gateway message delivery p95 was
1.527 ms (1.514–1.562) and 1.535 ms (1.515–1.555), respectively. The small
reaction and prepared-routing differences are reported rather than treated
as improvements or material regressions.

The large Gateway fixture describes a 24,000-member guild with 1,500 supplied
member profiles, 120 text channels with overwrites, 80 roles, and 32 threads.
The REST fixture contains the 80-role guild snapshot, not a Gateway member
roster. Old Gateway resource dispatches were `.unknown`; for payloads larger
than 64 KiB the old path does not retain the raw body. These measurements expose
the added work of typed decoding rather than compare equivalent output.

| New decode workload | Envelope or body | v0.3.0 ops/s, median (range) | v0.4.0 ops/s, median (range) |
| --- | ---: | ---: | ---: |
| CHANNEL_UPDATE | 447 B | 386.7k (376.1–396.0k) | 108.9k (100.5–111.4k) |
| GUILD_MEMBER_UPDATE | 405 B | 413.0k (403.9–427.8k) | 113.7k (110.9–114.6k) |
| GUILD_ROLE_UPDATE | 308 B | 452.0k (438.1–459.7k) | 162.4k (157.4–164.0k) |
| THREAD_UPDATE | 456 B | 428.9k (425.8–431.9k) | 102.2k (90.8–103.0k) |
| THREAD_MEMBERS_UPDATE | 171 B | 545.3k (503.9–554.4k) | 265.6k (257.1–274.2k) |
| GUILD_CREATE | 628,013 B | 886 (875–905) | 108 (101–109) |
| REST guild snapshot | 18,596 B | Not available | 3,862 (3,833–3,957) |

Candidate batch p95 was 3.85–9.98 µs across the five small resource workload
medians; the slowest trial's thread update p95 was 14.49 µs. Large Gateway
snapshot p95 was 9.26 ms (9.18–12.03); REST guild snapshot p95 was 267 µs
(257–276). The REST fixture validated the role count and a permission value
larger than UInt64.

The mixed resource/interaction workload injects bursts of 16 interactions,
16 message creates, and 16 representative resource dispatches. Handler-entry
throughput was 16.60k/s (16.25–18.12k) on the control and 14.47k/s
(14.27–14.74k) on the candidate, a 12.8% decrease. Handler entry p95 moved from
0.922 ms (0.837–0.940) to 1.062 ms (1.048–1.079), while p95 from handler
entry to fixture callback stayed close: 31.6 µs (29.3–32.8) versus
31.9 µs (31.5–33.7).
CPU per 3,072 frames rose from 110.0 ms (101.5–113.8) to 119.7 ms (118.3–122.5).
The isolated resource decoders add several microseconds per frame, consistent
with the extra time across a 16-resource burst. The ordinary mixed workload did
not show a similar shift, and all fixture interactions reached their handlers
and completed callbacks. These data do not warrant changes to ordering,
admission, worker counts, or deadlines. This mixed fixture does not inject
multi-hundred-KiB guild snapshots alongside interactions.

### Buffering, idle and lifecycle

The inline layout stayed at 216 bytes per event and 176 bytes per payload
(54 KiB for 256 inline event slots, excluding stream overhead and referenced
storage). In the blocked-consumer resource fixture, each side published 385
dispatches including READY, retained the newest 256, and reported 129 drops
without losing shutdown or timer cleanup. Eight of the buffered dispatches
were large snapshots; the control retained their event headers, not their
bodies. Fixture input was limited to 16 pending frames per wave.

| Resource observation | v0.3.0 | v0.4.0 |
| --- | ---: | ---: |
| Resource burst RSS before / full / drained (MiB) | 38.27–38.33 / 44.48–44.52 / 44.48–44.52 | 39.16 / 52.06–52.16 / 52.09–52.17 |
| Resource burst wall time including fixture pacing | 49–50 ms | 149–155 ms |
| 240 legacy lifecycles, duration / final RSS | 1.19–1.21 s / 69.17–69.30 MiB | 1.22 s / 70.23–74.45 MiB |
| 240 mixed-message lifecycles, duration / final RSS | 3.96–4.03 s / 51.55–51.72 MiB | 3.95–4.00 s / 52.34–52.58 MiB |
| Interaction stress, 24 cycles, duration / final RSS | 80–81 ms / 40.95–40.98 MiB | 81 ms / 41.97–42.05 MiB |

The candidate's buffered run used roughly 6.7–6.8 MiB more incremental RSS
than the old path, expected now that large snapshots retain typed objects.
The 256-event bound is a count limit, not a byte budget. Input frames also have
a separate 16 MiB limit. RSS includes allocator and process overhead; draining
need not immediately return pages to the OS. Both lifecycle workloads validated
246,000 dispatches, 184,560 intentional drops, zero pending socket or timer
work after shutdown, and release of weak references. The legacy run's higher
candidate RSS varied between processes and flattened late in each run.
Interaction resource stress held the default 32/8/8 queues at capacity,
verified heartbeat progress and rejection of excess work, and recovered
capacity after cleanup. These checks do not establish leak freedom.

The 30-second soak delivered 5.98M control and 5.86M candidate fixture events,
about 197.6–200.3k and 193.9–196.4k per second across the six five-second
windows. Both checked ordered delivery and heartbeats. RSS was 39.00–39.25 MiB
and 40.00–40.25 MiB, respectively. Two quiescent ordinary Gateway windows per
side measured 0.63–0.80 ms CPU over 10.46–10.58 s (37.88–37.94 MiB RSS) on
the control, and 0.64–0.72 ms CPU over 10.17–10.48 s (38.67–38.88 MiB RSS) on
the candidate. In both cases this was under 0.008% of one core; no fixture
heartbeat was due.

With the interaction session open, three quiescent windows per side used
0.39–0.86 ms CPU over 10.05–10.53 s (38.20–38.42 MiB RSS) on the control and
0.43–0.68 ms over 10.21–10.56 s (39.08–39.45 MiB RSS) on the candidate.
No fixture heartbeat or HTTP callback was due.

### Offline outcomes and readiness

Debug and release builds and full suites passed with Swift warnings as errors.
Each full suite, including separate ASan and TSan runs, reported 281 test entries
in 33 suites: 277 correctness tests ran and four opt-in workload entries were
skipped in the default suite. The focused Gateway resource, recovery, REST
cancellation and interaction admission filter passed 20 times in debug and
20 times in release, with 139 tests in 13 suites per run.

Each sanitizer test runner linked its corresponding Clang runtime. Both
full suites and all eight separately selected sanitizer workloads passed
with no reported sanitizer findings. SwiftPM warned that its native backend
flag is deprecated; there were no project warnings.

| Sanitized workload | ASan suite wall time | TSan suite wall time |
| --- | ---: | ---: |
| Legacy resource lifecycle | 4.013 s | 9.460 s |
| Mixed resource lifecycle | 11.870 s | 20.199 s |
| Interaction resource stress | 0.232 s | 0.534 s |
| Typed resource buffer | 0.353 s | 0.645 s |

`Scripts/verify-release.sh` passed the standalone consumer, scope and switch
migration checks, dependency check, arm64 and deployment-target checks,
Intel and older macOS rejection, command-line guards, credential exclusion,
and DocC conversion with warnings as errors.

No production defect requiring a release change was reproduced. The widget
and forum findings changed the live probe, not the library. Ordinary shared
workloads showed no material regression. The measured cost of typed resource
delivery under mixed load and when buffering large snapshots is documented
above; neither test exposed missed callbacks, excess buffer slots, or failed
cleanup. The offline and scoped live checks qualify v0.4.0 for publication.
No release was created or published during this mission.

### v0.4.0 release verification (Mission 029)

The release preparation starts from the accepted qualification commit
`b0d38a8edfb7693c5223c7ef448d66cdf4317b8a` and changes only release documentation.
The sanitizer, live, stress, and benchmark results above apply without rerunning
those workloads. The release gate repeats the offline commands at the top of
this document and checks a fresh independent SwiftPM consumer pinned to `0.4.0`
against the published repository. The macOS 26.6 floor is checked at build time,
not on a 26.6 runtime. Live verification remains limited to the operations listed
above.

## v0.5.0 qualification (Missions 036 and 037)

The offline and dedicated-guild live checks qualified framework candidate
`42c135e391a680aceab30f7826dee530eb62d8ce` before preparing the v0.5.0 release
identity. These are candidate results, not evidence of a published tag or a
deployed site.

### Offline checks and compatibility

- On Apple M4 with 16 GiB RAM, macOS 27.3.1, Xcode 27.3, and Swift 6.4.4, clean
  debug and release builds and tests passed with warnings as errors. Debug,
  release, AddressSanitizer, and ThreadSanitizer each executed 301 tests with
  four opt-in skips. Each sanitizer also passed four resource workloads.
  Forty focused runs passed.
- The API digester reported no breaking changes against v0.4.0: 2,028 existing
  symbol identifiers retained, 163 new, none missing. A separate SwiftPM
  consumer compiled old and new public APIs. All six ecosystem consumers
  built against the candidate using local substitutions in scratch copies;
  the template and community bot tests passed in both configurations.
  This checks source compatibility, not binary ABI compatibility. v0.5.0 adds
  no Gateway payload cases; the v0.4.0 migration still applies if upgrading
  from an earlier release.
- Framework and consumer binaries were arm64 with minimum deployment target
  macOS 26.6. Builds rejected Intel and macOS 26.5. The macOS 26.6 floor was
  verified at build time only; runtime checks used macOS 27.3.1.
- The offline release script passed with the then-current v0.4.0 identity.
  Candidate checks also covered credential exclusion, DocC generation with
  warnings as errors, and README and DocC snippets. Invalid outbound
  fixtures failed before transport. Those fixtures establish how Silicord
  counts Unicode scalars, not how Discord counts every Unicode sequence.

### Measured costs

Paired offline release builds on the same M4 used identical input bytes.
Median time per decode was measured across eight forward/reverse triplets,
with 1,000 warmups and 15,000 timed operations per case.

| Fixture | v0.4.0 (µs/op) | Candidate (µs/op) | Time change |
| --- | ---: | ---: | ---: |
| Plain direct | 4.493 | 5.033 | +12.0% |
| Plain Gateway | 6.956 | 7.620 | +9.5% |
| Rich direct | 5.866 | 15.900 | +171.1% |
| Rich Gateway | 8.475 | 18.611 | +119.6% |

The plain fixture contains empty arrays and zero flags. Separate measurements
found +4.9% direct decode time with all three fields absent and +13.3% when
present as empty arrays and zero flags. The rich fixture has one embed and
one attachment, which v0.4.0 skipped. The extra roughly 10 µs reflects decoding
more data, not the same work taking that much longer. No material increase
was measured from the first rich decode implementation to the candidate.
Shared workload throughput ranged from −5.1% to +0.9%. In synthetic local
response trials, plain reply, defer, and completion medians were within 2%
of the baseline; rich medians were 51.23, 29.67, and 52.10 µs respectively.
These are not network or server timings.

The 256-event buffer bound is unchanged, but it does not bound bytes. In
64-cycle saturation tests with 128 expected drops per cycle, median final
full-minus-initial RSS for a rich fixture grew from 2.13 to 4.13 MiB. For the
plain fixture it grew from 2.11 to 2.22 MiB. Drained RSS plateaued rather
than returning to its initial level. These finite synthetic trials do not
establish production capacity or leak freedom.

### Scoped live results

The dedicated test application and guild verified text, embed-only, and
combined channel messages, typed Gateway observations, reads, replacements,
valid clearing, and deletion. Interaction checks confirmed the immediate
ephemeral path, a public defer completed with an embed alone, a distinct
follow-up ID, rich edits, and cleanup. Mention suppression was checked using
Discord response metadata, not notification delivery. The first interaction
window timed out without an invocation; only the second window qualified the
interaction paths. Test-created messages and commands were confirmed absent.

Discord returned HTTP 413 (code 40005, request entity too large) for one
multibyte-heavy payload at the 6,000 aggregate embed text boundary. A smaller
encoding at the same scalar count succeeded. The modeled payload sizes were
12,097 and 6,183 bytes, not captured wire sizes. This was a separate
request-size rejection from local Unicode scalar validation and does not
establish a universal byte cap.
