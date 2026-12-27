enum CompiledCommandRoute: Sendable {
    case slash(SlashPaths)
    case user(DiscordCommandAcknowledgment, DiscordInteractionHandlers.User)
    case message(DiscordCommandAcknowledgment, DiscordInteractionHandlers.Message)

    init(
        _ handlers: DiscordCommandRoute.Handlers, kind: DiscordApplicationCommand.Kind, options: [CommandOptionWrite]
    ) throws {
        switch (kind, handlers) {
        case (.chatInput, .slash(let routes)): self = try .slash(SlashPaths(routes: routes, options: options))
        case (.user, .user(let policy, let handler)): self = .user(policy, handler)
        case (.message, .message(let policy, let handler)): self = .message(policy, handler)
        default: throw DiscordCommandRouterError.wrongHandlerKind
        }
    }

    struct SlashPaths: Sendable {
        private let leaves: [[String]: Leaf]

        init(routes: [DiscordSlashCommandRoute], options: [CommandOptionWrite]) throws {
            var schemas: [[String]: [CommandOptionWrite]] = [:]
            if options.first.map({ $0.type > 2 }) != false {
                schemas[[]] = options
            } else {
                for option in options {
                    if option.type == DiscordApplicationCommandOption.Kind.subcommand.rawValue {
                        schemas[[option.name]] = option.options ?? []
                    } else {
                        for child in option.options ?? [] {
                            schemas[[option.name, child.name]] = child.options ?? []
                        }
                    }
                }
            }

            var leaves: [[String]: Leaf] = [:]
            for route in routes {
                guard let schema = schemas.removeValue(forKey: route.path) else {
                    throw DiscordCommandRouterError.invalidSlashPath
                }
                let rules = Dictionary(uniqueKeysWithValues: schema.map { ($0.name, $0) })
                guard route.autocomplete.keys.allSatisfy({ rules[$0]?.autocomplete == true }) else {
                    throw DiscordCommandRouterError.invalidAutocompleteOption
                }
                leaves[route.path] = Leaf(
                    route: route, rules: rules, required: Set(schema.filter { $0.required == true }.map(\.name))
                )
            }
            guard schemas.isEmpty else { throw DiscordCommandRouterError.invalidSlashPath }
            self.leaves = leaves
        }

        func select(
            _ options: [DiscordInteractionOption]
        ) throws(DiscordInteractionRejection) -> (Leaf, [DiscordInteractionOption]) {
            if let root = leaves[[]] { return (root, options) }
            guard options.count == 1, let branch = options.first else { throw .invalidCommandPath }
            switch branch.value {
            case .subcommand(let arguments):
                if let leaf = leaves[[branch.name]] { return (leaf, arguments) }
            case .subcommandGroup(let children):
                if children.count == 1, let child = children.first, case .subcommand(let arguments) = child.value,
                   let leaf = leaves[[branch.name, child.name]] {
                    return (leaf, arguments)
                }
            default:
                break
            }
            throw .invalidCommandPath
        }
    }

    struct Leaf: Sendable {
        let route: DiscordSlashCommandRoute
        let rules: [String: CommandOptionWrite]
        let required: Set<String>

        func validate(
            _ supplied: [DiscordInteractionOption], autocomplete: Bool
        ) throws(DiscordInteractionRejection) -> DiscordCommandArguments {
            guard supplied.count <= rules.count else { throw .invalidArguments }
            var values: [String: DiscordInteractionOption.Value] = [:]
            for option in supplied {
                guard let rule = rules[option.name], rule.type == option.type, values[option.name] == nil,
                      autocomplete || rule.permits(option.value) else {
                    throw .invalidArguments
                }
                values[option.name] = option.value
            }
            guard autocomplete || required.isSubset(of: values.keys) else { throw .missingRequiredArguments }
            return DiscordCommandArguments(values)
        }
    }
}

private extension CommandOptionWrite {
    func permits(_ value: DiscordInteractionOption.Value) -> Bool {
        let choice: ChoiceValue
        switch value {
        case .string(let text):
            let length = text.unicodeScalars.count
            if let minLength, length < minLength { return false }
            if let maxLength, length > maxLength { return false }
            choice = .string(text)
        case .integer(let value):
            if case .integer(let minimum) = minValue, value < minimum { return false }
            if case .integer(let maximum) = maxValue, value > maximum { return false }
            choice = .integer(value)
        case .number(let value):
            if case .number(let minimum) = minValue, value < minimum { return false }
            if case .number(let maximum) = maxValue, value > maximum { return false }
            choice = .number(value)
        default:
            return true
        }
        return choices?.contains { $0.value == choice } ?? true
    }
}
