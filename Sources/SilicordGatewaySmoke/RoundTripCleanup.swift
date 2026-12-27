import Foundation
import Silicord
import Synchronization

struct RoundTripScope: Sendable {
    let rest: DiscordRESTClient
    let channel: ChannelID
    let guild: GuildID
    let bot: UserID
    let application: ApplicationID

    func matches(_ message: DiscordMessage, content: String) -> Bool {
        message.id.rawValue != 0 && message.channelID == channel && message.author.id == .user(bot)
            && message.content == content && !message.mentionsEveryone
    }

    enum EmojiOwner: String, CaseIterable, Sendable {
        case guild, application

        func list(in scope: RoundTripScope) async throws -> [DiscordCustomEmoji] {
            switch self {
            case .guild: try await scope.rest.guildEmojis(in: scope.guild)
            case .application: try await scope.rest.applicationEmojis(in: scope.application)
            }
        }

        func create(_ name: String, image: DiscordEmojiImage, in scope: RoundTripScope) async throws -> DiscordCustomEmoji {
            switch self {
            case .guild: try await scope.rest.createGuildEmoji(named: name, image: image, in: scope.guild)
            case .application: try await scope.rest.createApplicationEmoji(named: name, image: image, in: scope.application)
            }
        }

        func fetch(_ id: EmojiID, in scope: RoundTripScope) async throws -> DiscordCustomEmoji {
            switch self {
            case .guild: try await scope.rest.guildEmoji(id, in: scope.guild)
            case .application: try await scope.rest.applicationEmoji(id, in: scope.application)
            }
        }

        func rename(_ id: EmojiID, to name: String, in scope: RoundTripScope) async throws -> DiscordCustomEmoji {
            switch self {
            case .guild: try await scope.rest.modifyGuildEmoji(id, in: scope.guild, name: name, roles: .replace([]))
            case .application: try await scope.rest.modifyApplicationEmoji(id, in: scope.application, name: name)
            }
        }

        func delete(_ id: EmojiID, in scope: RoundTripScope) async throws {
            switch self {
            case .guild: try await scope.rest.deleteGuildEmoji(id, in: scope.guild)
            case .application: try await scope.rest.deleteApplicationEmoji(id, in: scope.application)
            }
        }
    }
}

struct RoundTripCleanup: Sendable {
    enum Creation<ID: Sendable>: Sendable {
        case pending
        case known(ID)
    }

    struct Emoji: Sendable {
        let name: String
        var creation: Creation<EmojiID>
    }

    let scope: RoundTripScope
    var messages: [String: Creation<MessageID>] = [:]
    var emojis: [RoundTripScope.EmojiOwner: Emoji] = [:]
    var pinAttempts: Set<MessageID> = []
    private var pinNotices: Set<MessageID> = []

    init(scope: RoundTripScope) {
        self.scope = scope
    }

    mutating func deletedMessages(_ ids: Set<MessageID>) {
        messages = messages.filter { _, creation in
            guard case .known(let id) = creation else { return true }
            return !ids.contains(id)
        }
    }

    private struct Candidate: Decodable {
        struct Author: Decodable { let id: UserID }
        struct Reference: Decodable {
            let messageID: MessageID?
            enum CodingKeys: String, CodingKey { case messageID = "message_id" }
        }

        let id: MessageID
        let channelID: ChannelID
        let author: Author
        let webhookID: WebhookID?
        let content: String
        let type: Int
        let reference: Reference?

        enum CodingKeys: String, CodingKey {
            case id, author, content, type
            case channelID = "channel_id"
            case webhookID = "webhook_id"
            case reference = "message_reference"
        }
    }

    func clean(ledger: borrowing Mutex<Self?>) async throws {
        // Discover pin notices before deleting any remaining target messages.
        // Both notices and lost create replies must match this invocation's scope and ownership.
        let recent = try? await candidatesIfNeeded()
        if let recent, let firstPinnedID = pinAttempts.min(by: { $0.rawValue < $1.rawValue }),
           recent.count < 100 || recent.contains(where: { $0.id.rawValue <= firstPinnedID.rawValue }) {
            let notices = recent.filter {
                $0.type == 6 && $0.reference?.messageID.map(pinAttempts.contains) == true
                    && $0.channelID == scope.channel && $0.author.id == scope.bot && $0.webhookID == nil
            }
            ledger.withLock {
                $0?.pinNotices = Set(notices.map(\.id))
                $0?.pinAttempts.removeAll()
            }
            for notice in notices where await deleteMessage(notice.id) {
                ledger.withLock { _ = $0?.pinNotices.remove(notice.id) }
            }
        }

        for (marker, creation) in messages {
            let id: MessageID
            switch creation {
            case .known(let known): id = known
            case .pending:
                let matches = recent?.filter {
                    $0.channelID == scope.channel && $0.author.id == scope.bot && $0.webhookID == nil && $0.content == marker
                }
                guard matches?.count == 1, let recovered = matches?.first?.id else { continue }
                id = recovered
            }
            if await deleteMessage(id) { ledger.withLock { $0?.messages[marker] = nil } }
        }

        for (owner, emoji) in emojis {
            let id: EmojiID
            switch emoji.creation {
            case .known(let known): id = known
            case .pending:
                let matches = try? await owner.list(in: scope).filter {
                    $0.name == emoji.name && $0.creator.map { $0.id == scope.bot } != false
                }
                guard matches?.count == 1, let recovered = matches?.first?.id else { continue }
                id = recovered
            }
            guard id.rawValue != 0 else { continue }
            do {
                try await owner.delete(id, in: scope)
            } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10014 {
                // Discord confirms this exact emoji is already absent.
            } catch {
                continue
            }
            ledger.withLock { $0?.emojis[owner] = nil }
        }
        guard ledger.withLock({ $0?.isEmpty == true }) else { throw MessageRoundTrip.Failure.cleanupUnconfirmed }
    }

    private var isEmpty: Bool {
        messages.isEmpty && emojis.isEmpty && pinAttempts.isEmpty && pinNotices.isEmpty
    }

    func reportUnconfirmed() {
        print("Cleanup unconfirmed: \(messages.count) message(s), \(emojis.count) emoji(s), " +
              "\(pinNotices.count) identified pin notice(s), \(pinAttempts.count) pin target(s) not checked for notices.")
        for marker in messages.keys.sorted() { print("Pending message marker: \(marker)") }
        for (owner, emoji) in emojis { print("Pending \(owner.rawValue) emoji marker: \(emoji.name)") }
    }

    private func candidatesIfNeeded() async throws -> [Candidate]? {
        let needsRecovery = messages.values.contains { if case .pending = $0 { true } else { false } }
        guard needsRecovery || !pinAttempts.isEmpty else { return nil }
        let route = try DiscordRoute(
            [.literal("channels"), .majorParameter(scope.channel.description), .literal("messages")],
            query: [URLQueryItem(name: "limit", value: "100")]
        )
        return try await scope.rest.decode([Candidate].self, method: .get, from: route)
    }

    private func deleteMessage(_ id: MessageID) async -> Bool {
        guard id.rawValue != 0 else { return false }
        do {
            try await scope.rest.deleteMessage(id, in: scope.channel)
        } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == 10008 {
            // Discord confirms this exact message is already absent.
        } catch {
            return false
        }
        return true
    }
}
