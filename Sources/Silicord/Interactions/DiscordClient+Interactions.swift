extension DiscordClient {
    /// Runs typed Gateway interaction handlers independently of public event consumption.
    ///
    /// This is an alternative to `start()` and `withEvents`, not a second consumer.
    /// Without an observer it runs until cancelled, shut down, or the Gateway fails.
    /// If supplied, the observer may read either stream; returning or throwing ends the
    /// run. Terminal Gateway errors and observer errors propagate; handler failures
    /// are isolated and reported as sanitized diagnostics.
    ///
    /// Callers must cooperate with cancellation. This method joins the observer and
    /// workers before returning; noncooperative user code can delay that return.
    /// Ordinary REST remains usable and the Gateway connection cannot be restarted.
    public func withInteractions(
        _ handlers: DiscordInteractionHandlers,
        configuration: DiscordInteractionConfiguration = .init(),
        observe: (@Sendable (DiscordInteractionSession) async throws -> Void)? = nil
    ) async throws {
        try await runInteractions(configuration: configuration, observe: observe, plan: handlers.plan)
    }

    /// Runs a prepared command router without registering or fetching any commands.
    ///
    /// See the typed-handler overload for observation, cancellation, and shutdown behavior.
    public func withInteractions(
        _ router: DiscordPreparedCommandRouter,
        configuration: DiscordInteractionConfiguration = .init(),
        observe: (@Sendable (DiscordInteractionSession) async throws -> Void)? = nil
    ) async throws {
        try await runInteractions(
            configuration: configuration, applicationID: router.applicationID, observe: observe, plan: router.plan
        )
    }

    // The live probe must not acknowledge commands belonging to other test runs or channels.
    package func withInteractionProbe(
        _ router: DiscordPreparedCommandRouter, guild: GuildID, channel: ChannelID,
        observe: @escaping @Sendable (DiscordInteractionSession) async throws -> Void
    ) async throws {
        let ids = Set(router.registrations.filter { $0.scope == .guild(guild) }.map(\.commandID))
        try await runInteractions(
            configuration: .init(), applicationID: router.applicationID, probe: (guild, channel, ids),
            observe: observe, plan: router.plan
        )
    }

    func runInteractions(
        configuration: DiscordInteractionConfiguration, applicationID: ApplicationID? = nil,
        clock: RESTClock = RESTClock(), transport: InteractionHTTPTransport? = nil,
        probe: (guild: GuildID, channel: ChannelID, ids: Set<ApplicationCommandID>)? = nil,
        observe: (@Sendable (DiscordInteractionSession) async throws -> Void)? = nil,
        plan: @escaping InteractionDispatcher.Planner
    ) async throws {
        guard configuration.isValid else { throw DiscordInteractionExecutionError.invalidConfiguration }
        let (diagnostics, reports) = AsyncStream<DiscordInteractionDiagnostic>.makeStream(bufferingPolicy: .bufferingNewest(128))
        let inbox = InteractionInbox(config: configuration, clock: clock, diagnostics: reports)
        let connection: (events: AsyncThrowingStream<DiscordGatewayEvent, any Error>, terminal: AsyncThrowingStream<Void, any Error>)
        do {
            var ingress = inbox.ingress
            if let probe {
                // Only internal probe code may run inline on the Gateway driver.
                let downstream = ingress
                ingress = GatewayInteractionIngress(offer: { receipt in
                    guard let identity = receipt.identity, identity.metadata.applicationID == applicationID,
                          identity.metadata.guildID == probe.guild, identity.metadata.channelID == probe.channel,
                          identity.command.registrationScope == .guild(probe.guild), probe.ids.contains(identity.command.id)
                    else { return false }
                    return downstream.offer(receipt)
                }, finish: downstream.finish)
            }
            connection = try await gateway.startInteractions(ingress: ingress)
        } catch {
            inbox.close()
            reports.finish()
            throw error
        }

        let runtime = InteractionResponseRuntime(
            clock: clock, transport: transport, capacity: configuration.retainedCommands, maximumOperations: 16,
            transientCapacity: configuration.commandWorkers + configuration.autocompleteWorkers + 1,
            operationBudget: .init(
                commands: configuration.commandWorkers, priority: configuration.autocompleteWorkers + 1,
                webhook: configuration.webhookOperations
            )
        )
        let dispatcher = InteractionDispatcher(
            inbox: inbox, runtime: runtime, clock: clock, config: configuration, applicationID: applicationID, plan: plan
        )

        try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: InteractionScopeChild.self) { tasks in
                tasks.addTask {
                    await dispatcher.run()
                    return .workers
                }
                tasks.addTask {
                    var terminal = connection.terminal.makeAsyncIterator()
                    _ = try await terminal.next()
                    return .terminal
                }
                if let observe {
                    tasks.addTask {
                        try await observe(.init(events: connection.events, diagnostics: diagnostics))
                        return .observer
                    }
                }

                let failure: (any Error)?
                do {
                    while try await tasks.next() == .workers {}
                    failure = nil
                } catch {
                    failure = error
                }
                inbox.close()
                tasks.cancelAll()
                reports.finish()
                async let gatewayFailure = gateway.stop()
                await runtime.shutdown()
                let terminalFailure = await gatewayFailure

                if let failure { throw failure }
                try Task.checkCancellation()
                if let terminalFailure { throw terminalFailure }
            }
        } onCancel: {
            inbox.close()
        }
    }
}

private enum InteractionScopeChild {
    case workers, terminal, observer
}
