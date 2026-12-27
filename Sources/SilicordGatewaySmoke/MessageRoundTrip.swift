import Foundation
import Silicord
import SilicordSmokeSupport
import Synchronization

enum MessageRoundTrip {
    enum Failure: Error {
        case timeout, wrongScope, missingReady, streamInterrupted, mismatch(String), cleanupUnconfirmed

        var message: String {
            switch self {
            case .timeout: "The integration deadline expired."
            case .wrongScope: "Discord did not confirm the dedicated bot, application, guild, and text channel."
            case .missingReady: "The first Gateway connection did not deliver a usable READY."
            case .streamInterrupted: "The original Gateway stream ended or lost events."
            case .mismatch(let check): "Integration verification failed: \(check)."
            case .cleanupUnconfirmed: "Some integration cleanup could not be confirmed."
            }
        }
    }

    struct Events {
        var iterator: AsyncThrowingStream<DiscordGatewayEvent, any Error>.Iterator
        var previous: DiscordGatewayEvent

        mutating func expect(_ name: String, matching: (DiscordGatewayEvent.Payload) -> Bool) async throws {
            while let event = try await iterator.next() {
                guard event.sessionIndex == previous.sessionIndex, event.droppedEvents(since: previous) == 0 else {
                    throw Failure.streamInterrupted
                }
                previous = event
                if event.name == name && matching(event.payload) { return }
            }
            try Task.checkCancellation()
            throw Failure.mismatch(name)
        }
    }

    struct Application: Decodable {
        let id: ApplicationID
        let bot: Bot?
        struct Bot: Decodable { let id: UserID }
    }

    static func run() async throws {
        let config = try SmokeConfiguration()
        let bot = try DiscordClient(botToken: config.token, intents: [
            .guilds, .guildMessages, .guildMessageReactions, .guildExpressions,
        ])
        let ledger = Mutex<RoundTripCleanup?>(nil)
        let verification: Result<Void, any Error>
        do {
            try await within(.seconds(90)) {
                let identity = try await bot.rest.currentUser()
                let route = try DiscordRoute([.literal("applications"), .literal("@me")])
                let application = try await bot.rest.decode(Application.self, method: .get, from: route)
                let channel = try await bot.rest.channel(config.channel)
                guard identity.isBot == true, identity.id.rawValue != 0, application.id.rawValue != 0,
                      application.bot.map({ $0.id == identity.id }) != false,
                      channel.id == config.channel, channel.guildID == config.guild, channel.type == 0 else {
                    throw Failure.wrongScope
                }

                // Probe mode uses the normal driver but never opens a replacement socket.
                let probe = try await bot.gateway.startProbe()
                var iterator = probe.events.makeAsyncIterator()
                guard let first = try await iterator.next(), case .ready(let ready) = first.payload,
                      first.droppedEvents(since: nil) == 0 else { throw Failure.missingReady }
                guard ready.user.id == identity.id, ready.user.isBot == true,
                      ready.applicationID == application.id, ready.guildIDs.contains(config.guild) else {
                    throw Failure.wrongScope
                }
                let scope = RoundTripScope(rest: bot.rest, channel: channel.id, guild: config.guild,
                                           bot: identity.id, application: application.id)
                ledger.withLock { $0 = RoundTripCleanup(scope: scope) }
                print("Verified dedicated REST bot, application, guild/channel scope, and Gateway READY.")

                var events = Events(iterator: iterator, previous: first)
                try await verifyMessages(scope, ledger: ledger, events: &events)
                try await verifyEmojis(scope, ledger: ledger, events: &events)
            }
            verification = .success(())
        } catch {
            verification = .failure(error)
        }

        await bot.shutdown()
        let cleanup = Task.detached {
            try await within(.seconds(20)) {
                guard let pending = ledger.withLock({ $0 }) else { return }
                try await pending.clean(ledger: ledger)
            }
        }
        if case .failure = await cleanup.result {
            ledger.withLock { $0?.reportUnconfirmed() }
            throw Failure.cleanupUnconfirmed
        }
        if ledger.withLock({ $0 != nil }) {
            print("Cleanup confirmed: no tracked messages or emojis remain.")
        } else {
            print("No mutations attempted; no cleanup needed.")
        }
        try verification.get()
        try Task.checkCancellation()
    }

