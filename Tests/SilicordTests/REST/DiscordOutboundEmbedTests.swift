import Foundation
import Silicord
import Testing

struct DiscordOutboundEmbedTests {
    private typealias Embed = DiscordOutboundEmbed
    private typealias ValidationError = DiscordOutboundEmbed.ValidationError

    @Test func encodesOnlyOutboundKeysAndPreservesFieldOrder() throws {
        let embed = try Embed(
            title: "  Status  ",
            description: "Build complete",
            url: "https://example.org/build",
            timestamp: Date(timeIntervalSince1970: 0.125),
            color: 0x5865F2,
            footer: .init(text: "CI", iconURL: "attachment://footer.png"),
            imageURL: "https://example.org/image.png",
            thumbnailURL: "attachment://thumb.png",
            author: .init(name: "Build Bot", url: "HTTP://example.org/bot", iconURL: "https://example.org/bot.png"),
            fields: [
                .init(name: "Second", value: "passed", isInline: false),
                .init(name: "First", value: "passed"),
            ]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        let expected = """
        {"author":{"icon_url":"https://example.org/bot.png","name":"Build Bot","url":"HTTP://example.org/bot"},\
        "color":5793266,"description":"Build complete","fields":[{"inline":false,"name":"Second","value":"passed"},\
        {"name":"First","value":"passed"}],"footer":{"icon_url":"attachment://footer.png","text":"CI"},\
        "image":{"url":"https://example.org/image.png"},"thumbnail":{"url":"attachment://thumb.png"},\
        "timestamp":"1970-01-01T00:00:00.125Z","title":"  Status  ","url":"https://example.org/build"}
        """
        let encoded = try encoder.encode(embed)
        #expect(String(decoding: encoded, as: UTF8.self) == expected)
        #expect(try encoder.encode(embed) == encoded)
        let received = try JSONDecoder().decode(DiscordEmbed.self, from: encoded)
        #expect(received.timestamp == embed.timestamp)
        #expect(received.image?.url == embed.imageURL)
        #expect(received.fields?.map(\.name) == ["Second", "First"])
    }

    @Test func distinguishesOmittedAndExplicitEmptyFields() throws {
        let encoder = JSONEncoder()
        #expect(try String(decoding: encoder.encode(Embed()), as: UTF8.self) == "{}")
        #expect(try String(decoding: encoder.encode(Embed(fields: [])), as: UTF8.self) == #"{"fields":[]}"#)
    }

    @Test func validatesEveryTextAndFieldLimitInclusively() throws {
        let text256 = String(repeating: "界", count: 256)
        let text1024 = String(repeating: "a", count: 1_024)
        let text2048 = String(repeating: "a", count: 2_048)
        let text4096 = String(repeating: "a", count: 4_096)
        let fields = Array(repeating: Embed.Field(name: "", value: ""), count: 25)
        _ = try Embed(title: text256, description: text4096)
        _ = try Embed(
            footer: .init(text: text2048), author: .init(name: text256),
            fields: fields.dropLast() + [.init(name: text256, value: text1024)]
        )
        #expect(throws: ValidationError.titleTooLong) { try Embed(title: text256 + "a") }
        #expect(throws: ValidationError.descriptionTooLong) { try Embed(description: text4096 + "a") }
        #expect(throws: ValidationError.footerTextTooLong) { try Embed(footer: .init(text: text2048 + "a")) }
        #expect(throws: ValidationError.authorNameTooLong) { try Embed(author: .init(name: text256 + "a")) }
        #expect(throws: ValidationError.tooManyFields) { try Embed(fields: fields + fields.prefix(1)) }
        #expect(throws: ValidationError.fieldNameTooLong(index: 1)) {
            try Embed(fields: [.init(name: "Valid", value: "Valid"), .init(name: text256 + "a", value: "Value")])
        }
        #expect(throws: ValidationError.fieldValueTooLong(index: 0)) {
            try Embed(fields: [.init(name: "Name", value: text1024 + "a")])
        }
    }

    @Test func countsUnicodeScalarsAndOnlyTrimsWhitespaceAtTheEdges() throws {
        let title = String(repeating: "🧪", count: 256)
        _ = try Embed(title: " \t\u{00A0}" + title + "\u{3000}\r\n")
        #expect(throws: ValidationError.titleTooLong) { try Embed(title: title + "\u{200B}") }
        #expect(throws: ValidationError.titleTooLong) {
            try Embed(title: String(repeating: "e\u{0301}", count: 129))
        }
        #expect(throws: ValidationError.titleTooLong) {
            try Embed(title: String(repeating: "a", count: 128) + " " + String(repeating: "a", count: 128))
        }
    }

    @Test func validatesMessageLimitsUsingTheSameTrimmedText() throws {
        let link = "https://example.org/" + String(repeating: "x", count: 6_001)
        let first = try Embed(
            title: "   " + String(repeating: "🧪", count: 256),
            description: String(repeating: "a", count: 4_096) + "\n ",
            url: link
        )
        let author = Embed.Author(name: "  " + String(repeating: "a", count: 256))
        let fields = [Embed.Field(
            name: "\t" + String(repeating: "a", count: 256),
            value: String(repeating: "a", count: 1_024) + " \n"
        )]
        let footer = String(repeating: "a", count: 112)
        let second = try Embed(url: link, footer: .init(text: " " + footer + " "), author: author, fields: fields)
        try Embed.validate([first, second])
        #expect(throws: ValidationError.totalTextTooLong) {
            let longer = try Embed(url: link, footer: .init(text: footer + "a"), author: author, fields: fields)
            try Embed.validate([first, longer])
        }
        #expect(throws: ValidationError.totalTextTooLong) {
            try Embed(description: first.description, footer: .init(text: String(repeating: "a", count: 2_048)))
        }
        let small = try Embed(title: "Short")
        try Embed.validate([])
        try Embed.validate(Array(repeating: small, count: 10))
        #expect(throws: ValidationError.tooManyEmbeds) {
            try Embed.validate(Array(repeating: small, count: 11))
        }
    }

    @Test func validatesDocumentedURLSchemesAndTimestamp() throws {
        _ = try Embed(url: "discord://open", imageURL: "HTTP://example.org/image.png")
        #expect(throws: ValidationError.invalidFooterIconURLScheme) {
            try Embed(footer: .init(text: "Footer", iconURL: "file:///private/icon.png"))
        }
        #expect(throws: ValidationError.invalidAuthorURLScheme) {
            try Embed(author: .init(name: "Author", url: "attachment://author.png"))
        }
        #expect(throws: ValidationError.invalidAuthorIconURLScheme) {
            try Embed(author: .init(name: "Author", iconURL: "ftp://example.org/icon.png"))
        }
        #expect(throws: ValidationError.invalidImageURLScheme) { try Embed(imageURL: "relative.png") }
        #expect(throws: ValidationError.invalidThumbnailURLScheme) { try Embed(thumbnailURL: "https") }
        #expect(throws: ValidationError.invalidTimestamp) {
            try Embed(timestamp: Date(timeIntervalSince1970: .infinity))
        }
    }

    @Test func omitsPayloadsFromDebugOutput() throws {
        let embed = try Embed(
            title: "sensitive",
            footer: .init(text: "private footer"),
            imageURL: "https://example.org/image.png?secret",
            author: .init(name: "private author"),
            fields: [.init(name: "private name", value: "private value")]
        )
        #expect(String(reflecting: embed) == "DiscordOutboundEmbed")
        #expect(Mirror(reflecting: embed).children.isEmpty)
        #expect(Mirror(reflecting: try #require(embed.footer)).children.isEmpty)
        #expect(Mirror(reflecting: try #require(embed.author)).children.isEmpty)
        #expect(Mirror(reflecting: try #require(embed.fields?.first)).children.isEmpty)
    }
}
