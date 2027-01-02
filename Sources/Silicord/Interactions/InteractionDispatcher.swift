struct InteractionDispatcher: Sendable {
    typealias Planner = @Sendable (DiscordInteractionObservation) throws(DiscordInteractionRejection) -> InteractionExecutionPlan

    let inbox: InteractionInbox
    let runtime: InteractionResponseRuntime
    let clock: RESTClock
    let config: DiscordInteractionConfiguration
    let applicationID: ApplicationID?
    let plan: Planner

    func run() async {
        await withTaskGroup(of: Void.self) { workers in
            for lane in InteractionInbox.Lane.allCases {
                let count = switch lane {
                case .commands: config.commandWorkers
                case .autocomplete: config.autocompleteWorkers
                case .rejections: 1
                }
                for _ in 0..<count {
                    workers.addTask {
                        while let receipt = await inbox.next(in: lane) {
                            guard !Task.isCancelled, !inbox.isClosed else { return }
                            await process(receipt, in: lane)
                        }
                    }
                }
            }
        }
    }

    private func process(_ receipt: GatewayInteractionReceipt, in lane: InteractionInbox.Lane) async {
        guard let identity = receipt.identity else { return }
        let key = InteractionResponseKey(applicationID: identity.metadata.applicationID, interactionID: identity.metadata.id)
        if let applicationID, key.applicationID != applicationID {
            inbox.report(.rejected(.wrongApplication), for: receipt)
            inbox.report(.missed, for: receipt)
            return
        }

        let reference = InteractionResponseReference(key, receivedAt: receipt.receivedAt, clock: clock)
        let remaining = clock.now().duration(to: reference.acknowledgmentDeadline)
        guard remaining > .zero else {
            inbox.report(.expired, for: receipt)
            inbox.report(.missed, for: receipt)
            return
        }

        var execution: InteractionExecutionPlan?
        var fallback = "This command is temporarily busy. Try again."
        if lane != .rejections {
            if remaining < config.minimumAcknowledgmentBudget {
                inbox.report(.expired, for: receipt)
            } else {
                do {
                    execution = try plan(receipt.observation)
                } catch {
                    inbox.report(.rejected(error), for: receipt)
                    fallback = "This command invocation could not be handled."
                }
            }
        }

        let capability: InteractionResponseCapability
        do {
            do {
                capability = try await runtime.reserve(
                    receipt, reference: reference, transient: execution == nil || identity.isAutocomplete,
                    priority: lane != .commands
                )
            } catch DiscordInteractionResponseError.overloaded where execution != nil && !identity.isAutocomplete {
                inbox.report(.overloaded, for: receipt)
                execution = nil
                capability = try await runtime.reserve(
                    receipt, reference: reference, transient: true, priority: false
                )
            }
        } catch InteractionResponseRuntime.ReservationError.duplicate {
            inbox.report(.duplicate, for: receipt)
            return
        } catch {
            if !Task.isCancelled, !inbox.isClosed {
                switch error as? DiscordInteractionResponseError {
                case .overloaded: inbox.report(.overloaded, for: receipt)
                case .acknowledgmentDeadlineExceeded, .tokenExpired: inbox.report(.expired, for: receipt)
                default: break
                }
                inbox.report(.missed, for: receipt)
            }
            return
        }

        guard !Task.isCancelled, !inbox.isClosed else {
            await runtime.finish(reference, discard: true)
            return
        }
        if let execution, clock.now().duration(to: reference.acknowledgmentDeadline) >= config.minimumAcknowledgmentBudget {
            await execute(execution, with: capability, reference: reference, receipt: receipt)
            await runtime.finish(reference)
        } else {
            if execution != nil { inbox.report(.expired, for: receipt) }
            await respond(reference, receipt: receipt, text: fallback)
            await runtime.finish(reference, discard: true)
        }
    }

    private func execute(
        _ plan: InteractionExecutionPlan, with capability: InteractionResponseCapability,
        reference: InteractionResponseReference, receipt: GatewayInteractionReceipt
    ) async {
        if case .command(.deferReply(let visibility), _) = plan, case .command(let responder) = capability {
            do {
                try await responder.deferReply(visibility: visibility)
            } catch {
                guard !Task.isCancelled, !inbox.isClosed else { return }
                inbox.report(.deferralFailed, for: receipt)
                await respond(reference, receipt: receipt, text: "This command could not be started.")
                return
            }
        }

        guard !Task.isCancelled, !inbox.isClosed else { return }
        do {
            switch (plan, capability) {
            case (.command(_, let handle), .command(let responder)):
                try await handle(responder)
            case (.autocomplete(let handle), .autocomplete(let responder)):
                try await handle(responder)
            default:
                inbox.report(.rejected(.unhandled), for: receipt)
                await respond(reference, receipt: receipt, text: "This command invocation could not be handled.")
                return
            }
        } catch {
            guard !Task.isCancelled, !inbox.isClosed else { return }
            inbox.report(error is CancellationError ? .handlerCancelled : .handlerFailed, for: receipt)
            await respond(reference, receipt: receipt, text: "This command failed.", completeDeferred: true)
            return
        }

        guard !Task.isCancelled, !inbox.isClosed else { return }
        switch await runtime.status(reference) {
        case .unsent:
            inbox.report(.handlerDidNotAcknowledge, for: receipt)
            await respond(reference, receipt: receipt, text: "This command did not respond.")
        case .unavailable, .unconfirmed:
            inbox.report(.missed, for: receipt)
        case .acknowledged, .deferred:
            break
        }
    }

    private func respond(
        _ reference: InteractionResponseReference, receipt: GatewayInteractionReceipt,
        text: String, completeDeferred: Bool = false
    ) async {
        guard !Task.isCancelled, !inbox.isClosed else { return }
        do {
            switch await runtime.status(reference) {
            case .unsent where receipt.identity?.isAutocomplete == true:
                let body = try interactionJSON(InteractionCallback(type: 8, data: InteractionChoicesBody(choices: [])))
                _ = try await runtime.acknowledge(reference, kind: .autocomplete, body: body)
            case .unsent:
                let data = try InteractionTextBody(text, visibility: .ephemeral, allowedMentions: [])
                let body = try interactionJSON(InteractionCallback(type: 4, data: data))
                _ = try await runtime.acknowledge(reference, kind: .reply, body: body)
            case .deferred where completeDeferred:
                _ = try await runtime.webhook(
                    reference, route: .original(.edit), body: try interactionJSON(DiscordMessageEdit(content: .value(text))),
                    suppliesMessageContent: true, onlyIfDeferred: true
                )
            case .acknowledged, .deferred:
                break
            case .unavailable, .unconfirmed:
                inbox.report(.missed, for: receipt)
            }
        } catch DiscordInteractionResponseError.alreadyAcknowledged {
            // A response won the race; never issue a second callback.
        } catch {
            if !Task.isCancelled, !inbox.isClosed { inbox.report(.missed, for: receipt) }
        }
    }
}
