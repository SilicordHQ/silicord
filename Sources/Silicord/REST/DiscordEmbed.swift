import Foundation

/// An embed received on a message. This type is not a request body.
public struct DiscordEmbed: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
    /// Footer text and its optional icon.
    public struct Footer: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let text: String
        public let iconURL: String?
        public let proxyIconURL: String?

        private enum CodingKeys: String, CodingKey {
            case text
            case iconURL = "icon_url"
            case proxyIconURL = "proxy_icon_url"
        }

        public var debugDescription: String { "DiscordEmbed.Footer" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// Media metadata supplied with an image, thumbnail, video, or audio embed.
    public struct Media: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        /// The source URL, when supplied. May be signed or refer to an attachment.
        public let url: String?
        /// The media proxy URL, when supplied.
        public let proxyURL: String?
        public let height: Int?
        public let width: Int?
        public let contentType: String?
        /// The ThumbHash preview, when supplied.
        public let placeholder: String?
        public let placeholderVersion: Int?
        /// Alternative text, when supplied.
        public let description: String?
        /// Raw media flag bits, including unknown bits.
        public let flags: UInt64?

        private enum CodingKeys: String, CodingKey {
            case url, height, width, placeholder, description, flags
            case proxyURL = "proxy_url"
            case contentType = "content_type"
            case placeholderVersion = "placeholder_version"
        }

        fileprivate func containsText(where matches: (String) -> Bool) -> Bool {
            [url, proxyURL, contentType, placeholder, description].contains { $0.map(matches) ?? false }
        }

        public var debugDescription: String { "DiscordEmbed.Media" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// The service that provided the embed.
    public struct Provider: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let name: String?
        public let url: String?

        public var debugDescription: String { "DiscordEmbed.Provider" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// The embed's author information, not the message author.
    public struct Author: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let name: String
        public let url: String?
        public let iconURL: String?
        public let proxyIconURL: String?

        private enum CodingKeys: String, CodingKey {
            case name, url
            case iconURL = "icon_url"
            case proxyIconURL = "proxy_icon_url"
        }

        public var debugDescription: String { "DiscordEmbed.Author" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    /// An entry in the embed's field list.
    public struct Field: Decodable, Equatable, Sendable, CustomDebugStringConvertible, CustomReflectable {
        public let name: String
        public let value: String
        public let isInline: Bool?

        private enum CodingKeys: String, CodingKey {
            case name, value
            case isInline = "inline"
        }

        public var debugDescription: String { "DiscordEmbed.Field" }
        public var customMirror: Mirror { Mirror(self, children: [:]) }
    }

    public let title: String?
    /// Discord's embed type, including unrecognized strings.
    public let type: String?
    public let description: String?
    public let url: String?
    public let timestamp: Date?
    /// The RGB color integer, when supplied.
    public let color: Int?
    public let footer: Footer?
    public let image: Media?
    public let thumbnail: Media?
    public let video: Media?
    public let audio: Media?
    public let provider: Provider?
    public let author: Author?
    public let fields: [Field]?
    /// Raw embed flag bits, including unknown bits.
    public let flags: UInt64?

    private enum CodingKeys: String, CodingKey {
        case title, type, description, url, timestamp, color, footer, image, thumbnail, video, audio
        case provider, author, fields, flags
    }

    /// Decodes the embed as received, including its optional ISO 8601 timestamp.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        title = try values.decodeIfPresent(String.self, forKey: .title)
        type = try values.decodeIfPresent(String.self, forKey: .type)
        description = try values.decodeIfPresent(String.self, forKey: .description)
        url = try values.decodeIfPresent(String.self, forKey: .url)
        timestamp = try values.decodeIfPresent(DiscordTimestamp.self, forKey: .timestamp)?.value
        color = try values.decodeIfPresent(Int.self, forKey: .color)
        footer = try values.decodeIfPresent(Footer.self, forKey: .footer)
        image = try values.decodeIfPresent(Media.self, forKey: .image)
        thumbnail = try values.decodeIfPresent(Media.self, forKey: .thumbnail)
        video = try values.decodeIfPresent(Media.self, forKey: .video)
        audio = try values.decodeIfPresent(Media.self, forKey: .audio)
        provider = try values.decodeIfPresent(Provider.self, forKey: .provider)
        author = try values.decodeIfPresent(Author.self, forKey: .author)
        fields = try values.decodeIfPresent([Field].self, forKey: .fields)
        flags = try values.decodeIfPresent(UInt64.self, forKey: .flags)
    }

    func containsText(where matches: (String) -> Bool) -> Bool {
        let text = [title, type, description, url, footer?.text, footer?.iconURL, footer?.proxyIconURL,
                    provider?.name, provider?.url, author?.name, author?.url, author?.iconURL, author?.proxyIconURL]
        return text.contains { $0.map(matches) ?? false }
            || [image, thumbnail, video, audio].contains { $0?.containsText(where: matches) ?? false }
            || fields?.contains { matches($0.name) || matches($0.value) } == true
    }

    /// A debug description that omits server-provided fields.
    public var debugDescription: String { "DiscordEmbed" }
    /// Reflection omits server-provided fields.
    public var customMirror: Mirror { Mirror(self, children: [:]) }
}