    private static func verifyMessages(
        _ scope: RoundTripScope, ledger: borrowing Mutex<RoundTripCleanup?>, events: inout Events
    ) async throws {
        let marker = "Silicord integration \(UUID().uuidString)"
        let first = try await createMessage(marker + " 1", scope, ledger: ledger, events: &events)
        let second = try await createMessage(marker + " 2", scope, ledger: ledger, events: &events)
        let third = try await createMessage(marker + " 3", scope, ledger: ledger, events: &events)
        let fetched = try await scope.rest.message(third, in: scope.channel)
        let history = try await scope.rest.messages(in: scope.channel, cursor: .before(third), limit: 20)
        guard fetched.id == third, scope.matches(fetched, content: marker + " 3"),
              history.contains(where: { $0.id == first }), history.contains(where: { $0.id == second }),
              history.allSatisfy({ $0.id.rawValue < third.rawValue && $0.channelID == scope.channel }) else {
            throw Failure.mismatch("message fetch and history pagination")
        }
        print("Verified message creation, MESSAGE_CREATE, fetch, and before-cursor history.")

        let content = marker + " edited"
        let edited = try await scope.rest.editMessage(third, in: scope.channel, with: .init(content: .value(content)))
        guard edited.id == third, scope.matches(edited, content: content) else { throw Failure.mismatch("message edit") }
        try await events.expect("MESSAGE_UPDATE") {
            guard case .messageUpdate(let update) = $0 else { return false }
            return update.id == third && update.channelID == scope.channel && update.guildID == scope.guild
                && update.content == content
        }
        print("Verified message editing and MESSAGE_UPDATE.")

        if try await available("Unicode reactions", {
            try await scope.rest.createReaction(.unicode("🔥"), to: third, in: scope.channel)
        }) {
            try await verifyReaction(scope, message: third, events: &events)
        }
        try await verifyPins(scope, messages: (first, second), ledger: ledger, events: &events)

        try await scope.rest.deleteMessage(third, in: scope.channel)
        ledger.withLock { $0?.deletedMessages([third]) }
        try await events.expect("MESSAGE_DELETE") {
            guard case .messageDelete(let deletion) = $0 else { return false }
            return deletion.id == third && deletion.channelID == scope.channel && deletion.guildID == scope.guild
        }
        print("Verified single deletion and MESSAGE_DELETE.")
        let bulk = Set([first, second])
        if try await available("bulk deletion and MESSAGE_DELETE_BULK", {
            try await scope.rest.bulkDeleteMessages([first, second], in: scope.channel)
        }) {
            ledger.withLock { $0?.deletedMessages(bulk) }
            try await events.expect("MESSAGE_DELETE_BULK") {
                guard case .messageDeleteBulk(let deletion) = $0 else { return false }
                return deletion.ids.count == bulk.count && Set(deletion.ids) == bulk
                    && deletion.channelID == scope.channel && deletion.guildID == scope.guild
            }
            print("Verified bulk deletion and MESSAGE_DELETE_BULK.")
        }
    }

    private static func createMessage(
        _ marker: String, _ scope: RoundTripScope, ledger: borrowing Mutex<RoundTripCleanup?>, events: inout Events
    ) async throws -> MessageID {
        ledger.withLock { $0?.messages[marker] = .pending }
        let created: DiscordMessage
        do {
            created = try await scope.rest.createMessage(marker, in: scope.channel)
        } catch let error as DiscordAPIError where definitelyRejected(error) {
            ledger.withLock { $0?.messages[marker] = nil }
            throw error
        }
        guard scope.matches(created, content: marker) else { throw Failure.mismatch("create response ownership") }
        ledger.withLock { $0?.messages[marker] = .known(created.id) }
        try await events.expect("MESSAGE_CREATE") {
            guard case .messageCreate(let event) = $0 else { return false }
            return event.message.id == created.id && event.guildID == scope.guild && event.mentionedUserIDs.isEmpty
                && scope.matches(event.message, content: marker)
        }
        return created.id
    }

