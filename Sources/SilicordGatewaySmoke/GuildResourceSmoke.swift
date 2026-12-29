import Foundation
import Silicord
import SilicordSmokeSupport
import Synchronization

enum GuildResourceSmoke {
    struct Failure: Error {
        let message: String
    }

    private struct ExpectedEvent {
        let label: String
        let matches: (DiscordGatewayEvent.Payload) -> Bool
    }

    static func run() async throws {
        let config = try SmokeConfiguration()
        guard let expectedApplication = config.application, expectedApplication.rawValue != 0 else {
            throw Failure(message: "Set DISCORD_APPLICATION_ID for the dedicated bot before running guild resource checks.")
        }
        let bot = try DiscordClient(botToken: config.token, intents: [.guilds, .guildMessages])
        let ledger = Mutex<GuildResourceCleanup?>(nil)
        let verification: Result<Void, any Error>
        do {
            try await InteractionSmoke.within(.seconds(75)) {
                let rest = bot.rest
                let user = try await rest.currentUser()
                let route = try DiscordRoute([.literal("applications"), .literal("@me")])
                let application = try await rest.decode(MessageRoundTrip.Application.self, method: .get, from: route)
                let guild = try await rest.guild(config.guild, withCounts: true)
                let channel = try await rest.channel(config.channel)
                try require(user.isBot == true && user.id.rawValue != 0 && application.id == expectedApplication
                    && application.bot.map { $0.id == user.id } != false && guild.id == config.guild
                    && channel.id == config.channel && channel.guildID == guild.id && channel.kind == .guildText,
                    "REST bot, application, guild, and configured text channel")
                let probe = try await bot.gateway.startProbe()
                var events = probe.events.makeAsyncIterator()
                guard let first = try await events.next(), case .ready(let ready) = first.payload else {
                    throw Failure(message: "Gateway did not deliver a typed READY.")
                }
                try require(first.droppedEvents(since: nil) == 0 && ready.user.id == user.id && ready.user.isBot == true
                    && ready.applicationID == expectedApplication && ready.guildIDs.contains(guild.id),
                    "Gateway READY bot and guild identity")
                print("Verified bot, configured application, test guild, text channel, and Gateway READY.")

                let scope = RoundTripScope(rest: rest, channel: channel.id, guild: guild.id, bot: user.id,
                                           application: expectedApplication)
                let marker = "silicord-m028-" + UUID().uuidString.lowercased()
                let cleanup = GuildResourceCleanup(scope: scope, reason: "Mission 028 / \(marker)")
                ledger.withLock { $0 = cleanup }
                var expected: [ExpectedEvent] = [.init(label: "GUILD_CREATE") {
                    guard case .guildCreate(.available(let snapshot)) = $0 else { return false }
                    return snapshot.guild.id == guild.id && snapshot.guild.name == guild.name
                }]
                try await verifyReads(guild, user: user, scope: scope)
                try await step("role lifecycle and bot role assignment") {
                    try await verifyRole(marker + "-role", scope: scope, cleanup: cleanup, events: &expected)
                }
                try await step("channel and thread lifecycle") {
                    try await verifyChannels(marker, guild: guild, scope: scope, cleanup: cleanup, events: &expected)
                }
                print("Checking typed Gateway events: \(expected.map(\.label).joined(separator: ", ")).")
                defer { if !expected.isEmpty { print("Unverified Gateway events: \(expected.map(\.label).joined(separator: ", ")).") } }
                var previous = first
                while !expected.isEmpty, let event = try await events.next() {
                    try require(event.sessionIndex == first.sessionIndex && event.droppedEvents(since: previous) == 0,
                                "uninterrupted Gateway stream")
                    previous = event
                    expected.removeAll { check in
                        guard check.matches(event.payload) else { return false }
                        print("Verified typed \(check.label).")
                        return true
                    }
                }
                try Task.checkCancellation()
                try require(expected.isEmpty, "all expected Gateway events")
            }
            verification = .success(())
        } catch {
            verification = .failure(error)
        }
        await bot.shutdown()
        if let cleanup = ledger.withLock({ $0 }) {
            let confirmation = await Task.detached {
                try await InteractionSmoke.within(.seconds(30)) { try await cleanup.finish() }
            }.result
            if case .failure = confirmation {
                for name in cleanup.entries.withLock({ $0.keys.sorted() }) { print("Unconfirmed resource: \(name)") }
                throw Failure(message: "Temporary resource cleanup was not confirmed.")
            }
            print("Cleanup confirmed: no tracked temporary channels, threads, forum posts, or roles remain.")
        } else {
            print("No mutations attempted; no cleanup needed.")
        }
        try verification.get()
    }

