# Offline release verification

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

The Mission 008 debug, release, ASan, and TSan suites each passed 93 offline
correctness tests (one opt-in workload test skipped). ASan and TSan also ran the
resource workload in separate processes without sanitizer findings. These runs
do not provide leak detection or cover system transport internals. Xcode scheme
enumeration reported local CoreDevice and CoreSimulator version mismatches;
the SwiftPM builds and standalone DocC conversion did not rely on those components.

## Measurements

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

## Resource observations

One Gateway connection delivered 6,270,592 small unknown dispatches in order
over 30.0 seconds without drops, while answering six solicited heartbeats.
RSS at five-second checkpoints was 37.64–37.97 MiB, and shutdown left no
pending socket work or timers. This is a small-frame soak, not a throughput
result comparable to the typed message benchmark.

The release resource workload filled the default 256-entry REST queue, rejected one extra request, cancelled all 256 waiters, and admitted a replacement. Across 240 Gateway start/shutdown cycles it processed 246,000 dispatches and observed 184,560 expected local buffer drops. It verified the exact newest 256 per cycle, cancelled an event consumer, joined concurrent shutdown calls, and checked for pending socket continuations or timers and surviving connection/socket instances. Every 40th cycle used 60 KiB unknown bodies instead of small frames. Post-shutdown RSS at cycles 40 through 240 was 67.0, 67.8, 67.9, 68.0, 68.0, and 68.0 MiB. This is an observed plateau over this finite workload, not proof of absence of leaks.

Over three real-clock idle intervals of 10.05–10.22 s with one open fixture transport and no heartbeat due, total process CPU from `getrusage` was 0.54–0.63 ms per interval (0.0054–0.0062% of one core), at 36.22–36.28 MiB RSS. This measures the quiescent driver and Swift runtime, not URLSession, TLS, traffic, or work around heartbeat ticks. The stress and throughput runs also replace the native transports. Neither the macOS 26.6 runtime itself nor live Discord interoperability was exercised.
