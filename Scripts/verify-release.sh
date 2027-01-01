#!/bin/bash
# Offline release identity, package, platform, DocC, and example checks. Build/test and workloads
# are separate so sanitizer and performance runs do not affect one another.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ($# -eq 1 && $1 != --identity-only) ]]; then
    echo "Usage: $0 [--identity-only]" >&2
    exit 1
fi

expected_version=$(awk '/^## v/ {print substr($0, 5); exit}' CHANGELOG.md)
if [[ ! $expected_version =~ ^(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$ ]]; then
    echo "Expected a release heading of the form '## vMAJOR.MINOR.PATCH' in CHANGELOG.md." >&2
    exit 1
fi
embedded_version=$(sed -nE 's/^[[:blank:]]*static let version = "([^"]+)"$/\1/p' Sources/Silicord/SilicordRelease.swift)
if [[ $embedded_version != "$expected_version" ]]; then
    echo "Silicord release identity mismatch: expected $expected_version from CHANGELOG.md, found ${embedded_version:-no version} in SilicordRelease.swift." >&2
    exit 1
fi
echo "Silicord release identity verified: $embedded_version."
if [[ ${1:-} == --identity-only ]]; then
    exit 0
fi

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

    static func classify(_ payload: DiscordGatewayEvent.Payload) -> String {
        switch payload {
        case .interactionCreate(let observation): return interactionKind(observation)
        case .guildCreate, .guildUpdate, .guildDelete, .channelCreate, .channelUpdate, .channelDelete,
             .threadCreate, .threadUpdate, .threadDelete, .guildRoleCreate, .guildRoleUpdate, .guildRoleDelete,
             .guildMemberAdd, .guildMemberUpdate, .guildMemberRemove:
            return "guild resource"
        case .threadListSync, .threadMemberUpdate, .threadMembersUpdate:
            return "thread membership"
        case .ready, .resumed, .messageCreate, .messageUpdate, .messageDelete, .messageDeleteBulk,
             .messageReactionAdd, .messageReactionRemove, .messageReactionRemoveAll, .messageReactionRemoveEmoji,
             .channelPinsUpdate, .guildEmojisUpdate, .unknown, .malformed:
            return "other"
        }
    }

    static func verifyGatewayResources() throws {
        let decoder = JSONDecoder()
        let id = GuildID(rawValue: 42)
        let created = try decoder.decode(DiscordGatewayGuildCreate.self, from: Data(
            #"{"id":"42","name":"fixture","members":[],"channels":[{"id":"43","type":0}]}"#.utf8
        ))
        guard case .available(let data) = created else { preconditionFailure("Expected an available guild") }
        precondition(data.guild.id == id && data.members?.isEmpty == true)
        precondition(data.channels?.first?.guildID == nil)
        precondition(classify(.guildCreate(created)) == "guild resource")
        let updated = try decoder.decode(DiscordGatewayGuild.self, from: Data(#"{"id":"42","icon":null}"#.utf8))
        precondition(updated.icon == .null && updated.banner == .omitted && updated.name == nil)
        let deleted = try decoder.decode(DiscordGatewayGuildDelete.self, from: Data(
            #"{"id":"42","unavailable":true}"#.utf8
        ))
        precondition(deleted.guildID == id && deleted.disposition == .unavailable)
        let thread = try decoder.decode(DiscordGatewayThreadDelete.self, from: Data(
            #"{"id":"44","guild_id":"42","parent_id":"43","type":999}"#.utf8
        ))
        precondition(thread.kind.rawValue == 999 && thread.parentID == ChannelID(rawValue: 43))
    }

    static func verifyThreads(_ rest: DiscordRESTClient) throws {
        let decoder = JSONDecoder()
        let sync = try decoder.decode(DiscordGatewayThreadListSync.self, from: Data(
            #"{"guild_id":"42","channel_ids":[],"threads":[],"members":[]}"#.utf8
        ))
        precondition(sync.channelIDs == [] && classify(.threadListSync(sync)) == "thread membership")
        let page = try decoder.decode(DiscordArchivedThreadPage.self, from: Data(
            #"{"threads":[{"id":"44","type":11,"thread_metadata":{"archive_timestamp":"2026-12-19T12:13:14.123456789+01:00"}}],"members":[],"has_more":true}"#.utf8
        ))
        guard case .thread(let details)? = page.threads.last?.details else {
            preconditionFailure("Expected an archived thread")
        }
        precondition(page.hasMore && details.metadata?.archiveCursor?.timestamp == "2026-12-19T12:13:14.123456789+01:00")
        let create = DiscordForumPostCreate(thread: .init(name: "Fixture"), content: "@everyone")
        let encoded = try JSONEncoder().encode(create)
        let body = try JSONSerialization.jsonObject(with: encoded) as? [String: Any]
        let message = body?["message"] as? [String: Any]
        precondition(message?["allowed_mentions"] as? [String: [String]] == ["parse": []])

        // Check public endpoint signatures without performing an HTTP request.
        let _: (ChannelID, DiscordForumPostCreate, DiscordChannelType?, String?) async throws -> DiscordForumPost =
            rest.createForumPost
        let _: (ChannelID, DiscordThreadArchiveCursor?, Int?) async throws -> DiscordArchivedThreadPage =
            rest.publicArchivedThreads
        let _: (ChannelID, ChannelID?, Int?) async throws -> DiscordArchivedThreadPage =
            rest.joinedPrivateArchivedThreads
        let _: (ChannelID, Bool, UserID?, Int?) async throws -> [DiscordThreadMember] = rest.threadMembers
    }

    // Previously INTERACTION_CREATE required decoding an .unknown body.
    static func interactionKind(_ observation: DiscordInteractionObservation) -> String {
        switch observation {
        case .slashCommand(let invocation): invocation.command.registrationScope == .global ? "global slash" : "guild slash"
        case .userCommand: "user"
        case .messageCommand: "message"
        case .autocomplete(let invocation): invocation.focusedOption.name
        case .unsupported, .malformed: "not executable"
        }
    }

    static func verifyCommands(_ client: DiscordClient) async throws {
        let application = ApplicationID(rawValue: 100)
        let guild = GuildID(rawValue: 200)
        let definition = DiscordApplicationCommandDefinition(
            .chatInput(description: .init("Check"), options: .arguments([
                .init(.string(suggestions: .autocomplete), name: .init("value"), description: .init("Input")),
            ])),
            name: .init("check"), installationTypes: [.guild], contexts: [.privateChannel]
        )
        let router = try DiscordCommandRouter(applicationID: application, routes: [
            .slash(definition, handlers: [.init(acknowledgment: .deferReply(visibility: .ephemeral), autocomplete: [
                "value": { _, _, responder in try await responder.respond(with: .empty) },
            ]) { _, arguments, responder in
                let text = if case .string(let value) = arguments["value"] { value } else { "Check" }
                _ = try await responder.editOriginal(.init(content: .value(text)))
            }]),
        ])
        let record = try JSONDecoder().decode(DiscordApplicationCommand.self, from: Data(
            #"{"id":"300","application_id":"100","guild_id":"200","name":"check","version":"400","type":1,"description":"Check"}"#.utf8
        ))
        let registration = DiscordCommandRegistration(record)
        precondition(registration?.scope == .guild(guild))
        let prepared = try router.prepare(registrations: registration.map { [$0] } ?? [])
        precondition(prepared.registrations.count == 1 && prepared.applicationID == application)
        precondition(client.rest.applicationCommands(for: application).applicationID == application)
        do {
            _ = try await router.deploy(using: client.rest, in: .global)
            preconditionFailure("Global deployment with invalid contexts was not rejected locally")
        } catch DiscordApplicationCommandValidationError.privateChannelRequiresUserInstall {}
        do {
            try await client.withInteractions(prepared)
            preconditionFailure("A prepared router started a shut-down client")
        } catch DiscordGatewayError.alreadyUsed {}
        do {
            try await client.withInteractions(DiscordInteractionHandlers(slash: { _, responder in
                _ = try await responder.reply("Check", visibility: .ephemeral)
            })) { _ in preconditionFailure("Observer entered on a shut-down client") }
            preconditionFailure("Typed handlers started a shut-down client")
        } catch DiscordGatewayError.alreadyUsed {}
    }

    static func main() async throws {
        let id = ChannelID(rawValue: UInt64.max)
        let encoded = try JSONEncoder().encode(id)
        let decoded = try JSONDecoder().decode(ChannelID.self, from: encoded)
        precondition(decoded == id && decoded.description == "18446744073709551615")
        _ = try DiscordRoute([.literal("channels"), .majorParameter(id.description)])
        _ = try DiscordRequestBody.json(["content": "offline"])
        let category = try JSONDecoder().decode(DiscordChannel.self, from: Data(
            #"{"id":"42","type":4,"name":"fixture","permission_overwrites":[]}"#.utf8
        ))
        precondition(category.type == 4 && category.kind == .guildCategory && category.name == "fixture")
        guard case .guild(let details) = category.details else { preconditionFailure("Expected guild channel") }
        precondition(details.permissionOverwrites?.isEmpty == true)
        var settings = DiscordGuildChannelSettings()
        settings.parentID = .null
        _ = try DiscordRequestBody.json(DiscordGuildChannelEdit(settings: settings))
        let member = try JSONDecoder().decode(DiscordGuildMember.self, from: Data(
            #"{"user":{"id":"18446744073709551615","username":"fixture","discriminator":"0"},"roles":["42"],"flags":4}"#.utf8
        ))
        precondition(member.user.id.rawValue == UInt64.max && member.roles == [RoleID(rawValue: 42)])
        precondition(member.profile.memberFlags?.contains(.bypassesVerification) == true)
        let partial = try JSONDecoder().decode(DiscordPartialGuildMember.self, from: Data(#"{"nick":"fixture"}"#.utf8))
        precondition(partial.user == nil && partial.nickname == "fixture")
        var memberEdit = DiscordGuildMemberEdit()
        memberEdit.communicationDisabledUntil = .null
        _ = try DiscordRequestBody.json(memberEdit)
        var roleSettings = DiscordGuildRoleSettings(name: .value("Fixture"))
        guard let bits = DiscordPermissionBits("18446744073709551617") else { preconditionFailure("Expected permission bits") }
        roleSettings.permissions = .value(bits)
        roleSettings.colors = .value(.init(primary: .value(0x12_34_56), secondary: .null))
        _ = try DiscordRequestBody.json(roleSettings)
        _ = try DiscordRequestBody.json([DiscordGuildRolePositionEdit(id: .init(rawValue: 42), position: .value(1))])
        let role = try JSONDecoder().decode(DiscordRole.self, from: Data(
            #"{"id":"42","name":"Fixture","permissions":"18446744073709551617","position":1,"color":0,"colors":{"primary_color":0},"hoist":false,"managed":true,"mentionable":false,"flags":1,"tags":{"premium_subscriber":null}}"#.utf8
        ))
        precondition(role.permissions == bits && role.flags == 1 && role.colors?.primary == 0)
        precondition(role.isManaged && role.tags?.isPremiumSubscriber == true)
        let rest = try DiscordRESTClient(botToken: "fixture-not-a-credential")
        let client = DiscordClient(rest: rest, intents: [.guildMessages, .messageContent])
        precondition(client.rest === rest)
        precondition(!handlesMessageChanges(.malformed))
        await client.shutdown() // No start: no Discord traffic.
        do {
            _ = try await client.start()
            preconditionFailure("A shut-down connection was restarted")
        } catch DiscordGatewayError.alreadyUsed {}
        try await verifyCommands(client)
        try verifyGatewayResources()
        try verifyThreads(rest)
        precondition(classify(.unknown(nil)) == "other")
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

consumer_source="$consumer/Sources/Consumer/Consumer.swift"
cp "$consumer_source" "$run/typed-consumer.swift"
sed '/case \.guildCreate, \.guildUpdate, \.guildDelete,/,/return "guild resource"/d' "$run/typed-consumer.swift" > "$consumer_source"
if swift build --package-path "$consumer" -c release -Xswiftc -warnings-as-errors > "$run/old-switch.log" 2>&1; then
    echo "Expected the old exhaustive Gateway switch to fail without the guild resource cases" >&2
    exit 1
fi
grep -F 'switch must be exhaustive' "$run/old-switch.log"
grep -F '.guildCreate' "$run/old-switch.log"
sed '/case \.threadListSync, \.threadMemberUpdate, \.threadMembersUpdate:/,/return "thread membership"/d' \
    "$run/typed-consumer.swift" > "$consumer_source"
if swift build --package-path "$consumer" -c release -Xswiftc -warnings-as-errors > "$run/old-thread-switch.log" 2>&1; then
    echo "Expected the pre-Mission 027 exhaustive Gateway switch to fail without the thread membership cases" >&2
    exit 1
fi
grep -F 'switch must be exhaustive' "$run/old-thread-switch.log"
for dispatch in threadListSync threadMemberUpdate threadMembersUpdate; do
    grep -F ".$dispatch" "$run/old-thread-switch.log"
done
mv "$run/typed-consumer.swift" "$consumer_source"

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
    shift 2
    env -i PATH=/usr/bin:/bin "$bin/$program" "$@" > "$run/$program$*.log" 2>&1 || status=$?
    test "$status" = 1
    grep -Fq "$expected" "$run/$program$*.log"
    echo "$program: offline guard passed."
}
expect_guard silicord-ping-bot 'Set DISCORD_BOT_TOKEN and DISCORD_TEST_CHANNEL_ID'
expect_guard silicord-rest-smoke 'Usage from the repository root:'
expect_guard silicord-gateway-smoke 'Usage from the repository root:'
expect_guard silicord-slash-bot 'Usage: swift run silicord-slash-bot'
expect_guard silicord-slash-bot 'Set DISCORD_BOT_TOKEN, DISCORD_APPLICATION_ID, and DISCORD_TEST_GUILD_ID.' --deploy
expect_guard silicord-slash-bot 'Set DISCORD_BOT_TOKEN, DISCORD_APPLICATION_ID, and DISCORD_TEST_GUILD_ID.' --run

git check-ignore --no-index -q -- .env
git check-ignore --no-index -q -- .env.local
test "$(git ls-files -- '.env' '.env.*')" = '.env.example'
echo "Credential file exclusion verified without opening any local credential file."
echo "Verification artifacts: $run"
