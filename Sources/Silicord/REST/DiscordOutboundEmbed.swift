import Foundation

/// A rich embed for an outgoing JSON payload, separate from received ``DiscordEmbed`` values.
public struct DiscordOutboundEmbed: Encodable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    public struct Footer: Encodable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let text: String
        /// An HTTP(S) URL or attachment reference.
        public let iconURL: String?

        public init(text: String, iconURL: String? = nil) {
            self.text = text
            self.iconURL = iconURL
        }

        private enum CodingKeys: String, CodingKey {
            case text
            case iconURL = "icon_url"
        }

        public var debugDescription: String { "DiscordOutboundEmbed.Footer" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    public struct Author: Encodable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let name: String
        /// The author's HTTP(S) link.
        public let url: String?
        /// An HTTP(S) URL or attachment reference.
        public let iconURL: String?

        public init(name: String, url: String? = nil, iconURL: String? = nil) {
            self.name = name
            self.url = url
            self.iconURL = iconURL
        }

        private enum CodingKeys: String, CodingKey {
            case name, url
            case iconURL = "icon_url"
        }

        public var debugDescription: String { "DiscordOutboundEmbed.Author" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    public struct Field: Encodable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let name: String
        public let value: String
        public let isInline: Bool?

        public init(name: String, value: String, isInline: Bool? = nil) {
            self.name = name
            self.value = value
            self.isInline = isInline
        }

        private enum CodingKeys: String, CodingKey {
            case name, value
            case isInline = "inline"
        }

        public var debugDescription: String { "DiscordOutboundEmbed.Field" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// An outbound embed value or embed array failed local validation.
    public enum ValidationError: Error, Equatable, Sendable {
        case titleTooLong
        case descriptionTooLong
        case footerTextTooLong
        case authorNameTooLong
        case tooManyFields
        /// The zero-based index of the overlong field name.
        case fieldNameTooLong(index: Int)
        /// The zero-based index of the overlong field value.
        case fieldValueTooLong(index: Int)
        case invalidTimestamp
        case invalidFooterIconURLScheme
        case invalidAuthorURLScheme
        case invalidAuthorIconURLScheme
        case invalidImageURLScheme
        case invalidThumbnailURLScheme
        case tooManyEmbeds
        case totalTextTooLong
    }

    public let title: String?
    public let description: String?
    public let url: String?
    public let timestamp: Date?
    /// The RGB color integer.
    public let color: Int?
    public let footer: Footer?
    /// An HTTP(S) URL or attachment reference.
    public let imageURL: String?
    /// An HTTP(S) URL or attachment reference.
    public let thumbnailURL: String?
    public let author: Author?
    public let fields: [Field]?

    private let textLength: Int

    /// Creates an embed, checking its sizes and the documented URL schemes.
    ///
    /// Lengths count Unicode scalars excluding leading and trailing whitespace.
    /// Encoding preserves the original text and field order. Discord still
    /// validates URL syntax and the overall message when the payload is sent.
    public init(
        title: String? = nil,
        description: String? = nil,
        url: String? = nil,
        timestamp: Date? = nil,
        color: Int? = nil,
        footer: Footer? = nil,
        imageURL: String? = nil,
        thumbnailURL: String? = nil,
        author: Author? = nil,
        fields: [Field]? = nil
    ) throws {
        if let timestamp, !timestamp.timeIntervalSinceReferenceDate.isFinite {
            throw ValidationError.invalidTimestamp
        }
        guard (fields?.count ?? 0) <= 25 else { throw ValidationError.tooManyFields }
        try Self.validateScheme(in: footer?.iconURL, allowsAttachments: true, error: .invalidFooterIconURLScheme)
        try Self.validateScheme(in: author?.url, allowsAttachments: false, error: .invalidAuthorURLScheme)
        try Self.validateScheme(in: author?.iconURL, allowsAttachments: true, error: .invalidAuthorIconURLScheme)
        try Self.validateScheme(in: imageURL, allowsAttachments: true, error: .invalidImageURLScheme)
        try Self.validateScheme(in: thumbnailURL, allowsAttachments: true, error: .invalidThumbnailURLScheme)

        var length = try Self.textLength(of: title, limit: 256, error: .titleTooLong)
        length += try Self.textLength(of: description, limit: 4_096, error: .descriptionTooLong)
        length += try Self.textLength(of: footer?.text, limit: 2_048, error: .footerTextTooLong)
        length += try Self.textLength(of: author?.name, limit: 256, error: .authorNameTooLong)
        for (index, field) in (fields ?? []).enumerated() {
            length += try Self.textLength(of: field.name, limit: 256, error: .fieldNameTooLong(index: index))
            length += try Self.textLength(of: field.value, limit: 1_024, error: .fieldValueTooLong(index: index))
        }
        guard length <= 6_000 else { throw ValidationError.totalTextTooLong }

        self.title = title
        self.description = description
        self.url = url
        self.timestamp = timestamp
        self.color = color
        self.footer = footer
        self.imageURL = imageURL
        self.thumbnailURL = thumbnailURL
        self.author = author
        self.fields = fields
        textLength = length
    }

    /// Checks the complete embed array for a message before encoding it.
    ///
    /// A message can contain up to 10 embeds with at most 6,000 combined text
    /// characters. Encoding embeds individually does not check these shared limits.
    public static func validate(_ embeds: [Self]) throws {
        guard embeds.count <= 10 else { throw ValidationError.tooManyEmbeds }
        guard embeds.reduce(0, { $0 + $1.textLength }) <= 6_000 else {
            throw ValidationError.totalTextTooLong
        }
    }

    private static func textLength(of text: String?, limit: Int, error: ValidationError) throws -> Int {
        guard let text else { return 0 }
        var scalars = text.unicodeScalars.drop(while: \.properties.isWhitespace)
        while scalars.last?.properties.isWhitespace == true {
            scalars = scalars.dropLast()
        }
        let length = scalars.prefix(limit + 1).count
        guard length <= limit else { throw error }
        return length
    }

    private static func validateScheme(in url: String?, allowsAttachments: Bool, error: ValidationError) throws {
        guard let url else { return }
        guard let separator = url.firstIndex(of: ":") else { throw error }
        let scheme = url[..<separator].lowercased()
        guard scheme == "http" || scheme == "https" || (allowsAttachments && scheme == "attachment") else {
            throw error
        }
    }

    private enum CodingKeys: String, CodingKey {
        case title, description, url, timestamp, color, footer, image, thumbnail, author, fields
    }

    private struct Media: Encodable {
        let url: String
    }

    /// Encodes Discord's rich embed object, with timestamps as ISO 8601 UTC strings to millisecond precision.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(title, forKey: .title)
        try values.encodeIfPresent(description, forKey: .description)
        try values.encodeIfPresent(url, forKey: .url)
        if let timestamp {
            let format = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
            try values.encode(timestamp.formatted(format), forKey: .timestamp)
        }
        try values.encodeIfPresent(color, forKey: .color)
        try values.encodeIfPresent(footer, forKey: .footer)
        try values.encodeIfPresent(imageURL.map(Media.init(url:)), forKey: .image)
        try values.encodeIfPresent(thumbnailURL.map(Media.init(url:)), forKey: .thumbnail)
        try values.encodeIfPresent(author, forKey: .author)
        try values.encodeIfPresent(fields, forKey: .fields)
    }

    public var debugDescription: String { "DiscordOutboundEmbed" }
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}
