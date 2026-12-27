import Foundation

/// An HTTP method used by the Discord REST API.
public enum DiscordHTTPMethod: String, Sendable {
    /// Retrieves a resource.
    case get = "GET"
    /// Submits data or creates a resource.
    case post = "POST"
    /// Replaces or adds a resource at a known URL.
    case put = "PUT"
    /// Partially updates a resource.
    case patch = "PATCH"
    /// Removes a resource.
    case delete = "DELETE"
}

/// A relative Discord API route with a rate-limit template and optional query items.
///
/// Use literals for fixed path components and parameters for varying components.
/// Mark top-level channel, guild, and webhook IDs as major parameters so Discord's
/// independent resource limits are scheduled separately. Do not put credentials in a route.
public struct DiscordRoute: Sendable {
    /// A single unescaped path component.
    public enum Segment: Sendable {
        /// A fixed component, such as `"channels"` or `"messages"`.
        case literal(String)
        /// A varying component that does not partition a shared bucket, such as a message ID.
        case parameter(String)
        /// A varying component that partitions a shared bucket, such as a channel ID.
        case majorParameter(String)
    }

    let url: URL
    let template: [TemplateSegment]
    let major: [String]

    enum TemplateSegment: Hashable, Sendable {
        case literal(String)
        case parameter
        case majorParameter
    }

    /// Builds a route from unescaped path components and query items.
    ///
    /// Throws for missing or unsafe path components, including traversal components,
    /// path separators, and control characters. The host and API version are fixed.
    public init(_ path: [Segment], query: [URLQueryItem] = []) throws {
        try self.init(path, query: query, allowingEmojiFormatScalars: false)
    }

    init(_ path: [Segment], query: [URLQueryItem], allowingEmojiFormatScalars: Bool) throws {
        guard !path.isEmpty else { throw DiscordRESTError.invalidRoute }

        var template: [TemplateSegment] = []
        var major: [String] = []
        var encoded: [String] = []
        for segment in path {
            let value: String
            switch segment {
            case .literal(let literal):
                value = literal
                template.append(.literal(literal))
            case .parameter(let parameter):
                value = parameter
                template.append(.parameter)
            case .majorParameter(let parameter):
                value = parameter
                template.append(.majorParameter)
                major.append(parameter)
            }

            guard let component = Self.encodePathComponent(value, allowingEmojiFormatScalars: allowingEmojiFormatScalars)
            else { throw DiscordRESTError.invalidRoute }
            encoded.append(component)
        }

        guard let url = Self.apiURL(encodedPath: encoded, query: query) else { throw DiscordRESTError.invalidRoute }
        self.url = url
        self.template = template
        self.major = major
    }

    static func encodePathComponent(_ value: String, allowingEmojiFormatScalars: Bool = false) -> String? {
        guard !value.isEmpty, value != ".", value != "..",
              !value.utf8.contains(0x2f), !value.utf8.contains(0x5c),
              value.unicodeScalars.allSatisfy({ scalar in
                  if !CharacterSet.controlCharacters.contains(scalar) { return true }
                  // Foundation classifies the zero-width joiner and emoji tags as controls.
                  return allowingEmojiFormatScalars
                      && (scalar.value == 0x200D || (0xE0020...0xE007F).contains(scalar.value))
              }) else { return nil }
        return value.addingPercentEncoding(withAllowedCharacters: pathCharacters)
    }

    private static let pathCharacters = CharacterSet(
        charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~@"
    )

    static func apiURL(encodedPath: [String], query: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "discord.com"
        components.percentEncodedPath = "/api/v10/" + encodedPath.joined(separator: "/")
        if !query.isEmpty {
            components.queryItems = query
            components.percentEncodedQuery = components.percentEncodedQuery?
                .replacingOccurrences(of: "+", with: "%2B")
        }
        return components.url
    }
}

/// A serialized request body and its HTTP media type.
public struct DiscordRequestBody: Sendable {
    let data: Data
    let contentType: String

    /// Creates a body with caller-provided bytes and a media type.
    public init(_ data: Data, contentType: String) throws {
        guard !contentType.isEmpty, contentType.utf8.allSatisfy({ (0x20...0x7e).contains($0) }) else {
            throw DiscordRESTError.invalidBody
        }
        self.data = data
        self.contentType = contentType
    }

    /// Encodes a value as JSON using Foundation's default encoder.
    public static func json(_ value: some Encodable) throws -> Self {
        let data: Data
        do {
            data = try JSONEncoder().encode(value)
        } catch {
            throw DiscordRESTError.encodingFailed
        }
        return try Self(data, contentType: "application/json")
    }
}
