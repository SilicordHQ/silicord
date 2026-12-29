import Silicord
import Synchronization

final class GuildResourceCleanup: Sendable {
    enum Kind: Sendable {
        case channel(DiscordChannelType, parent: ChannelID?)
        case thread(parent: ChannelID)
        case role
    }

    struct Entry: Sendable {
        let kind: Kind
        var id: UInt64?
    }

    let scope: RoundTripScope
    let reason: String
    let entries = Mutex<[String: Entry]>([:])

    init(scope: RoundTripScope, reason: String) {
        self.scope = scope
        self.reason = reason
    }

    func create<Value>(
        _ name: String, kind: Kind, using operation: () async throws -> Value, ownedID: (Value) -> UInt64?
    ) async throws -> Value {
        entries.withLock { $0[name] = Entry(kind: kind) }
        let value: Value
        do {
            value = try await operation()
        } catch let error as DiscordAPIError where MessageRoundTrip.definitelyRejected(error) {
            entries.withLock { $0[name] = nil }
            throw error
        }
        guard let id = ownedID(value), id != 0 else {
            throw GuildResourceSmoke.Failure(message: "Create response did not confirm ownership of \(name).")
        }
        entries.withLock { $0[name]?.id = id }
        return value
    }

    func matches(_ channel: DiscordChannel, named name: String, kind: Kind) -> Bool {
        guard channel.name == name, channel.guildID == nil || channel.guildID == scope.guild else { return false }
        switch (kind, channel.details) {
        case (.channel(let type, let parent), .guild(let details)):
            return channel.kind == type && details.parentID == parent
        case (.thread(let parent), .thread(let details)):
            return details.parentID == parent && details.ownerID == scope.bot
        default:
            return false
        }
    }

    func delete(_ name: String, verifyResponse: Bool = true) async throws {
        guard let entry = entries.withLock({ $0[name] }) else { return }
        let id: UInt64
        if let known = entry.id {
            id = known
        } else {
            id = try await recover(name, kind: entry.kind)
            entries.withLock { $0[name]?.id = id }
        }

        let response: Result<Void, any Error>
        do {
            switch entry.kind {
            case .thread, .channel:
                let deleted = try await scope.rest.deleteChannel(.init(rawValue: id), auditLogReason: reason)
                guard deleted.id.rawValue == id else {
                    throw GuildResourceSmoke.Failure(message: "Delete returned a different channel ID.")
                }
            case .role:
                try await scope.rest.deleteGuildRole(.init(rawValue: id), in: scope.guild, auditLogReason: reason)
            }
            response = .success(())
        } catch {
            try Task.checkCancellation()
            response = .failure(error)
        }
        do {
            switch entry.kind {
            case .thread, .channel:
                _ = try await scope.rest.channel(.init(rawValue: id))
            case .role:
                _ = try await scope.rest.guildRole(.init(rawValue: id), in: scope.guild)
            }
        } catch let error as DiscordAPIError where error.statusCode == 404 && error.code == unknownCode(entry.kind) {
            entries.withLock { $0[name] = nil }
            if verifyResponse { try response.get() }
            return
        }
        throw GuildResourceSmoke.Failure(message: "Deletion of \(name) could not be confirmed.")
    }

    func finish() async throws {
        // Children are checked before their parent; a missing child must not be inferred from a missing parent.
        let pending = entries.withLock { $0.sorted { priority($0.value.kind) < priority($1.value.kind) } }
        for (name, _) in pending {
            try Task.checkCancellation()
            do {
                try await delete(name, verifyResponse: false)
            } catch {
                print("Cleanup could not confirm \(name).")
            }
        }
        guard entries.withLock({ $0.isEmpty }) else {
            throw GuildResourceSmoke.Failure(message: "At least one temporary resource has unconfirmed cleanup.")
        }
    }

    private func recover(_ name: String, kind: Kind) async throws -> UInt64 {
        let matches: [UInt64]
        switch kind {
        case .channel:
            matches = try await scope.rest.guildChannels(scope.guild).filter {
                self.matches($0, named: name, kind: kind)
            }.map { $0.id.rawValue }
        case .thread:
            // An ambiguous create is still active: no later edit runs without a confirmed ID.
            matches = try await scope.rest.activeGuildThreads(in: scope.guild).threads.filter {
                self.matches($0, named: name, kind: kind)
            }.map { $0.id.rawValue }
        case .role:
            matches = try await scope.rest.guildRoles(scope.guild).filter {
                $0.name == name && !$0.isManaged && $0.permissions.description == "0"
            }.map { $0.id.rawValue }
        }
        guard matches.count == 1, let id = matches.first, id != 0 else {
            throw GuildResourceSmoke.Failure(message: "An ambiguous create could not be resolved by one scoped exact match.")
        }
        print("Recovered an ambiguous create by exact marker: \(name).")
        return id
    }

    private func priority(_ kind: Kind) -> Int {
        switch kind {
        case .thread: 0
        case .channel(let type, _): type == .guildCategory ? 2 : 1
        case .role: 1
        }
    }

    private func unknownCode(_ kind: Kind) -> Int {
        switch kind {
        case .role: 10011
        case .channel, .thread: 10003
        }
    }
}
