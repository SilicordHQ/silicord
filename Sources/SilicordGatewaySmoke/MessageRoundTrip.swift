import Foundation
import Silicord
import SilicordSmokeSupport
import Synchronization

enum MessageRoundTrip {
    enum Failure: Error {
        case timeout, wrongScope, missingReady, invalidCreate, eventNotVerified, fetchMismatch, cleanupUnconfirmed

        var message: String {
            switch self {
            case .timeout: "A message round-trip deadline expired."
            case .wrongScope: "Discord did not confirm the configured bot, guild, and channel."
            case .missingReady: "The first Gateway connection did not deliver a usable READY."
            case .invalidCreate: "The create response did not identify this invocation's message."
            case .eventNotVerified: "MESSAGE_CREATE could not be verified on the original session."
            case .fetchMismatch: "The fetched message did not match the created message."
            case .cleanupUnconfirmed: "Cleanup failed or could not be confirmed. Check the configured test channel for a Silicord round-trip message."
            }
        }
    }

    private struct Owner: Sendable {
        let author: UserID
        var id: MessageID?
    }

    private struct Candidate: Decodable {
        struct Author: Decodable { let id: UserID }
        let id: MessageID
        let channelID: ChannelID
        let author: Author
        let webhookID: WebhookID?
        let content: String

        enum CodingKeys: String, CodingKey {
            case id, author, content
            case channelID = "channel_id"
            case webhookID = "webhook_id"
        }
    }

    static func run() async throws {
        let config = try SmokeConfiguration()
        let bot = try DiscordClient(botToken: config.token, intents: [.guildMessages])
        let content = "Silicord round-trip test \(UUID().uuidString)"
        let owner = Mutex<Owner?>(nil)
        let verification: Result<Void, any Error>
        do {
            try await within(.seconds(45)) {
                let identity = try await bot.rest.currentUser()
                let channel = try await bot.rest.channel(config.channel)
                guard identity.isBot == true, channel.id == config.channel, channel.guildID == config.guild else {
                    throw Failure.wrongScope
                }
                // Probe mode uses the normal driver but never dials a second socket.
                let probe = try await bot.gateway.startProbe()
                var events = probe.events.makeAsyncIterator()
                guard let readyEvent = try await events.next(), case .ready(let ready) = readyEvent.payload,
                      readyEvent.droppedEvents(since: nil) == 0 else { throw Failure.missingReady }
                guard ready.user.id == identity.id, ready.guildIDs.contains(config.guild) else { throw Failure.wrongScope }

                try Task.checkCancellation()
                owner.withLock { $0 = Owner(author: identity.id) }
                let created = try await bot.rest.createMessage(content, in: config.channel)
                guard matches(created, channel: config.channel, author: identity.id, content: content) else {
                    throw Failure.invalidCreate
                }
                owner.withLock { $0?.id = created.id }
                var previous = readyEvent
                var received = false
                while let event = try await events.next() {
                    guard event.sessionIndex == readyEvent.sessionIndex, event.droppedEvents(since: previous) == 0 else {
                        throw Failure.eventNotVerified
                    }
                    previous = event
                    if case .messageCreate(let dispatch) = event.payload, dispatch.message.id == created.id {
                        guard dispatch.guildID == config.guild, dispatch.mentionedUserIDs.isEmpty,
                              matches(dispatch.message, channel: config.channel, author: identity.id, content: content) else {
                            throw Failure.eventNotVerified
                        }
                        received = true
                        break
                    }
                }
                try Task.checkCancellation()
                guard received else { throw Failure.eventNotVerified }
                let fetched = try await bot.rest.message(created.id, in: config.channel)
                guard fetched.id == created.id,
                      matches(fetched, channel: config.channel, author: identity.id, content: content) else {
                    throw Failure.fetchMismatch
                }
            }
            verification = .success(())
        } catch {
            verification = .failure(error)
        }

        if let target = owner.withLock({ $0 }) {
            // Await exactly one independent cleanup task, even if the caller was cancelled.
            let cleanup = Task.detached {
                try await within(.seconds(12)) {
                    let id: MessageID
                    if let known = target.id {
                        id = known
                    } else {
                        id = try await recoverID(rest: bot.rest, channel: config.channel, author: target.author, content: content)
                    }
                    do {
                        try await bot.rest.deleteMessage(id, in: config.channel)
                    } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10008 {
                        // Discord confirms that this exact message is already absent.
                    }
                }
            }
            let result = await cleanup.result
            await bot.shutdown()
            guard case .success = result else { throw Failure.cleanupUnconfirmed }
            print("Cleanup confirmed: the message created by this run is absent.")
        } else {
            await bot.shutdown()
        }
        try verification.get()
        try Task.checkCancellation()
    }

    private static func matches(_ message: DiscordMessage, channel: ChannelID, author: UserID, content: String) -> Bool {
        message.id.rawValue != 0 && message.channelID == channel && message.author.id == .user(author)
            && message.content == content && !message.mentionsEveryone
    }

    // Recover only an exact, unique marker in the configured channel, authored by this bot.
    // This handles a POST whose response was lost or cancelled without issuing another POST.
    private static func recoverID(
        rest: DiscordRESTClient, channel: ChannelID, author: UserID, content: String
    ) async throws -> MessageID {
        let route = try DiscordRoute(
            [.literal("channels"), .majorParameter(channel.description), .literal("messages")],
            query: [URLQueryItem(name: "limit", value: "100")]
        )
        for attempt in 0..<2 {
            if attempt > 0 { try await ContinuousClock().sleep(for: .seconds(1)) }
            let candidates = try await rest.decode([Candidate].self, method: .get, from: route).filter {
                $0.id.rawValue != 0 && $0.channelID == channel && $0.author.id == author
                    && $0.webhookID == nil && $0.content == content
            }
            if candidates.count == 1, let candidate = candidates.first { return candidate.id }
            if !candidates.isEmpty { break }
        }
        throw Failure.cleanupUnconfirmed
    }

    private static func within(_ duration: Duration, _ operation: @escaping @Sendable () async throws -> Void) async throws {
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
