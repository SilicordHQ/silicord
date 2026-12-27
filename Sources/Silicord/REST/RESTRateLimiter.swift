import Foundation

struct RESTClock: Sendable {
    typealias Instant = ContinuousClock.Instant

    var now: @Sendable () -> Instant = { ContinuousClock().now }
    var wallNow: @Sendable () -> Date = { Date() }
    var sleep: @Sendable (Instant) async throws -> Void = { try await ContinuousClock().sleep(until: $0) }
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
    }

    private struct Bucket {
        var remaining: Int?
        var resetAt: Instant?
        var blockedUntil: Instant?
        var revision: UInt64 = 0

        func isIdle(at now: Instant) -> Bool {
            resetAt.map { $0 <= now } != false && blockedUntil.map { $0 <= now } != false
        }
    }

    private struct Flight {
        let route: RouteKey
        let bucket: BucketKey
        let chargedRevision: UInt64?
    }

    private struct Waiter {
        let id: UUID
        let route: RouteKey
        let continuation: CheckedContinuation<UUID, any Error>
    }

    private let clock: RESTClock
    private let policy: Policy
    private var bindings: [RouteKey: String] = [:]
    private var buckets: [BucketKey: Bucket] = [:]
    private var flights: [UUID: Flight] = [:]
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

    func acquire(_ route: RouteKey) async throws -> UUID {
        let id = UUID()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(throwing: CancellationError())
                } else if authenticationRejected {
                    continuation.resume(throwing: DiscordRESTError.authenticationRejected)
                } else if queue.count >= policy.maximumQueued || !hasMetadataCapacity() {
                    continuation.resume(throwing: DiscordRESTError.overloaded)
                } else {
                    queue.append(Waiter(id: id, route: route, continuation: continuation))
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
               var bucket = buckets[flight.bucket], bucket.revision == revision,
               let remaining = bucket.remaining {
                bucket.remaining = remaining + 1
                buckets[flight.bucket] = bucket
            }
        }
        // A sent request may have spent server quota even without a response.
        drain()
    }

    func complete(
        _ id: UUID, response: HTTPURLResponse, payload: DiscordErrorPayload?
    ) -> RetryAdvice {
        let advice = advice(for: response, payload: payload)
        guard let flight = flights.removeValue(forKey: id) else { return advice }
        let now = clock.now()

        if response.statusCode == 401 { authenticationRejected = true }
        if response.statusCode == 401 || response.statusCode == 403
            || (response.statusCode == 429 && advice.scope != .shared) {
            invalid.append(now)
        }

        if response.statusCode == 429, advice.scope == .global {
            globalUntil = later(globalUntil, cooldown(for: advice, from: now))
        } else {
            observe(response, route: flight.route, advice: advice, now: now)
        }
        drain()
        return advice
    }

    private func observe(_ response: HTTPURLResponse, route: RouteKey, advice: RetryAdvice, now: Instant) {
        let previous = key(for: route)
        if let header = header("X-RateLimit-Bucket", in: response), !header.isEmpty, header.utf8.count <= 256 {
            bindings[route] = header
        }
        let key = key(for: route)
        var bucket = buckets[key, default: Bucket()]
        if case .provisional = previous, previous != key, let provisional = buckets.removeValue(forKey: previous) {
            bucket.blockedUntil = later(bucket.blockedUntil, provisional.blockedUntil)
            bucket.resetAt = later(bucket.resetAt, provisional.resetAt)
            if let remaining = provisional.remaining {
                bucket.remaining = min(remaining, bucket.remaining ?? remaining)
                bucket.revision &+= 1
            }
        }

        let limit = count("X-RateLimit-Limit", in: response)
        let reset = resetDelay(in: response)
        if let remaining = count("X-RateLimit-Remaining", in: response) {
            // Replies can arrive out of order. Never restore credits from a later
            // reply, and reserve room for flights not known to be in its snapshot.
            let available = max(0, min(limit ?? remaining, remaining) - inFlight(for: key))
            bucket.remaining = min(bucket.remaining ?? available, available)
            let delay = reset ?? 1
            bucket.resetAt = later(bucket.resetAt, now.advanced(by: .seconds(max(delay, 0.05))))
            bucket.revision &+= 1
        } else if let limit, let reset {
            // A limit is an upper bound, not a snapshot of available quota. If
            // no snapshot is known, wait for the advertised reset before probing.
            bucket.remaining = min(bucket.remaining ?? 0, limit)
            bucket.resetAt = later(bucket.resetAt, now.advanced(by: .seconds(max(reset, 0.05))))
            bucket.revision &+= 1
        }
        if response.statusCode == 429 {
            bucket.blockedUntil = later(bucket.blockedUntil, cooldown(for: advice, from: now))
        }
        if bindings[route] != nil || bucket.remaining != nil || bucket.blockedUntil != nil {
            buckets[key] = bucket
        }
    }

    private func key(for route: RouteKey) -> BucketKey {
        guard let binding = bindings[route] else { return .provisional(route) }
        return .named(binding, major: route.major)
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
            let globalReady = later(globalUntil, budgetDeadline)
            if let globalReady, globalReady > now {
                nextWake = earlier(nextWake, globalReady)
            } else if flights.count < policy.maximumInFlight {
                let key = key(for: waiter.route)
                var bucket = buckets[key, default: Bucket()]
                let active = inFlight(for: key)
                if let blocked = bucket.blockedUntil, blocked > now {
                    nextWake = earlier(nextWake, blocked)
                } else if let reset = bucket.resetAt, reset <= now, active == 0 {
                    // After expiry, admit one probe rather than assume the limit
                    // still applies or that late replies belong to the new window.
                    bucket.remaining = nil
                    bucket.resetAt = nil
                    bucket.revision &+= 1
                    buckets[key] = bucket
                    admit(waiter, key: key, bucket: bucket, now: now)
                    continue
                } else if let reset = bucket.resetAt, reset > now, bucket.remaining == 0 {
                    nextWake = earlier(nextWake, reset)
                } else if bucket.remaining.map({ $0 > 0 && (bucket.resetAt.map { $0 > now } ?? false) })
                            ?? (active == 0) {
                    admit(waiter, key: key, bucket: bucket, now: now)
                    continue
                }
            }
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
        if let remaining = bucket.remaining {
            bucket.remaining = remaining - 1
            chargedRevision = bucket.revision
            buckets[key] = bucket
        }
        starts.append((waiter.id, now))
        flights[waiter.id] = Flight(route: waiter.route, bucket: key, chargedRevision: chargedRevision)
        waiter.continuation.resume(returning: waiter.id)
    }

    private func hasMetadataCapacity() -> Bool {
        if bindings.count < policy.maximumTracked && buckets.count < policy.maximumTracked { return true }

        let now = clock.now()
        buckets = buckets.filter { !$0.value.isIdle(at: now) || inFlight(for: $0.key) > 0 }
        bindings = bindings.filter { route, name in
            buckets[.named(name, major: route.major)] != nil
        }
        return bindings.count < policy.maximumTracked && buckets.count < policy.maximumTracked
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

    private func advice(for response: HTTPURLResponse, payload: DiscordErrorPayload?) -> RetryAdvice {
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
            delay: specified ?? (scope == .global ? nil : resetDelay(in: response)), scope: scope
        )
    }

    private func resetDelay(in response: HTTPURLResponse) -> Double? {
        if let value = header("X-RateLimit-Reset-After", in: response), let delay = seconds(Double(value)) {
            return delay
        }
        guard let value = header("X-RateLimit-Reset", in: response),
              let timestamp = seconds(Double(value)) else { return nil }
        return seconds(max(0, timestamp - serverTime(response).timeIntervalSince1970))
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
