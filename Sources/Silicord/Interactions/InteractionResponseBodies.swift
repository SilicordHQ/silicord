import Foundation

struct InteractionCallback<Body: Encodable>: Encodable {
    let type: Int
    let data: Body?
}

struct InteractionDeferBody: Encodable {
    let flags: UInt64
}

struct InteractionChoicesBody: Encodable {
    let choices: [CommandOptionWrite.Choice]
}

struct InteractionTextBody: Encodable {
    let content: String
    let flags: UInt64?
    let allowedMentions: DiscordMentionPolicy

    enum CodingKeys: String, CodingKey {
        case content, flags
        case allowedMentions = "allowed_mentions"
    }

    init(_ text: String, visibility: DiscordInteractionVisibility, allowedMentions: Set<DiscordMentionType>) throws {
        guard !text.isEmpty, text.unicodeScalars.dropFirst(2_000).isEmpty else {
            throw DiscordInteractionResponseError.invalidText
        }
        content = text
        flags = visibility.flags
        self.allowedMentions = DiscordMentionPolicy(allowedMentions)
    }
}

func interactionJSON(_ body: some Encodable) throws -> DiscordRequestBody {
    do {
        return try .json(body)
    } catch {
        throw DiscordInteractionResponseError.encodingFailed
    }
}
