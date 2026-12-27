#!/bin/bash
# Offline package, platform, DocC, and example checks. Build/test and workloads
# are separate so sanitizer and performance runs do not affect one another.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
output="$root/.build/release-verification"
mkdir -p "$output"
run=$(mktemp -d "$output/run.XXXXXX")
consumer="$run/consumer"
mkdir -p "$consumer/Sources/Consumer" "$run/symbols"
ln -s "$root" "$consumer/silicord"

cat > "$consumer/Package.swift" <<'SWIFT'
// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "Consumer",
    platforms: [.macOS("26.6")],
    dependencies: [.package(path: "silicord")],
    targets: [.executableTarget(name: "Consumer", dependencies: [.product(name: "Silicord", package: "silicord")])]
)
SWIFT
cat > "$consumer/Sources/Consumer/Consumer.swift" <<'SWIFT'
import Foundation
import Silicord

@main
struct Consumer {
    // A downstream switch can adopt selected typed events and keep a default.
    static func handlesMessageChanges(_ payload: DiscordGatewayEvent.Payload) -> Bool {
        switch payload {
        case .messageUpdate, .messageDelete, .messageDeleteBulk: true
        default: false
        }
    }

    static func main() async throws {
        let id = ChannelID(rawValue: UInt64.max)
        let encoded = try JSONEncoder().encode(id)
        let decoded = try JSONDecoder().decode(ChannelID.self, from: encoded)
        precondition(decoded == id && decoded.description == "18446744073709551615")
        _ = try DiscordRoute([.literal("channels"), .majorParameter(id.description)])
        _ = try DiscordRequestBody.json(["content": "offline"])
        let rest = try DiscordRESTClient(botToken: "fixture-not-a-credential")
        let client = DiscordClient(rest: rest, intents: [.guildMessages, .messageContent])
        precondition(client.rest === rest)
        precondition(!handlesMessageChanges(.malformed))
        await client.shutdown() // No start: no Discord traffic.
        do {
            _ = try await client.start()
            preconditionFailure("A shut-down connection was restarted")
        } catch DiscordGatewayError.alreadyUsed {}
        print("Public Silicord API checks passed.")
    }
}
SWIFT

swift package --package-path "$consumer" resolve
swift package --package-path "$consumer" show-dependencies --format flatlist | tee "$run/dependencies.log"
test "$(wc -l < "$run/dependencies.log" | tr -d '[:space:]')" = 1
swift run --package-path "$consumer" -c release -Xswiftc -warnings-as-errors Consumer
consumer_bin=$(swift build --package-path "$consumer" -c release --show-bin-path)
test "$(lipo -archs "$consumer_bin/Consumer")" = arm64
xcrun vtool -show-build "$consumer_bin/Consumer" | tee "$run/deployment.log"
grep -Eq '^[[:space:]]*minos 26\.6$' "$run/deployment.log"

sed 's/"26.6"/"26.5"/' "$consumer/Package.swift" > "$run/older-package.swift"
mv "$run/older-package.swift" "$consumer/Package.swift"
if swift build --package-path "$consumer" > "$run/older-macos.log" 2>&1; then
    echo "Expected SwiftPM to reject a macOS 26.5 consumer" >&2
    exit 1
fi
grep -E 'error:.*26\.6.*26\.5|error:.*26\.5.*26\.6' "$run/older-macos.log"

if swiftc -typecheck -target x86_64-apple-macosx26.6 Sources/Silicord/Silicord.swift > "$run/intel.log" 2>&1; then
    echo "Expected the compiler to reject Intel" >&2
    exit 1
fi
grep -F 'error: Silicord requires macOS on Apple Silicon (arm64).' "$run/intel.log"

swift package --scratch-path "$run/graph-build" dump-symbol-graph --skip-synthesized-members | tee "$run/symbols.log"
graph_dir=$(sed -n 's/^Files written to //p' "$run/symbols.log")
cp "$graph_dir"/Silicord.symbols.json "$run/symbols/"
xcrun docc convert Sources/Silicord/Silicord.docc \
    --additional-symbol-graph-dir "$run/symbols" --output-dir "$run/Silicord.doccarchive" --warnings-as-errors
test -s "$run/Silicord.doccarchive/data/documentation/silicord.json"

swift build -c release -Xswiftc -warnings-as-errors
bin=$(swift build -c release --show-bin-path)
# Run only the offline, missing-configuration/argument entry points.
expect_guard() {
    local program=$1 expected=$2 status=0
    env -i PATH=/usr/bin:/bin "$bin/$program" > "$run/$program.log" 2>&1 || status=$?
    test "$status" = 1
    grep -Fq "$expected" "$run/$program.log"
    echo "$program: offline guard passed."
}
expect_guard silicord-ping-bot 'Set DISCORD_BOT_TOKEN and DISCORD_TEST_CHANNEL_ID'
expect_guard silicord-rest-smoke 'Usage from the repository root:'
expect_guard silicord-gateway-smoke 'Usage from the repository root:'

git check-ignore --no-index -q -- .env
git check-ignore --no-index -q -- .env.local
test "$(git ls-files -- '.env' '.env.*')" = '.env.example'
echo "Credential file exclusion verified without opening any local credential file."
echo "Verification artifacts: $run"
