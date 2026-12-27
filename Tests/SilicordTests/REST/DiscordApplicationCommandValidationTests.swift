import Foundation
import Testing
@testable import Silicord

struct DiscordApplicationCommandValidationTests {
    @Test(arguments: ["định", "नाम", "ตัวเลือก", "選択肢", "ǀ_modifierʼ", "𐐨", String(repeating: "界", count: 32)])
    func acceptsDocumentedUnicodeSlashNames(_ name: String) throws {
        let option = DiscordCommandArgument(.boolean, name: .init(name), description: .init("Choose"))
        _ = try CommandWrite(
            .init(.chatInput(description: .init("Choose"), options: .arguments([option])), name: .init(name)),
            scope: .global
        )
    }

    @Test(arguments: ["", "Bad", "Δόκιμο", "𐐀", "with space", "slash/", "emoji🙂", "newline\n", String(repeating: "界", count: 33)])
    func rejectsInvalidSlashNames(_ name: String) {
        #expect(throws: DiscordApplicationCommandValidationError.invalidName) {
            try CommandWrite(.init(.chatInput(description: .init("Choose")), name: .init(name)), scope: .global)
        }
    }

    @Test func contextMenuNamesAndDescriptionBoundaries() throws {
        _ = try CommandWrite(.init(.user, name: .init("Inspect User")), scope: .global)
        _ = try CommandWrite(.init(.message, name: .init("保存 Message")), scope: .guild(.init(rawValue: 3)))
        _ = try CommandWrite(
            .init(.chatInput(description: .init(String(repeating: "界", count: 100))), name: .init("info")),
            scope: .global
        )
        for description in ["", String(repeating: "界", count: 101)] {
            #expect(throws: DiscordApplicationCommandValidationError.invalidDescription) {
                try CommandWrite(.init(.chatInput(description: .init(description)), name: .init("info")), scope: .global)
            }
        }
    }

    @Test func validatesSiblingLimitsOrderAndNonemptyBranches() throws {
        let arguments = (1...25).map { argument(.boolean, "arg\($0)") }
        _ = try write(.arguments(arguments))
        #expect(throws: DiscordApplicationCommandValidationError.tooManyOptions) {
            try write(.arguments(arguments + [argument(.boolean, "extra")]))
        }
        #expect(throws: DiscordApplicationCommandValidationError.requiredOptionAfterOptional) {
            try write(.arguments([argument(.user, "member"), argument(.role, "role", required: true)]))
        }
        #expect(throws: DiscordApplicationCommandValidationError.duplicateOptionName) {
            try write(.arguments([argument(.user, "target"), argument(.role, "target")]))
        }
        #expect(throws: DiscordApplicationCommandValidationError.emptyBranch) {
            try write(.branches([]))
        }
        #expect(throws: DiscordApplicationCommandValidationError.emptyBranch) {
            try write(.branches([.group(name: .init("tools"), description: .init("Tools"), subcommands: [])]))
        }

        let subcommands = (1...25).map { DiscordSubcommand(name: .init("action\($0)"), description: .init("Action")) }
        _ = try write(.branches([.group(name: .init("tools"), description: .init("Tools"), subcommands: subcommands)]))
        #expect(throws: DiscordApplicationCommandValidationError.tooManyOptions) {
            try write(.branches([
                .group(name: .init("tools"), description: .init("Tools"), subcommands: subcommands + [subcommands[0]])
            ]))
        }
    }

    @Test func validatesLocalizationsAcrossTheTree() throws {
        func catalog(_ translation: String, otherTranslation: String) -> DiscordCommandOptions {
            let first = DiscordSubcommand(name: .init("one"), description: .init("First"), arguments: [
                .init(.user, name: .init("target", localizations: ["de": translation]), description: .init("Target"))
            ])
            let second = DiscordSubcommand(name: .init("two"), description: .init("Second"), arguments: [
                .init(.user, name: .init("target"), description: .init("Target")),
                .init(.role, name: .init("role", localizations: ["de": otherTranslation]), description: .init("Role"))
            ])
            return .branches([.group(name: .init("tools"), description: .init("Tools"), subcommands: [first, second])])
        }

        _ = try write(catalog("ziel", otherTranslation: "rolle"))
        _ = try write(catalog("target", otherTranslation: "rolle"))
        for pair in [("role", "rolle"), ("ziel", "ziel")] {
            #expect(throws: DiscordApplicationCommandValidationError.duplicateLocalizedOptionName) {
                try write(catalog(pair.0, otherTranslation: pair.1))
            }
        }
        #expect(throws: DiscordApplicationCommandValidationError.invalidName) {
            try write(catalog("Ziel", otherTranslation: "rolle"))
        }
        #expect(throws: DiscordApplicationCommandValidationError.invalidLocale("zz")) {
            try CommandWrite(.init(.user, name: .init("Member", localizations: ["zz": "Member"])), scope: .global)
        }
        #expect(throws: DiscordApplicationCommandValidationError.invalidDescription) {
            try CommandWrite(
                .init(.chatInput(descriptionLocalizations: .value(["en-US": ""])), name: "info"), scope: .global
            )
        }
    }

    @Test func validatesNumericAndStringBoundaries() throws {
        let maxInteger: Int64 = 9_007_199_254_740_991
        let maxNumber: Double = 9_007_199_254_740_992
        _ = try write(.arguments([
            argument(.integer(min: -maxInteger, max: maxInteger, suggestions: .choices([
                .init(name: .init("Boundary"), value: maxInteger)
            ])), "integer"),
            argument(.number(min: -maxNumber, max: maxNumber, suggestions: .choices([
                .init(name: .init("Boundary"), value: maxNumber)
            ])), "number"),
            argument(.string(minLength: 0, maxLength: 6000), "text")
        ]))
        for kind: DiscordCommandArgument.Kind in [
            .integer(min: Int64.min), .integer(max: maxInteger + 1), .integer(min: 1, max: 0),
            .number(min: .nan), .number(max: .infinity), .number(max: maxNumber.nextUp),
            .integer(suggestions: .choices([.init(name: .init("Large"), value: maxInteger + 1)])),
            .number(suggestions: .choices([.init(name: .init("Not finite"), value: .nan)]))
        ] {
            #expect(throws: DiscordApplicationCommandValidationError.invalidNumericRange) {
                try write(.arguments([argument(kind, "bad")]))
            }
        }
        for kind: DiscordCommandArgument.Kind in [
            .string(minLength: -1), .string(maxLength: 0), .string(maxLength: 6001), .string(minLength: 2, maxLength: 1)
        ] {
            #expect(throws: DiscordApplicationCommandValidationError.invalidStringLength) {
                try write(.arguments([argument(kind, "text")]))
            }
        }
    }

    @Test func validatesChoicesAndAggregateSizeUsingLongestLocalization() throws {
        typealias Choice = DiscordCommandChoice<String>
        let largest = String(repeating: "s", count: 100)
        let choices = (1...25).map { index in
            Choice(name: .init("choice\(index)", localizations: ["en-US": largest, "en-GB": largest]),
                   value: largest)
        }
        let excess = Choice(name: .init("Too long"), value: largest + "s")
        #expect(throws: DiscordApplicationCommandValidationError.tooManyChoices) {
            try write(.arguments([argument(.string(suggestions: .choices(choices + [excess])), "a")]))
        }
        #expect(throws: DiscordApplicationCommandValidationError.invalidStringChoice) {
            try write(.arguments([argument(.string(suggestions: .choices([excess])), "a")]))
        }
        let first = DiscordCommandArgument(.string(suggestions: .choices(choices)), name: .init("a"), description: .init("d"))
        func atLimit(extra: Int) -> DiscordCommandArgument {
            let remaining = Array(choices.prefix(14)) + [
                Choice(name: .init(largest), value: String(repeating: "s", count: 94 + extra))
            ]
            return .init(.string(suggestions: .choices(remaining)), name: .init("b"), description: .init("d"))
        }
        func definition(extra: Int) -> DiscordApplicationCommandDefinition {
            .init(.chatInput(description: .init("d"), options: .arguments([first, atLimit(extra: extra)])), name: .init("x"))
        }
        _ = try CommandWrite(definition(extra: 0), scope: .global)
        #expect(throws: DiscordApplicationCommandValidationError.commandTooLarge) {
            try CommandWrite(definition(extra: 1), scope: .global)
        }
    }

    @Test func validatesAttachmentFiltersAndGlobalContexts() throws {
        let extensions = (1...7).map { DiscordAttachmentFilter.fileExtension(".kind\($0)") }
        _ = try write(.arguments([argument(.attachment(filters: [.image, .video, .audio] + extensions), "file")]))
        for filters: [DiscordAttachmentFilter] in [
            [.fileExtension("pdf")], [.fileExtension(".")], [.image, .video, .audio, .fileExtension(".pdf")] + extensions
        ] {
            #expect(throws: DiscordApplicationCommandValidationError.invalidAttachmentFilters) {
                try write(.arguments([argument(.attachment(filters: filters), "file")]))
            }
        }
        let definition = DiscordApplicationCommandDefinition(
            .user, name: .init("Inspect User"), installationTypes: [.guild], contexts: [.privateChannel]
        )
        #expect(throws: DiscordApplicationCommandValidationError.privateChannelRequiresUserInstall) {
            try CommandWrite(definition, scope: .global)
        }
        _ = try CommandWrite(definition, scope: .guild(.init(rawValue: 3)))
    }

    private func write(_ options: DiscordCommandOptions) throws -> CommandWrite {
        try CommandWrite(.init(.chatInput(description: .init("Use it"), options: options), name: .init("use")), scope: .global)
    }

    private func argument(
        _ kind: DiscordCommandArgument.Kind, _ name: String, required: Bool = false
    ) -> DiscordCommandArgument {
        .init(kind, name: .init(name), description: .init("Argument"), isRequired: required)
    }
}
