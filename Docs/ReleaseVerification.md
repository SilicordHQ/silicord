# Release verification

Run from the repository root on Apple Silicon with the project toolchain. None of these checks load credentials, contact Discord, publish, or require a package dependency.

```sh
swift build -c debug -Xswiftc -warnings-as-errors
swift test -c debug -Xswiftc -warnings-as-errors
swift build -c release -Xswiftc -warnings-as-errors
swift test -c release -Xswiftc -warnings-as-errors
Scripts/verify-release.sh
```

The script checks a separate local SwiftPM consumer using only the public library product, the macOS 26.6 deployment floor, the Intel compile-time rejection, documentation generation with warnings as errors, and the three examples' offline startup guards. The DocC archive and verification logs are under the run directory it prints.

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
