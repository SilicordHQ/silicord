import Foundation

/// An emoji to use in a message reaction route.
public enum DiscordReactionEmoji: Sendable {
    /// The original Unicode sequence. Do not percent-encode it first.
    case unicode(String)
    /// The custom emoji's name and Snowflake, without message markup.
    case custom(name: String, id: EmojiID)

    func pathComponent() throws -> DiscordRoute.Segment {
        switch self {
        case .unicode(let sequence):
            // Do not decode input: an escaped sequence must not become another path segment.
            guard sequence.utf8.contains(where: { $0 >= 0x80 }), !sequence.utf8.contains(0x25) else {
                throw DiscordEmojiRequestError.invalidReactionEmoji
            }
            return .parameter(sequence)
        case .custom(let name, let id):
            guard !name.isEmpty, name.utf8.allSatisfy(isEmojiNameByte) else {
                throw DiscordEmojiRequestError.invalidReactionEmoji
            }
            return .parameter("\(name):\(id)")
        }
    }
}

/// The reaction kind to list. Discord defaults to normal reactions.
public enum DiscordReactionType: Int, Sendable {
    /// An ordinary reaction.
    case normal = 0
    /// A burst (super) reaction.
    case burst = 1
}

/// A custom emoji owned by a guild or application.
public struct DiscordCustomEmoji: Decodable, Equatable, Sendable {
    /// The emoji's Snowflake.
    public let id: EmojiID
    /// The emoji's name.
    public let name: String
    /// The roles allowed to use the emoji, when supplied.
    public let roles: [RoleID]?
    /// The creator Discord discloses for this emoji, when supplied.
    public let creator: DiscordUser?
    /// Whether the emoji must be wrapped in colons, when supplied.
    public let requiresColons: Bool?
    /// Whether the emoji is managed, when supplied.
    public let isManaged: Bool?
    /// Whether the emoji is animated, when supplied.
    public let isAnimated: Bool?
    /// Whether the emoji can be used, when supplied.
    public let isAvailable: Bool?

    /// The name and ID formatted for use with the reaction endpoints.
    public var reactionEmoji: DiscordReactionEmoji { .custom(name: name, id: id) }

    private enum CodingKeys: String, CodingKey {
        case id, name, roles
        case creator = "user"
        case requiresColons = "require_colons"
        case isManaged = "managed"
        case isAnimated = "animated"
        case isAvailable = "available"
    }

    /// Decodes a guild or application emoji, preserving optional metadata.
    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        id = try fields.decode(EmojiID.self, forKey: .id)
        name = try fields.decode(String.self, forKey: .name)
        roles = try fields.decodeIfPresent([RoleID].self, forKey: .roles)
        requiresColons = try fields.decodeIfPresent(Bool.self, forKey: .requiresColons)
        isManaged = try fields.decodeIfPresent(Bool.self, forKey: .isManaged)
        isAnimated = try fields.decodeIfPresent(Bool.self, forKey: .isAnimated)
        isAvailable = try fields.decodeIfPresent(Bool.self, forKey: .isAvailable)
        if fields.contains(.creator), try !fields.decodeNil(forKey: .creator) {
            creator = try DiscordUser(
                from: fields.superDecoder(forKey: .creator), allowOmittedNullableFields: true
            )
        } else {
            creator = nil
        }
    }
}

/// Encoded file data for a custom emoji upload.
public struct DiscordEmojiImage: Encodable, Sendable {
    /// Image formats supported by Discord's emoji upload endpoints.
    public enum Format: String, Sendable {
        /// JPEG (image/jpeg).
        case jpeg = "image/jpeg"
        /// PNG (image/png).
        case png = "image/png"
        /// GIF (image/gif).
        case gif = "image/gif"
        /// WebP (image/webp).
        case webp = "image/webp"
        /// AVIF (image/avif).
        case avif = "image/avif"
    }

    /// The declared media format of the file.
    public let format: Format
    private let data: Data

    /// Creates an upload from the bytes of a 128×128 image in the given format.
    ///
    /// Rejects empty files and files larger than 256 KiB before base64 encoding.
    /// It does not inspect, resize, or transcode the image. Discord validates the file.
    public init(_ data: Data, format: Format) throws {
        guard (1...256 * 1_024).contains(data.count) else { throw DiscordEmojiRequestError.invalidImageSize }
        self.data = data
        self.format = format
    }

    /// Encodes a base64 data URI with the declared image media type.
    public func encode(to encoder: any Encoder) throws {
        var value = encoder.singleValueContainer()
        try value.encode("data:\(format.rawValue);base64,\(data.base64EncodedString())")
    }
}

/// A change to the roles allowed to use a guild emoji.
public enum DiscordGuildEmojiRoles: Sendable {
    /// Send an explicit JSON null for the role restriction.
    case null
    /// Send the complete role list. An empty list removes all restrictions.
    case replace([RoleID])
}

/// Local validation failures for emoji and reaction requests.
public enum DiscordEmojiRequestError: Error, Equatable, Sendable {
    /// Supply raw Unicode or a custom emoji name and ID, not an escaped path or markup.
    case invalidReactionEmoji
    /// The reacting users limit must be in 1...100.
    case invalidReactionLimit
    /// Emoji names need at least two ASCII letters, digits, or underscores.
    case invalidName
    /// Emoji image files must contain 1 to 262,144 bytes.
    case invalidImageSize
}

func validateEmojiName(_ name: String) throws {
    guard name.utf8.count >= 2, name.utf8.allSatisfy(isEmojiNameByte) else {
        throw DiscordEmojiRequestError.invalidName
    }
}

private func isEmojiNameByte(_ byte: UInt8) -> Bool {
    switch byte {
    case 0x30...0x39, 0x41...0x5A, 0x5F, 0x61...0x7A: true
    default: false
    }
}
