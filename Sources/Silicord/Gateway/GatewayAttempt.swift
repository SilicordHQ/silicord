import Foundation

/// One serial protocol driver owns the state. A task group multiplexes socket reads,
/// one write at a time, and timers without an unbounded transport or timer queue.
struct GatewayAttempt {
    enum Result: Equatable {
        case cancelled
        case reconnectRequested
        case interrupted
        case unavailable
        case closed(Int)
        case invalidSession(resumable: Bool)
        case protocolViolation
        case invalidAuthenticationPayload
        case rateLimited

        var endpointUnavailable: Bool { self == .unavailable }

        var invalidatesSession: Bool {
            switch self {
            case .invalidSession(false), .closed(1000), .closed(1001), .closed(4003), .closed(4007), .closed(4009):
                true
            default:
                false
            }
        }

        var terminalFailure: DiscordGatewayError? {
            switch self {
            case .invalidAuthenticationPayload: .invalidAuthenticationPayload
            case .closed(let code) where [1002, 1003, 1007, 1008, 1009, 1010, 4004, 4010, 4011, 4012, 4013, 4014].contains(code):
                .terminalClose(code: code)
            default:
                nil
            }
        }

        func minimumDelay(jitter: Double) -> Duration {
            switch self {
            case .invalidSession: .seconds(1 + 4 * jitter)
            case .rateLimited, .closed(4008): .seconds(60)
            default: .zero
            }
        }
    }

    private enum Input: Sendable {
        case payload(GatewayPayload)
        case malformed
        case disconnected(Int?)
        case helloTimeout
        case heartbeatTick
        case writeComplete
        case cancelled
    }

    private enum Phase {
        case awaitingHello
        case identifying
        case resuming
        case active
    }

    let socket: any GatewaySocket
    let environment: GatewayEnvironment
    private(set) var session: GatewaySession?
    private(set) var delivery: GatewayDelivery
    let probe: AsyncStream<Void>.Continuation?
    let interactionIngress: GatewayInteractionIngress?
    let authenticate: (GatewaySession?) throws -> String
    let recordIdentify: @Sendable () -> Void

    private var phase = Phase.awaitingHello
    private var interval: Duration = .zero
    private var writing = false
    private var requestedHeartbeats = 0
    private var periodicHeartbeatDue = false
    private var unacknowledged: [(sentAt: ContinuousClock.Instant, periodic: Bool)] = []
    private var recentWrites: [ContinuousClock.Instant] = []
    private var activeSince: ContinuousClock.Instant?
    private(set) var stable = false

    init(
        socket: any GatewaySocket, environment: GatewayEnvironment, session: GatewaySession?,
        delivery: GatewayDelivery, probe: AsyncStream<Void>.Continuation?, interactionIngress: GatewayInteractionIngress?,
        authenticate: @escaping (GatewaySession?) throws -> String, recordIdentify: @escaping @Sendable () -> Void
    ) {
        self.socket = socket
        self.environment = environment
        self.session = session
        self.delivery = delivery
        self.probe = probe
        self.interactionIngress = interactionIngress
        self.authenticate = authenticate
        self.recordIdentify = recordIdentify
    }

    mutating func run() async -> Result {
        let transport = socket
        return await withTaskCancellationHandler {
            let result = await withTaskGroup(of: Input.self) { group in
                let result = await drive(&group)
                // Unblock native send and receive before joining the children.
                transport.close(Task.isCancelled ? .shutdown : .retry)
                group.cancelAll()
                return result
            }
            await transport.waitUntilClosed()
            return result
        } onCancel: {
            transport.close(.shutdown)
        }
    }

    private mutating func drive(_ group: inout TaskGroup<Input>) async -> Result {
        read(in: &group)
        schedule(.helloTimeout, after: .seconds(15), in: &group)

        while !Task.isCancelled, let input = await group.next() {
            if Task.isCancelled { return .cancelled }
            switch input {
            case .cancelled: return .cancelled
            case .malformed: return .protocolViolation
            case .disconnected(let code):
                if phase == .awaitingHello, code == nil || code == 1005 || code == 1006 { return .unavailable }
                return code.map(Result.closed) ?? .interrupted
            case .helloTimeout:
                if phase == .awaitingHello { return .unavailable }
            case .payload(let payload):
                if let result = handle(payload, in: &group) { return result }
                read(in: &group)
            case .heartbeatTick:
                // A newly requested heartbeat close to this tick is still within its ACK window.
                if periodicHeartbeatDue || unacknowledged.contains(where: \.periodic)
                    || unacknowledged.first.map({ $0.sentAt.duration(to: environment.now()) >= interval }) == true {
                    return .interrupted
                }
                periodicHeartbeatDue = true
                schedule(.heartbeatTick, after: interval, in: &group)
            case .writeComplete:
                // Measuring at completion is conservative if the write stalled.
                recentWrites.append(environment.now())
                writing = false
            }
            if (requestedHeartbeats > 0 || periodicHeartbeatDue) && !writing {
                if let result = heartbeat(in: &group) { return result }
            }
        }
        return .cancelled
    }