    private static func verifyReaction(
        _ scope: RoundTripScope, message: MessageID, events: inout Events
    ) async throws {
        try await events.expect("MESSAGE_REACTION_ADD") {
            guard case .messageReactionAdd(let add) = $0 else { return false }
            return add.messageID == message && add.channelID == scope.channel && add.guildID == scope.guild
                && add.userID == scope.bot && add.emoji.id == nil && add.emoji.name == "🔥"
                && add.reactionType == .normal && !add.burst
        }
        let emoji = DiscordReactionEmoji.unicode("🔥")
        let users = try await scope.rest.reactionUsers(for: emoji, on: message, in: scope.channel, type: .normal, limit: 10)
        guard users.contains(where: { $0.id == scope.bot }) else { throw Failure.mismatch("reacting-user list") }
        try await scope.rest.deleteOwnReaction(emoji, from: message, in: scope.channel)
        try await events.expect("MESSAGE_REACTION_REMOVE") {
            guard case .messageReactionRemove(let removal) = $0 else { return false }
            return removal.messageID == message && removal.channelID == scope.channel && removal.guildID == scope.guild
                && removal.userID == scope.bot && removal.emoji.id == nil && removal.emoji.name == "🔥"
                && removal.reactionType == .normal && !removal.burst
        }
        print("Verified Unicode reaction creation, user listing, removal, and both reaction events.")
    }

    private static func verifyPins(
        _ scope: RoundTripScope, messages: (MessageID, MessageID), ledger: borrowing Mutex<RoundTripCleanup?>, events: inout Events
    ) async throws {
        for id in [messages.0, messages.1] {
            ledger.withLock { _ = $0?.pinAttempts.insert(id) }
            guard try await available("pinning and pagination", capacityCode: 30003, {
                try await scope.rest.pinMessage(id, in: scope.channel)
            }) else {
                ledger.withLock { _ = $0?.pinAttempts.remove(id) }
                return
            }
            try await expectPins(scope, events: &events) {
                $0 != .null
            }
        }
        let first = try await scope.rest.pinnedMessages(in: scope.channel, limit: 1)
        guard first.items.map(\.message.id) == [messages.1], let before = first.nextCursor else {
            throw Failure.mismatch("first pin page and cursor")
        }
        let second = try await scope.rest.pinnedMessages(in: scope.channel, before: before, limit: 1)
        guard second.items.map(\.message.id) == [messages.0], let remaining = second.items.first?.pinnedAt.date,
              remaining < before.date else { throw Failure.mismatch("second pin page") }

        try await scope.rest.unpinMessage(messages.1, in: scope.channel)
        try await expectPins(scope, events: &events) { $0 == .omitted || $0 == .value(remaining) }
        try await scope.rest.unpinMessage(messages.0, in: scope.channel)
        try await expectPins(scope, events: &events) { $0 != .value(remaining) }
        let after = try await scope.rest.pinnedMessages(in: scope.channel, limit: 1)
        guard after.items.allSatisfy({ $0.message.id != messages.0 && $0.message.id != messages.1 }) else {
            throw Failure.mismatch("unpin")
        }
        print("Verified pinning, two pin pages, unpinning, and CHANNEL_PINS_UPDATE.")
    }

    private static func expectPins(
        _ scope: RoundTripScope, events: inout Events, timestamp: (DiscordGatewayField<Date>) -> Bool
    ) async throws {
        try await events.expect("CHANNEL_PINS_UPDATE") {
            guard case .channelPinsUpdate(let pins) = $0 else { return false }
            return pins.channelID == scope.channel && (pins.guildID == nil || pins.guildID == scope.guild)
                && timestamp(pins.lastPinTimestamp)
        }
    }

    // Skip only explicit scope or quota denials, not transient failures or schema mismatches.
    static func available(_ step: String, capacityCode: Int? = nil, _ operation: () async throws -> Void) async throws -> Bool {
        do {
            try await operation()
            return true
        } catch let error as DiscordAPIError where
            (error.statusCode == 403 && (error.code == 50001 || error.code == 50013))
            || (error.statusCode == 400 && capacityCode != nil && error.code == capacityCode) {
            print("Skipped \(step): \(error.description)")
            return false
        }
    }

    static func definitelyRejected(_ error: DiscordAPIError) -> Bool {
        [400, 401, 403, 404, 429].contains(error.statusCode)
    }

    private static func within(
        _ duration: Duration, _ operation: @escaping @Sendable () async throws -> Void
    ) async throws {
        let deadline = ContinuousClock().now.advanced(by: duration)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask(operation: operation)
            group.addTask {
                try await ContinuousClock().sleep(until: deadline)
                throw Failure.timeout
            }
            defer { group.cancelAll() }
            try await group.next()
        }
    }
}
