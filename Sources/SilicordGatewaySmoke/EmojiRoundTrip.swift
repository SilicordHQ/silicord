import CoreGraphics
import Foundation
import ImageIO
import Silicord
import Synchronization
import UniformTypeIdentifiers

extension MessageRoundTrip {
    static func verifyEmojis(
        _ scope: RoundTripScope, ledger: borrowing Mutex<RoundTripCleanup?>, events: inout Events
    ) async throws {
        let image = try emojiFixture()
        for owner in RoundTripScope.EmojiOwner.allCases {
            let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(23).lowercased()
            let name = "sc_\(suffix)"
            let renamed = name + "_edit"
            let label = "\(owner.rawValue) emoji"
            guard try await available("\(label) operations", {
                let original = try await owner.list(in: scope)
                guard !original.contains(where: { $0.name == name || $0.name == renamed }) else {
                    throw Failure.mismatch("emoji test name already exists")
                }
            }) else { continue }

            var created: DiscordCustomEmoji?
            guard try await available("\(label) mutation and events", capacityCode: 30008, {
                ledger.withLock { $0?.emojis[owner] = .init(name: name, creation: .pending) }
                do {
                    created = try await owner.create(name, image: image, in: scope)
                } catch let error as DiscordAPIError where definitelyRejected(error) {
                    ledger.withLock { $0?.emojis[owner] = nil }
                    throw error
                }
            }), let created else { continue }
            guard created.id.rawValue != 0, created.name == name,
                  created.creator.map({ $0.id == scope.bot }) != false else {
                throw Failure.mismatch("\(label) create ownership")
            }
            let id = created.id
            ledger.withLock { $0?.emojis[owner]?.creation = .known(id) }
            if owner == .guild { try await expectEmoji(scope.guild, events: &events, id: id, name: name) }
            let fetched = try await owner.fetch(id, in: scope)
            guard fetched.id == id, fetched.name == name else { throw Failure.mismatch("\(label) fetch") }

            if try await available("\(label) rename", {
                let edited = try await owner.rename(id, to: renamed, in: scope)
                guard edited.id == id, edited.name == renamed else { throw Failure.mismatch("\(label) rename") }
            }) {
                if owner == .guild { try await expectEmoji(scope.guild, events: &events, id: id, name: renamed) }
                let list = try await owner.list(in: scope)
                guard list.contains(where: { $0.id == id && $0.name == renamed }) else {
                    throw Failure.mismatch("\(label) list after rename")
                }
                print("Verified \(label) rename and listing.")
            }

            if try await available("\(label) deletion", { try await owner.delete(id, in: scope) }) {
                ledger.withLock { $0?.emojis[owner] = nil }
                if owner == .guild { try await expectEmoji(scope.guild, events: &events, id: id, name: nil) }
                let list = try await owner.list(in: scope)
                guard !list.contains(where: { $0.id == id }) else { throw Failure.mismatch("\(label) still listed") }
                print("Verified \(label) deletion and absence from the list.")
            }
            print("Verified \(label) creation and fetch" +
                  (owner == .guild ? ", with GUILD_EMOJIS_UPDATE for completed mutations." : "."))
        }
    }

    private static func expectEmoji(
        _ guild: GuildID, events: inout Events, id: EmojiID, name: String?
    ) async throws {
        try await events.expect("GUILD_EMOJIS_UPDATE") {
            guard case .guildEmojisUpdate(let update) = $0, update.guildID == guild else { return false }
            return update.emojis.first(where: { $0.id == id })?.name == name
        }
    }

    // Generate an original, valid 128x128 PNG using system frameworks.
    private static func emojiFixture() throws -> DiscordEmojiImage {
        guard let canvas = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw Failure.mismatch("emoji fixture context")
        }
        canvas.setFillColor(red: 0.10, green: 0.18, blue: 0.63, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        canvas.setFillColor(red: 0.55, green: 0.87, blue: 0.92, alpha: 1)
        canvas.fillEllipse(in: CGRect(x: 26, y: 26, width: 76, height: 76))
        let bytes = NSMutableData()
        guard let image = canvas.makeImage(),
              let writer = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw Failure.mismatch("emoji fixture encoder")
        }
        CGImageDestinationAddImage(writer, image, nil)
        guard CGImageDestinationFinalize(writer) else { throw Failure.mismatch("emoji fixture encoding") }
        return try DiscordEmojiImage(bytes as Data, format: .png)
    }
}