    private mutating func handle(_ payload: GatewayPayload, in group: inout TaskGroup<Input>) -> Result? {
        switch payload {
        case .hello(let interval):
            guard phase == .awaitingHello else { return .protocolViolation }
            self.interval = interval
            schedule(.heartbeatTick, after: interval * environment.random(), in: &group)

            let text: String
            do { text = try authenticate(session) }
            catch { return .invalidAuthenticationPayload }
            guard text.utf8.count <= 4_096 else { return .invalidAuthenticationPayload }
            let identifying = session == nil
            phase = identifying ? .identifying : .resuming
            return write(text, identifying: identifying, in: &group)
        case .heartbeatRequest:
            guard phase != .awaitingHello else { return .protocolViolation }
            // Let a short burst wait behind the current write, but never queue
            // indefinitely if the peer requests heartbeats faster than we can send.
            guard requestedHeartbeats < 8 else { return .rateLimited }
            requestedHeartbeats += 1
        case .heartbeatACK:
            if !unacknowledged.isEmpty {
                unacknowledged.removeFirst()
                if phase == .active { probe?.yield(()) }
                if let activeSince, activeSince.duration(to: environment.now()) >= .seconds(60) {
                    stable = true
                }
            }
        case .dispatch(let dispatch):
            if let ready = dispatch.ready {
                guard phase == .identifying else { return .protocolViolation }
                session = ready
                markActive()
            } else {
                guard phase == .resuming || phase == .active, let previous = session?.sequence,
                      dispatch.sequence >= previous else { return .protocolViolation }
                if dispatch.name == "RESUMED" {
                    guard phase == .resuming else { return .protocolViolation }
                    markActive()
                }
                // Events replayed before RESUMED also advance the resume cursor.
                session?.sequence = dispatch.sequence
            }
            // A bad application body must not repeatedly poison Resume's replay cursor.
            if let receipt = dispatch.interactionReceipt {
                interactionIngress?.offer(receipt)
            } else if case .interactionCreate(.malformed(let summary)) = dispatch.payload {
                interactionIngress?.malformed(summary, sequence: dispatch.sequence)
            }
            delivery.publish(dispatch)
        case .reconnect: return .reconnectRequested
        case .invalidSession(let resumable): return .invalidSession(resumable: resumable)
        case .ignored: break
        }
        return nil
    }

    private mutating func markActive() {
        phase = .active
        activeSince = environment.now()
    }

    private mutating func heartbeat(in group: inout TaskGroup<Input>) -> Result? {
        if requestedHeartbeats > 0 { requestedHeartbeats -= 1 }
        let text: String
        do { text = try GatewayCommand(op: 1, d: session?.sequence).text() }
        catch { return .protocolViolation }
        unacknowledged.append((environment.now(), periodicHeartbeatDue))
        periodicHeartbeatDue = false
        return write(text, identifying: false, in: &group)
    }

    private mutating func write(_ text: String, identifying: Bool, in group: inout TaskGroup<Input>) -> Result? {
        let now = environment.now()
        recentWrites.removeAll { $0.duration(to: now) >= .seconds(60) }
        guard recentWrites.count < 120 else { return .rateLimited }
        writing = true

        group.addTask { [socket, environment, recordIdentify] in
            await withTaskGroup(of: Input.self) { writers in
                let deadline = environment.now().advanced(by: .seconds(10))
                writers.addTask {
                    guard !Task.isCancelled else { return .cancelled }
                    // Count even an ambiguous delivery and space Identify attempts
                    // from the end of the write, not from when it was queued.
                    defer { if identifying { recordIdentify() } }
                    do throws(GatewaySocketFailure) {
                        try await socket.send(text)
                        return .writeComplete
                    } catch {
                        return .disconnected(error.code)
                    }
                }
                writers.addTask {
                    do { try await environment.sleep(deadline) }
                    catch { return .cancelled }
                    return .disconnected(nil)
                }
                let first = await writers.next() ?? .cancelled
                if case .disconnected(nil) = first { socket.close(.retry) }
                writers.cancelAll()
                return first
            }
        }
        return nil
    }

    private func read(in group: inout TaskGroup<Input>) {
        let receiptClock = interactionIngress == nil ? nil : environment.now
        group.addTask { [socket] in
            let frame: GatewayFrame
            do throws(GatewaySocketFailure) { frame = try await socket.receive() }
            catch { return .disconnected(error.code) }

            let receivedAt = receiptClock?()
            guard case .text(let text) = frame, text.utf8.count <= gatewayMaximumFrameBytes,
                  let payload = try? GatewayPayload.decode(text, interactionReceivedAt: receivedAt) else {
                return .malformed
            }
            return .payload(payload)
        }
    }

    private func schedule(_ input: Input, after delay: Duration, in group: inout TaskGroup<Input>) {
        let deadline = environment.now().advanced(by: delay)
        group.addTask { [environment] in
            do {
                try await environment.sleep(deadline)
                return input
            } catch {
                return .cancelled
            }
        }
    }
}
