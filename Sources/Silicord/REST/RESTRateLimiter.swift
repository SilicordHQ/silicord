import Foundation

struct RESTClock: Sendable {
    typealias Instant = ContinuousClock.Instant

    var now: @Sendable () -> Instant = { ContinuousClock().now }
    var wallNow: @Sendable () -> Date = { Date() }
    var sleep: @Sendable (Instant) async throws -> Void = { try await ContinuousClock().sleep(until: $0) }
}

enum RESTRateLimitAdmissionError: Error {
    case deadline
    case retired
}

actor RESTRateLimiter {
    typealias Instant = RESTClock.Instant

    struct Policy: Sendable {
        // Discord's documented default. The invalid budget leaves headroom below
        // the IP-wide threshold, which a single client cannot observe in full.
        var startsPerSecond = 50
        var invalidBudget = 9_000
        var maximumInFlight = 16
        var maximumQueued = 256
        var maximumTracked = 4_096
        var stopOnUnauthorized = true
    }

    struct RouteKey: Hashable, Sendable {
        let method: DiscordHTTPMethod
        let template: [DiscordRoute.TemplateSegment]
        let major: [String]
    }

    struct RetryAdvice: Sendable {
        let delay: Double?
        let scope: DiscordRateLimitScope?

        var shouldRetry: Bool { delay.map { $0 <= 60 } ?? false }
    }

    private enum BucketKey: Hashable {
        case provisional(RouteKey)
        case named(String, major: [String])
        case guildEmoji(String)
    }

    private struct Window {
        var remaining: Int
        let resetAt: Instant
        let serverReset: Double?
        let hasRelativeTiming: Bool
    }

    private struct Bucket {
        // Having quota always implies a wake deadline. A missing window only
        // allows a single probe, not a replenishment of credits.
        var window: Window?
        var blockedUntil: Instant?
        var revision: UInt64 = 0

        func isIdle(at now: Instant) -> Bool {
            window.map { $0.resetAt <= now } != false && blockedUntil.map { $0 <= now } != false
        }
    }

    private struct Binding {
        let name: String
        let sequence: UInt64
    }

    private struct Flight {
        let route: RouteKey
        let bucket: BucketKey
        let chargedRevision: UInt64?
        let sequence: UInt64
        var retired = false
    }

    private struct Waiter {
        let id: UUID
        let route: RouteKey
        let deadline: Instant?
        let continuation: CheckedContinuation<UUID, any Error>
    }

    let clock: RESTClock
    private let policy: Policy
    private var bindings: [RouteKey: Binding] = [:]
    private var buckets: [BucketKey: Bucket] = [:]
    private var flights: [UUID: Flight] = [:]
    private var sequence: UInt64 = 0
    private var queue: [Waiter] = []
    private var starts: [(id: UUID, at: Instant)] = []
    private var invalid: ArraySlice<Instant> = []
    private var globalUntil: Instant?
    private var authenticationRejected = false
    private var timer: Task<Void, Never>?
    private var timerDeadline: Instant?

    init(clock: RESTClock = RESTClock(), policy: Policy = Policy()) {
        self.clock = clock
        self.policy = policy
    }

    deinit { timer?.cancel() }

    var queuedCount: Int { queue.count }

    var trackedRouteCount: Int { bindings.count + buckets.count }

    func acquire(_ route: RouteKey, deadline: Instant? = nil) async throws -> UUID {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if let deadline, deadline <= clock.now() {
                    continuation.resume(throwing: RESTRateLimitAdmissionError.deadline)
                } else if authenticationRejected {
                    continuation.resume(throwing: DiscordRESTError.authenticationRejected)
                } else if queue.count >= policy.maximumQueued || !hasMetadataCapacity(for: route) {
                    continuation.resume(throwing: DiscordRESTError.overloaded)
                } else {
                    queue.append(Waiter(id: id, route: route, deadline: deadline, continuation: continuation))
                    drain()
                }
            }
        } onCancel: {
            // Only cancellations create a task per request; timer waits are shared.
            Task { await self.cancel(id) }
        }
    }

    func abandon(_ id: UUID, sent: Bool) {
        guard let flight = flights.removeValue(forKey: id) else { return }
        if !sent {
            starts.removeAll { $0.id == id }
            if let revision = flight.chargedRevision,
               var bucket = buckets[flight.bucket], bucket.revision == revision {
                bucket.window?.remaining += 1
                buckets[flight.bucket] = bucket
            }
        }
        // A sent request may have spent server quota even without a response.
        drain()
    }

    func complete(
        _ id: UUID, response: HTTPURLResponse, payload: DiscordErrorPayload?
    ) -> RetryAdvice {
        let flight = flights.removeValue(forKey: id)
        let trustQuota: Bool = if case .guildEmoji? = flight?.bucket { false } else { true }
        let advice = advice(for: response, payload: payload, trustQuota: trustQuota)
        guard let flight else { return advice }
        let now = clock.now()

        if policy.stopOnUnauthorized, response.statusCode == 401 { authenticationRejected = true }
        if response.statusCode == 401 || response.statusCode == 403
            || (response.statusCode == 429 && advice.scope != .shared) {
            invalid.append(now)
        }

        if response.statusCode == 429, advice.scope == .global {
            globalUntil = later(globalUntil, cooldown(for: advice, from: now))
        } else if !flight.retired {
            // A late reply cannot recreate state for an expired credential.
            if trustQuota {
                observe(response, flight: flight, advice: advice, now: now)
            } else if response.statusCode == 429 {
                // Discord documents per-guild emoji limits with unreliable quota headers.
                // Keep one probe in flight per guild and share the observed cooldown.
                var bucket = buckets[flight.bucket, default: Bucket()]
                bucket.blockedUntil = later(bucket.blockedUntil, cooldown(for: advice, from: now))
                buckets[flight.bucket] = bucket
            }
        }
        drain()
        return advice
    }

    func retire(majors: Set<[String]>) {
        guard !majors.isEmpty else { return }
        queue.removeAll { waiter in
            guard majors.contains(waiter.route.major) else { return false }
            waiter.continuation.resume(throwing: RESTRateLimitAdmissionError.retired)
            return true
        }
        for (id, flight) in flights where majors.contains(flight.route.major) {
            flights[id]?.retired = true
        }
        bindings = bindings.filter { !majors.contains($0.key.major) }
        buckets = buckets.filter { key, _ in
            switch key {
            case .provisional(let route): !majors.contains(route.major)
            case .named(_, let major): !majors.contains(major)
            case .guildEmoji: true
            }
        }
        drain()
    }

    private func observe(_ response: HTTPURLResponse, flight: Flight, advice: RetryAdvice, now: Instant) {
        let route = flight.route
        let previous = key(for: route)
        // A reply without a bucket ID cannot move quota or a cooldown onto
        // a newer binding. A provisional flight can use a subsequently learned ID.
        var key = switch flight.bucket {
        case .named, .guildEmoji: flight.bucket
        case .provisional: previous
        }
        var rebound = false
        if let header = header("X-RateLimit-Bucket", in: response), !header.isEmpty, header.utf8.count <= 256 {
            key = .named(header, major: route.major)
            // Apply late replies to their reported bucket without letting an
            // earlier admission overwrite a newer binding for the route.
            if bindings[route].map({ flight.sequence > $0.sequence }) != false {
                bindings[route] = Binding(name: header, sequence: flight.sequence)
                rebound = previous != key
            }
        }
        var bucket = buckets[key, default: Bucket()]

        if key != previous, rebound || flight.bucket != key, var window = bucket.window {
            // Discovery can reveal that an already-dispatched request spent a
            // credit here, even when its reply omits Remaining. Count siblings
            // first associated with this bucket by the same binding update, too.
            let completed = flight.bucket == key ? 0 : 1
            let siblings = rebound ? flights.values.count { $0.route == route && $0.bucket != key } : 0
            window.remaining = max(0, window.remaining - completed - siblings)
            bucket.window = window
            bucket.revision &+= 1
        }
        if rebound, case .provisional = previous, let provisional = buckets.removeValue(forKey: previous) {
            bucket.blockedUntil = later(bucket.blockedUntil, provisional.blockedUntil)
            if let other = provisional.window {
                let current = bucket.window ?? other
                bucket.window = Window(
                    remaining: min(current.remaining, other.remaining),
                    resetAt: max(current.resetAt, other.resetAt),
                    serverReset: current.serverReset == other.serverReset ? current.serverReset : nil,
                    hasRelativeTiming: current.serverReset == other.serverReset
                        && (current.hasRelativeTiming || other.hasRelativeTiming)
                )
                bucket.revision &+= 1
            }
        }

        observeQuota(response, for: key, bucket: &bucket, now: now)
        if response.statusCode == 429 {
            bucket.blockedUntil = later(bucket.blockedUntil, cooldown(for: advice, from: now))
        }
        if case .named = key {
            buckets[key] = bucket
        } else if bucket.window != nil || bucket.blockedUntil != nil {
            buckets[key] = bucket
        }
    }

    private func observeQuota(_ response: HTTPURLResponse, for key: BucketKey, bucket: inout Bucket, now: Instant) {
        let remaining = count("X-RateLimit-Remaining", in: response)
        let limit = count("X-RateLimit-Limit", in: response)
        let relative = relativeReset(in: response)
        let serverReset = absoluteReset(in: response)
        let delay = relative ?? serverReset.flatMap { absoluteDelay($0, in: response) }
        guard remaining != nil || (limit != nil && delay != nil) else { return }

        var prior = bucket.window
        if let serverReset, let existing = prior, let knownReset = existing.serverReset {
            if serverReset < knownReset { return }
            // Before the prior deadline, a different reset header cannot grant
            // more credits. A relative deadline also lets us discard late
            // reports of the same expired window without relying on wall time.
            if existing.resetAt <= now {
                if serverReset > knownReset { prior = nil }
                else if existing.hasRelativeTiming { return }
            }
        }

        let available: Int
        if let remaining {
            // Reserve for flights not known to be in the snapshot. Within a
            // window, replies can only decrease the locally available quota.
            available = max(0, min(limit ?? remaining, remaining) - inFlight(for: key))
        } else {
            // A limit is an upper bound, not a snapshot of available quota. If
            // no snapshot is known, wait for the advertised reset before probing.
            available = min(prior?.remaining ?? 0, limit ?? 0)
        }

        let resetAt: Instant
        let sameWindow = serverReset != nil && serverReset == prior?.serverReset
        if let prior, (sameWindow && (prior.hasRelativeTiming || relative == nil)) || (delay == nil && prior.resetAt > now) {
            resetAt = prior.resetAt
        } else {
            // Malformed or absent timing gets a bounded hold and another
            // single probe at expiry. Never infer a new window's capacity.
            resetAt = max(prior?.resetAt ?? now, now.advanced(by: .seconds(max(delay ?? 1, 0.05))))
        }
        bucket.window = Window(
            remaining: min(prior?.remaining ?? available, available),
            resetAt: resetAt,
            serverReset: serverReset ?? prior?.serverReset,
            hasRelativeTiming: relative != nil || (prior?.hasRelativeTiming == true && (serverReset == nil || sameWindow))
        )
        bucket.revision &+= 1
    }

    private func key(for route: RouteKey) -> BucketKey {
        if route.template.first == .literal("guilds"),
           route.template.starts(with: [.literal("guilds"), .majorParameter, .literal("emojis")]),
           let guild = route.major.first {
            return .guildEmoji(guild)
        }
        guard let binding = bindings[route] else { return .provisional(route) }
        return .named(binding.name, major: route.major)
    }

    private func inFlight(for bucket: BucketKey) -> Int {
        flights.values.count { $0.bucket == bucket || key(for: $0.route) == bucket }
    }

    private func cancel(_ id: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == id }) else { return }
        let waiter = queue.remove(at: index)
        waiter.continuation.resume(throwing: CancellationError())
        drain()
    }

    private func drain() {
        let now = clock.now()
        if authenticationRejected {
            let pending = queue
            queue.removeAll()
            for waiter in pending { waiter.continuation.resume(throwing: DiscordRESTError.authenticationRejected) }
            schedule(nil)
            return
        }

        starts.removeAll { $0.at.advanced(by: .seconds(1)) <= now }
        while let first = invalid.first, first.advanced(by: .seconds(600)) <= now {
            invalid.removeFirst()
        }
        if invalid.startIndex >= 1_024 { invalid = Array(invalid)[...] }

        var nextWake: Instant?
        var pending: [Waiter] = []
        for waiter in queue {
            if let deadline = waiter.deadline, deadline <= now {
                waiter.continuation.resume(throwing: RESTRateLimitAdmissionError.deadline)
                continue
            }
            let globalReady = later(globalUntil, budgetDeadline)
            if let globalReady, globalReady > now {
                nextWake = earlier(nextWake, globalReady)
            } else if flights.count < policy.maximumInFlight {
                let key = key(for: waiter.route)
                var bucket = buckets[key, default: Bucket()]
                let active = inFlight(for: key)
                if let blocked = bucket.blockedUntil, blocked > now {
                    nextWake = earlier(nextWake, blocked)
                } else if let window = bucket.window, window.resetAt > now {
                    if window.remaining > 0 {
                        admit(waiter, key: key, bucket: bucket, now: now)
                        continue
                    }
                    nextWake = earlier(nextWake, window.resetAt)
                } else if active == 0 {
                    // An unknown or expired window admits one probe, after all
                    // flights charged to the previous window have finished.
                    if bucket.window != nil {
                        bucket.window = nil
                        bucket.revision &+= 1
                        buckets[key] = bucket
                    }
                    admit(waiter, key: key, bucket: bucket, now: now)
                    continue
                }
            }
            if let deadline = waiter.deadline { nextWake = earlier(nextWake, deadline) }
            pending.append(waiter)
        }
        queue = pending
        schedule(nextWake)
    }

    private var budgetDeadline: Instant? {
        let start = starts.count >= policy.startsPerSecond ? starts.first?.at.advanced(by: .seconds(1)) : nil
        let bad = invalid.count >= policy.invalidBudget
            ? invalid[invalid.endIndex - policy.invalidBudget].advanced(by: .seconds(600)) : nil
        return later(start, bad)
    }

    private func admit(_ waiter: Waiter, key: BucketKey, bucket: Bucket, now: Instant) {
        var bucket = bucket
        var chargedRevision: UInt64?
        if bucket.window != nil {
            bucket.window?.remaining -= 1
            chargedRevision = bucket.revision
            buckets[key] = bucket
        }
        starts.append((waiter.id, now))
        sequence &+= 1
        flights[waiter.id] = Flight(
            route: waiter.route, bucket: key, chargedRevision: chargedRevision, sequence: sequence
        )
        waiter.continuation.resume(returning: waiter.id)
    }

    private func hasMetadataCapacity(for route: RouteKey) -> Bool {
        let requested = key(for: route)
        let threshold = policy.maximumTracked
        let tracked = buckets[requested] != nil
        if bindings.count < threshold && buckets.count < threshold { return true }
        // Known routes do not need another entry to admit work. If replies
        // grow the cache past the threshold, even known routes face backpressure.
        if tracked && bindings.count <= threshold && buckets.count <= threshold { return true }

        let now = clock.now()
        var protected = Set(queue.map { key(for: $0.route) })
        protected.insert(requested)
        for flight in flights.values {
            protected.insert(flight.bucket)
            protected.insert(key(for: flight.route))
        }
        buckets = buckets.filter { protected.contains($0.key) || !$0.value.isIdle(at: now) }
        bindings = bindings.filter { route, binding in
            buckets[.named(binding.name, major: route.major)] != nil
        }
        let maximum = tracked ? threshold : threshold - 1
        return bindings.count <= maximum && buckets.count <= maximum
    }

    private func schedule(_ deadline: Instant?) {
        guard deadline != timerDeadline else { return }
        timer?.cancel()
        timer = nil
        timerDeadline = deadline
        guard let deadline else { return }
        timer = Task { [weak self, clock] in
            do {
                try await clock.sleep(deadline)
                await self?.wake()
            } catch {
                // Rescheduling or releasing the limiter cancelled this timer.
            }
        }
    }

    private func wake() {
        guard !Task.isCancelled else { return }
        timer = nil
        timerDeadline = nil
        drain()
    }

    private func advice(
        for response: HTTPURLResponse, payload: DiscordErrorPayload?, trustQuota: Bool
    ) -> RetryAdvice {
        guard response.statusCode == 429 else { return RetryAdvice(delay: nil, scope: nil) }
        var scope = header("X-RateLimit-Scope", in: response).flatMap {
            DiscordRateLimitScope(rawValue: $0.lowercased())
        }
        if header("X-RateLimit-Global", in: response)?.lowercased() == "true" || payload?.global == true {
            scope = .global
        }
        let retryHeader = header("Retry-After", in: response).flatMap { value in
            seconds(Double(value)) ?? httpDate(value).flatMap { seconds(max(0, $0.timeIntervalSince(serverTime(response)))) }
        }
        let specified = later(retryHeader, seconds(payload?.retryAfter))
        return RetryAdvice(
            delay: specified ?? (!trustQuota || scope == .global ? nil : resetDelay(in: response)), scope: scope
        )
    }

    private func resetDelay(in response: HTTPURLResponse) -> Double? {
        relativeReset(in: response) ?? absoluteReset(in: response).flatMap { absoluteDelay($0, in: response) }
    }

    private func relativeReset(in response: HTTPURLResponse) -> Double? {
        header("X-RateLimit-Reset-After", in: response).flatMap { seconds(Double($0)) }
    }

    private func absoluteReset(in response: HTTPURLResponse) -> Double? {
        header("X-RateLimit-Reset", in: response).flatMap { seconds(Double($0)) }
    }

    private func absoluteDelay(_ timestamp: Double, in response: HTTPURLResponse) -> Double? {
        seconds(max(0, timestamp - serverTime(response).timeIntervalSince1970))
    }

    private func serverTime(_ response: HTTPURLResponse) -> Date {
        header("Date", in: response).flatMap(httpDate) ?? clock.wallNow()
    }

    private func cooldown(for advice: RetryAdvice, from now: Instant) -> Instant {
        // Missing timing does not authorize a retry. Temporarily hold other
        // requests to the affected scope rather than immediately probing again.
        now.advanced(by: .seconds(max(advice.delay ?? 5, 0.05)))
    }

    private func header(_ name: String, in response: HTTPURLResponse) -> String? {
        response.value(forHTTPHeaderField: name)?.trimmingCharacters(in: .whitespaces)
    }

    private func count(_ name: String, in response: HTTPURLResponse) -> Int? {
        guard let text = header(name, in: response),
              text.utf8.allSatisfy({ (0x30...0x39).contains($0) }) else { return nil }
        return Int(text)
    }

    private func seconds(_ value: Double?) -> Double? {
        // Bound conversion to a representable clock duration. Non-finite and
        // implausibly large values are not usable protocol timing.
        guard let value, value >= 0, value <= 10_000_000_000 else { return nil }
        return value
    }

    private func httpDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter.date(from: value)
    }
}

private func later<T: Comparable>(_ lhs: T?, _ rhs: T?) -> T? {
    guard let lhs, let rhs else { return lhs ?? rhs }
    return max(lhs, rhs)
}

private func earlier<T: Comparable>(_ lhs: T?, _ rhs: T) -> T {
    lhs.map { min($0, rhs) } ?? rhs
}
