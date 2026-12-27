import Foundation
import Synchronization

enum GatewayFrame: Sendable, CustomDebugStringConvertible, CustomReflectable {
    case text(String)
    case binary

    // Incoming text can carry interaction response credentials before decoding.
    var debugDescription: String {
        switch self {
        case .text: "GatewayFrame.text"
        case .binary: "GatewayFrame.binary"
        }
    }

    var customMirror: Mirror { Mirror(self, children: [:], displayStyle: .enum) }
}

enum GatewaySocketClose: Sendable {
    case shutdown
    case retry
}

/// Close is idempotent and must unblock both in-flight operations. Socket errors are
/// reduced to a numeric close code before they leave the transport.
protocol GatewaySocket: Sendable {
    func receive() async throws(GatewaySocketFailure) -> GatewayFrame
    func send(_ text: String) async throws(GatewaySocketFailure)
    func close(_ mode: GatewaySocketClose)
    func waitUntilClosed() async
}

struct GatewaySocketFailure: Error {
    var code: Int? = nil
}

struct GatewayEnvironment: Sendable {
    let now: @Sendable () -> ContinuousClock.Instant
    let sleep: @Sendable (ContinuousClock.Instant) async throws -> Void
    let random: @Sendable () -> Double
    let open: @Sendable (URL) -> any GatewaySocket

    static let live = Self(
        now: { ContinuousClock().now },
        sleep: { try await ContinuousClock().sleep(until: $0) },
        random: { Double.random(in: 0..<1) },
        open: { NativeGatewaySocket(url: $0) }
    )
}

private final class NativeGatewaySocket: GatewaySocket {
    private let session: URLSession
    private let task: URLSessionWebSocketTask
    private let delegate: GatewaySocketDelegate
    private let closing = Mutex(false)

    init(url: URL) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let delegate = GatewaySocketDelegate()
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        self.delegate = delegate
        self.session = session
        task = session.webSocketTask(with: url)
        task.maximumMessageSize = gatewayMaximumFrameBytes
        task.resume()
    }

    func receive() async throws(GatewaySocketFailure) -> GatewayFrame {
        do {
            switch try await task.receive() {
            case .string(let text): return .text(text)
            case .data: return .binary
            @unknown default: return .binary
            }
        } catch {
            throw GatewaySocketFailure(code: await delegate.completionCode())
        }
    }

    func send(_ text: String) async throws(GatewaySocketFailure) {
        do {
            try await task.send(.string(text))
        } catch {
            throw GatewaySocketFailure(code: await delegate.completionCode())
        }
    }

    func close(_ mode: GatewaySocketClose) {
        closing.withLock { closing in
            guard !closing else { return }
            closing = true
            // A recoverable failure must not invalidate the Discord session.
            task.cancel(with: mode == .shutdown ? .normalClosure : .internalServerError, reason: nil)
            session.finishTasksAndInvalidate()
        }
    }

    func waitUntilClosed() async {
        _ = await delegate.completionCode()
    }
}

let gatewayMaximumFrameBytes = 16 * 1024 * 1024

private final class GatewaySocketDelegate: NSObject, URLSessionWebSocketDelegate {
    private enum Completion {
        case pending([CheckedContinuation<Int?, Never>])
        case done(Int?)
    }

    private let completion = Mutex(Completion.pending([]))

    func completionCode() async -> Int? {
        await withCheckedContinuation { continuation in
            completion.withLock {
                switch $0 {
                case .pending(var waiters):
                    waiters.append(continuation)
                    $0 = .pending(waiters)
                case .done(let code):
                    continuation.resume(returning: code)
                }
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let code = (task as? URLSessionWebSocketTask)?.closeCode
        let received = code == .invalid ? nil : code?.rawValue
        let waiters = completion.withLock { state -> [CheckedContinuation<Int?, Never>] in
            guard case .pending(let waiters) = state else { return [] }
            state = .done(received)
            return waiters
        }
        for waiter in waiters { waiter.resume(returning: received) }
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
