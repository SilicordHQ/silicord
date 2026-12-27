import Foundation

struct GatewayLifecycle: Sendable {
    private let botToken: String
    private let intents: UInt64
    let admission: GatewayAdmission
    private let discover: @Sendable () async throws -> GatewayBotResponse
    private let environment: GatewayEnvironment
    private let interactionIngress: GatewayInteractionIngress?

    init(
        botToken: String, intents: UInt64, admission: GatewayAdmission,
        discover: @escaping @Sendable () async throws -> GatewayBotResponse, environment: GatewayEnvironment,
        interactionIngress: GatewayInteractionIngress?
    ) {
        self.botToken = botToken
        self.intents = intents
        self.admission = admission
        self.discover = discover
        self.environment = environment
        self.interactionIngress = interactionIngress
    }

    func run(
        events: AsyncThrowingStream<DiscordGatewayEvent, any Error>.Continuation, probe: AsyncStream<Void>.Continuation?,
        ingress: GatewayInteractionIngress?
    ) async -> DiscordGatewayError? {
        let interactionIngress = ingress ?? self.interactionIngress
        defer { interactionIngress?.finish() }
        var delivery = GatewayDelivery(events: events)
        var discovery: Discovery?
        var session: GatewaySession?
        var consecutiveFailures = 0
        var resumeEndpointFailures = 0

        while !Task.isCancelled {
            let result: GatewayAttempt.Result
            do {
                let url: URL
                let resuming = session != nil
                if let session {
                    url = session.url
                } else {
                    if let next = admission.nextIdentify, next > environment.now() {
                        try await environment.sleep(next)
                    }
                    let now = environment.now()
                    if discovery.map({ $0.refreshAt <= now || $0.resetAt <= now }) ?? true {
                        let response = try await discover()
                        let sampledAt = environment.now()
                        let updated = try Discovery(response, now: sampledAt)
                        admission.updateBudget(
                            remaining: response.sessionStartLimit.remaining, resetAt: updated.resetAt, now: sampledAt
                        )
                        discovery = updated
                    }
                    guard let current = discovery else { return .invalidDiscovery }
                    if let retryAfter = admission.exhausted(at: environment.now()) {
                        return .sessionStartLimit(retryAfter: retryAfter)
                    }
                    url = current.url
                }

                try Task.checkCancellation()
                var attempt = GatewayAttempt(
                    socket: environment.open(url), environment: environment, session: session,
                    delivery: delivery, probe: probe, interactionIngress: interactionIngress,
                    authenticate: { session in
                        if let session {
                            return try GatewayCommand(op: 6, d: GatewayResume(
                                token: botToken, sessionID: session.id, seq: session.sequence
                            )).text()
                        }
                        return try GatewayCommand(op: 2, d: GatewayIdentify(token: botToken, intents: intents)).text()
                    },
                    recordIdentify: { admission.recordIdentify(at: environment.now()) }
                )
                result = await attempt.run()
                session = attempt.session
                delivery = attempt.delivery
                if attempt.stable { consecutiveFailures = 0 }

                if result.endpointUnavailable, resuming {
                    resumeEndpointFailures += 1
                    if resumeEndpointFailures == 3 {
                        session = nil
                        resumeEndpointFailures = 0
                    }
                } else {
                    resumeEndpointFailures = 0
                }
                if result.endpointUnavailable, !resuming {
                    discovery?.refreshAt = environment.now()
                }
            } catch {
                if Task.isCancelled { return nil }
                if let failure = terminalDiscoveryFailure(error) { return failure }
                result = .interrupted
            }
            if Task.isCancelled || result == .cancelled { return nil }
            if let failure = result.terminalFailure { return failure }
            if probe != nil { return nil } // A live probe never opens a replacement socket.
            if result.invalidatesSession { session = nil }

            consecutiveFailures += 1
            guard consecutiveFailures < 12 else { return .retryLimitReached }
            // Honor the first server-directed Resume immediately, but back off
            // repeated failures, including repeated reconnect requests.
            if result == .reconnectRequested, session != nil, consecutiveFailures == 1 { continue }

            let cap = min(30.0, Double(1 << min(consecutiveFailures - 1, 5)))
            let jitter = environment.random()
            let backoff = Duration.seconds(cap * (0.5 + 0.5 * jitter))
            let delay = max(backoff, result.minimumDelay(jitter: jitter))
            do {
                try await environment.sleep(environment.now().advanced(by: delay))
            } catch {
                return Task.isCancelled ? nil : .retryLimitReached
            }
        }
        return nil
    }

    private func terminalDiscoveryFailure(_ error: any Error) -> DiscordGatewayError? {
        if let error = error as? DiscordGatewayError { return error }
        if let error = error as? DiscordAPIError {
            if (400..<500).contains(error.statusCode), error.statusCode != 408, error.statusCode != 429 {
                return .discoveryRejected(statusCode: error.statusCode)
            }
            return nil
        }
        switch error as? DiscordRESTError {
        case .authenticationRejected: return .discoveryRejected(statusCode: 401)
        case .emptyResponse, .decodingFailed: return .invalidDiscovery
        default: return nil
        }
    }

    private struct Discovery {
        let url: URL
        let resetAt: ContinuousClock.Instant
        var refreshAt: ContinuousClock.Instant

        init(_ response: GatewayBotResponse, now: ContinuousClock.Instant) throws {
            let limit = response.sessionStartLimit
            guard let url = gatewayURL(response.url), limit.total > 0, limit.maxConcurrency > 0,
                  (0...limit.total).contains(limit.remaining), limit.resetAfter >= 0 else {
                throw DiscordGatewayError.invalidDiscovery
            }
            self.url = url
            resetAt = now.advanced(by: .milliseconds(limit.resetAfter))
            refreshAt = now.advanced(by: .seconds(30))
        }
    }
}