    private static func verifyReads(_ guild: DiscordGuild, user: DiscordUser, scope: RoundTripScope) async throws {
        let rest = scope.rest
        let memberships = try await rest.currentUserGuilds(limit: 200, withCounts: true)
        let preview = try await rest.guildPreview(guild.id)
        let member = try await rest.guildMember(user.id, in: guild.id)
        let channels = try await rest.guildChannels(guild.id)
        let roles = try await rest.guildRoles(guild.id)
        try require(memberships.contains { $0.id == guild.id } && preview.id == guild.id
            && member.user.id == user.id && channels.contains { $0.id == scope.channel }
            && roles.contains { $0.id.rawValue == guild.id.rawValue }, "guild and resource read scope")
        print("Verified guild with counts, current-user guilds, preview, bot membership, channels, and roles.")
        try await step("member search") {
            let members = try await rest.searchGuildMembers(in: guild.id, query: user.username, limit: 20)
            try require(members.contains { $0.user.id == user.id }, "member search found authenticated bot")
            print("Verified member search.")
        }
        try await step("member list") {
            let members = try await rest.guildMembers(in: guild.id, limit: 5)
            try require(!members.isEmpty, "first member page")
            print("Verified member listing.")
        }
        try await step("widget settings") {
            _ = try await rest.guildWidgetSettings(guild.id)
            print("Verified widget settings.")
        }
        if guild.widgetEnabled == true, guild.widgetChannelID == nil {
            try await step("public widget") {
                let widget = try await rest.guildWidget(guild.id)
                try require(widget.id == guild.id, "widget scope")
                print("Verified public widget without an invite channel.")
            }
        } else {
            print("Skipped public widget: disabled or configured to generate an invite.")
        }
        if guild.widgetEnabled == true {
            try await step("PNG widget") {
                let png = try await rest.guildWidgetImage(guild.id)
                try require(png.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]), "widget PNG signature")
                print("Verified PNG widget.")
            }
        } else {
            print("Skipped PNG widget: widget is disabled.")
        }
        if guild.features.contains(.vanityURL) {
            try await step("vanity metadata") {
                _ = try await rest.guildVanityURL(guild.id)
                print("Verified vanity metadata.")
            }
        } else {
            print("Skipped vanity metadata: feature is not enabled.")
        }
        if guild.features.contains(.community) {
            try await step("welcome screen") {
                _ = try await rest.guildWelcomeScreen(guild.id)
                print("Verified welcome screen.")
            }
            try await step("onboarding") {
                let onboarding = try await rest.guildOnboarding(guild.id)
                try require(onboarding.guildID == guild.id, "onboarding scope")
                print("Verified onboarding.")
            }
        } else {
            print("Skipped welcome screen and onboarding: guild is not a Community guild.")
        }
    }

    private static func verifyRole(
        _ name: String, scope: RoundTripScope, cleanup: GuildResourceCleanup, events: inout [ExpectedEvent]
    ) async throws {
        let rest = scope.rest
        let guild = scope.guild
        guard let zero = DiscordPermissionBits("0") else { throw Failure(message: "Invalid zero permission bits.") }
        var settings = DiscordGuildRoleSettings(name: .value(name))
        settings.permissions = .value(zero)
        let role = try await cleanup.create(name, kind: .role, using: {
            try await rest.createGuildRole(in: guild, with: settings, auditLogReason: cleanup.reason)
        }, ownedID: { $0.name == name && !$0.isManaged ? $0.id.rawValue : nil })
        try require(role.permissions == zero, "temporary role has zero permissions")
        events.append(.init(label: "GUILD_ROLE_CREATE") {
            guard case .guildRoleCreate(let event) = $0 else { return false }
            return event.guildID == guild && event.role.id == role.id && event.role.permissions == zero
        })
        let fetched = try await rest.guildRole(role.id, in: guild)
        try require(fetched.id == role.id && fetched.permissions == zero && fetched.name == name, "temporary role fetch")
        let edited = try await rest.modifyGuildRole(role.id, in: guild, with: .init(name: .value(name + "-edited")),
                                                   auditLogReason: cleanup.reason)
        try require(edited.id == role.id && edited.name == name + "-edited" && edited.permissions == zero, "role edit")
        events.append(.init(label: "GUILD_ROLE_UPDATE") {
            guard case .guildRoleUpdate(let event) = $0 else { return false }
            return event.guildID == guild && event.role.id == role.id && event.role.name == edited.name
        })
        print("Verified zero-permission role create, fetch, and edit.")
        try await step("temporary role assignment to the bot") {
            try await rest.addGuildMemberRole(role.id, to: scope.bot, in: guild, auditLogReason: cleanup.reason)
            let assigned = try await rest.guildMember(scope.bot, in: guild)
            try require(assigned.roles.contains(role.id), "temporary role assigned to the bot")
            events.append(.init(label: "GUILD_MEMBER_UPDATE / assigned role") {
                guard case .guildMemberUpdate(let event) = $0 else { return false }
                return event.guildID == guild && event.user.id == scope.bot && event.roles.contains(role.id)
            })
            try await rest.removeGuildMemberRole(role.id, from: scope.bot, in: guild, auditLogReason: cleanup.reason)
            let unassigned = try await rest.guildMember(scope.bot, in: guild)
            try require(!unassigned.roles.contains(role.id), "temporary role removed from the bot")
            events.append(.init(label: "GUILD_MEMBER_UPDATE / unassigned role") {
                guard case .guildMemberUpdate(let event) = $0 else { return false }
                return event.guildID == guild && event.user.id == scope.bot && !event.roles.contains(role.id)
            })
            print("Verified temporary role assignment and removal on the bot.")
        }
        try await cleanup.delete(name)
        events.append(.init(label: "GUILD_ROLE_DELETE") {
            guard case .guildRoleDelete(let event) = $0 else { return false }
            return event.guildID == guild && event.roleID == role.id
        })
        print("Verified role deletion and absence.")
    }

    private static func verifyChannels(
        _ marker: String, guild: DiscordGuild, scope: RoundTripScope, cleanup: GuildResourceCleanup,
        events: inout [ExpectedEvent]
    ) async throws {
        let rest = scope.rest
        let category = try await createChannel(marker + "-category", kind: .guildCategory, cleanup: cleanup, events: &events)
        let text = try await createChannel(marker + "-text", kind: .guildText, parent: category.id,
                                           cleanup: cleanup, events: &events)
        let peer = try await createChannel(marker + "-peer", kind: .guildText, parent: category.id,
                                           cleanup: cleanup, events: &events)
        let fetched = try await rest.channel(text.id)
        try require(fetched.id == text.id && fetched.name == text.name && fetched.guildID == guild.id, "channel fetch")
        var settings = DiscordGuildChannelSettings()
        settings.topic = .value(marker)
        let edited = try await rest.modifyChannel(text.id, with: .init(settings: settings), currentType: .guildText,
                                                  auditLogReason: cleanup.reason)
        try require(edited.id == text.id && edited.topic == marker, "channel edit")
        expectChannel(edited.id, guild: guild.id, name: "CHANNEL_UPDATE / topic", events: &events) {
            guard case .channelUpdate(let update) = $0, update.topic == marker else { return nil }
            return update
        }
        let initial = try await rest.guildChannels(guild.id)
        let textPosition = try position(text.id, in: initial)
        let peerPosition = try position(peer.id, in: initial)
        try require(textPosition != peerPosition, "distinct positions of temporary sibling channels")
        try await rest.modifyGuildChannelPositions(in: guild.id, with: [
            .init(id: text.id, position: .value(peerPosition)), .init(id: peer.id, position: .value(textPosition)),
        ], auditLogReason: cleanup.reason)
        let reordered = try await rest.guildChannels(guild.id)
        let textFirst = try position(text.id, in: reordered) < position(peer.id, in: reordered)
        try require(textFirst != (textPosition < peerPosition), "temporary sibling channel order swapped")
        print("Verified channel create, fetch, edit, and reorder within the temporary category.")
        try await step("thread lifecycle") {
            try await verifyThread(marker + "-thread", parent: text.id, cleanup: cleanup, events: &events)
        }
        try await step("forum lifecycle") {
            let forum = try await createChannel(marker + "-forum", kind: .guildForum, parent: category.id,
                                                cleanup: cleanup, events: &events)
            let name = marker + "-post"
            let post = try await cleanup.create(name, kind: .thread(parent: forum.id), using: {
                try await rest.createForumPost(in: forum.id, with: .init(thread: .init(name: name), content: marker),
                                               parentType: forum.kind, auditLogReason: cleanup.reason)
            }, ownedID: {
                cleanup.matches($0.channel, named: name, kind: .thread(parent: forum.id)) ? $0.channel.id.rawValue : nil
            })
            try require(post.message.channelID == post.channel.id && post.message.author.id == .user(scope.bot)
                && post.message.content == marker, "forum post initial message")
            expectThreadCreate(post.channel.id, parent: forum.id, events: &events)
            events.append(.init(label: "MESSAGE_CREATE / forum post") {
                guard case .messageCreate(let event) = $0 else { return false }
                return event.guildID == guild.id && event.message.id == post.message.id
                    && event.message.channelID == post.channel.id && event.message.author.id == .user(scope.bot)
            })
            try await deleteThread(name, id: post.channel.id, parent: forum.id, cleanup: cleanup, events: &events)
            try await deleteChannel(forum, cleanup: cleanup, events: &events)
            print("Verified forum channel and post lifecycle, including the initial message.")
        }
        for channel in [peer, text, category] {
            try await deleteChannel(channel, cleanup: cleanup, events: &events)
        }
        print("Verified temporary channel deletions and absence.")
    }

    private static func verifyThread(
        _ name: String, parent: ChannelID, cleanup: GuildResourceCleanup, events: inout [ExpectedEvent]
    ) async throws {
        let scope = cleanup.scope
        let rest = scope.rest
        let kind = GuildResourceCleanup.Kind.thread(parent: parent)
        let thread = try await cleanup.create(name, kind: kind, using: {
            try await rest.startThread(in: parent, kind: .publicThread, with: .init(name: name), parentType: .guildText,
                                       auditLogReason: cleanup.reason)
        }, ownedID: { cleanup.matches($0, named: name, kind: kind) ? $0.id.rawValue : nil })
        let id = thread.id
        expectThreadCreate(id, parent: parent, events: &events)
        let active = try await rest.activeGuildThreads(in: scope.guild)
        try require(active.threads.contains { $0.id == id }, "new thread in active list")
        let editedName = name + "-edited"
        let edited = try await rest.modifyThreadChannel(id, with: .init(name: editedName), auditLogReason: cleanup.reason)
        try require(edited.id == id && edited.name == editedName, "thread edit")
        events.append(.init(label: "THREAD_UPDATE / name") {
            guard case .threadUpdate(let event) = $0 else { return false }
            return event.id == id && event.name == editedName
        })
        print("Verified thread creation, active discovery, and edit.")
        try await step("thread membership") {
            // Creation can auto-join the bot. Leave first so a subsequent join causes a transition.
            if active.members.contains(where: { $0.threadID == id }) {
                try await rest.leaveThread(id)
            }
            try await rest.joinThread(id)
            let membership = try await rest.threadMember(scope.bot, in: id)
            try require(membership.threadID == id && membership.userID == scope.bot, "bot thread membership fetch")
            events.append(.init(label: "THREAD_MEMBERS_UPDATE / added bot") {
                guard case .threadMembersUpdate(let event) = $0 else { return false }
                return event.guildID == scope.guild && event.threadID == id
                    && event.addedMembers?.contains { $0.membership.userID == scope.bot } == true
            })
            try await rest.leaveThread(id)
            do {
                _ = try await rest.threadMember(scope.bot, in: id)
                throw Failure(message: "Bot thread membership still present after leave.")
            } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10007 {}
            events.append(.init(label: "THREAD_MEMBERS_UPDATE / removed bot") {
                guard case .threadMembersUpdate(let event) = $0 else { return false }
                return event.guildID == scope.guild && event.threadID == id && event.removedMemberIDs?.contains(scope.bot) == true
            })
            print("Verified thread join, membership lookup, and leave.")
        }
        var archive = DiscordThreadEdit()
        archive.archived = true
        let archived = try await rest.modifyThreadChannel(id, with: archive, auditLogReason: cleanup.reason)
        guard archived.id == id, case .thread(let details) = archived.details, details.metadata?.archived == true,
              let cursor = details.metadata?.archiveCursor else { throw Failure(message: "Archive response lacked thread metadata.") }
        let page = try await rest.publicArchivedThreads(in: parent, limit: 2)
        let earlier = try await rest.publicArchivedThreads(in: parent, before: cursor, limit: 2)
        try require(page.threads.contains { $0.id == id } && !earlier.threads.contains { $0.id == id }, "archive listing and cursor")
        events.append(.init(label: "THREAD_UPDATE / archived") {
            guard case .threadUpdate(let event) = $0, case .thread(let details) = event.details else { return false }
            return event.id == id && details.metadata?.archived == true
        })
        print("Verified archive mutation, discovery, and exact before cursor.")
        try await deleteThread(name, id: id, parent: parent, cleanup: cleanup, events: &events)
        print("Verified thread deletion and absence.")
    }

    private static func createChannel(
        _ name: String, kind: DiscordChannelType, parent: ChannelID? = nil, cleanup: GuildResourceCleanup,
        events: inout [ExpectedEvent]
    ) async throws -> DiscordChannel {
        var settings = DiscordGuildChannelSettings()
        if let parent { settings.parentID = .value(parent) }
        let resource = GuildResourceCleanup.Kind.channel(kind, parent: parent)
        let channel = try await cleanup.create(name, kind: resource, using: {
            try await cleanup.scope.rest.createGuildChannel(in: cleanup.scope.guild,
                with: .init(name: name, kind: .value(kind), settings: settings), auditLogReason: cleanup.reason)
        }, ownedID: { cleanup.matches($0, named: name, kind: resource) ? $0.id.rawValue : nil })
        expectChannel(channel.id, guild: cleanup.scope.guild, name: "CHANNEL_CREATE / \(kind.rawValue)", events: &events) {
            guard case .channelCreate(let created) = $0 else { return nil }
            return created
        }
        return channel
    }

    private static func deleteChannel(
        _ channel: DiscordChannel, cleanup: GuildResourceCleanup, events: inout [ExpectedEvent]
    ) async throws {
        guard let name = channel.name else { throw Failure(message: "Temporary channel lacked its marker.") }
        try await cleanup.delete(name)
        expectChannel(channel.id, guild: cleanup.scope.guild, name: "CHANNEL_DELETE / \(channel.kind.rawValue)", events: &events) {
            guard case .channelDelete(let deletion) = $0 else { return nil }
            return deletion
        }
    }

    private static func expectChannel(
        _ id: ChannelID, guild: GuildID, name: String, events: inout [ExpectedEvent],
        extracting: @escaping (DiscordGatewayEvent.Payload) -> DiscordChannel?
    ) {
        events.append(.init(label: name) {
            guard let channel = extracting($0) else { return false }
            return channel.id == id && channel.guildID == guild
        })
    }

    private static func expectThreadCreate(_ id: ChannelID, parent: ChannelID, events: inout [ExpectedEvent]) {
        events.append(.init(label: "THREAD_CREATE") {
            guard case .threadCreate(let event) = $0, case .thread(let details) = event.channel.details else { return false }
            return event.channel.id == id && details.parentID == parent && event.newlyCreated == true
        })
    }

    private static func deleteThread(
        _ name: String, id: ChannelID, parent: ChannelID, cleanup: GuildResourceCleanup, events: inout [ExpectedEvent]
    ) async throws {
        try await cleanup.delete(name)
        events.append(.init(label: "THREAD_DELETE") {
            guard case .threadDelete(let event) = $0 else { return false }
            return event.id == id && event.parentID == parent && event.guildID == cleanup.scope.guild
        })
    }

    private static func position(_ id: ChannelID, in channels: [DiscordChannel]) throws -> Int {
        guard case .guild(let details)? = channels.first(where: { $0.id == id })?.details, let value = details.position else {
            throw Failure(message: "Temporary channel had no position.")
        }
        return value
    }

    private static func step(_ name: String, _ operation: () async throws -> Void) async throws {
        do {
            try await operation()
        } catch let error as DiscordAPIError where error.statusCode == 403 {
            print("Skipped remaining \(name): \(error.description)")
        }
    }

    private static func require(_ condition: Bool, _ label: String) throws {
        guard condition else { throw Failure(message: "Mismatch: \(label).") }
    }
}
