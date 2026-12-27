import Foundation
import Testing
@testable import Silicord

@Suite(.timeLimit(.minutes(1)))
struct GatewayProtocolTests {
    enum Malformed: CaseIterable {
        case binary
        case badJSON
        case invalidHello
        case duplicateHello
        case invalidSessionType
        case dispatchBeforeAuthentication
        case unexpectedResumed
        case backwardsSequence
        case invalidResumeURL

        var needsHello: Bool {
            switch self {
            case .duplicateHello, .unexpectedResumed, .backwardsSequence, .invalidResumeURL: true
            default: false
            }
        }
    }

    @Test(arguments: Malformed.allCases)
    func malformedOrUnexpectedFrameReconnects(_ malformed: Malformed) async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let socket = if malformed.needsHello { try await f.handshake() } else { try await f.sockets.socket(0) }

        switch malformed {
        case .binary: socket.injectBinary()
        case .badJSON: socket.inject("not JSON \(fixtureToken)")
        case .invalidHello: socket.inject(#"{"op":10,"d":{"heartbeat_interval":0}}"#)
        case .duplicateHello: socket.inject(gatewayHello)
        case .invalidSessionType: socket.inject(#"{"op":9,"d":null}"#)
        case .dispatchBeforeAuthentication: socket.inject(gatewayReady)
        case .unexpectedResumed: socket.inject(dispatch(41, name: "RESUMED"))
        case .backwardsSequence:
            try await socket.process(gatewayReady)
            socket.inject(dispatch(40))
        case .invalidResumeURL:
            socket.inject(gatewayReady.replacingOccurrences(of: "gateway-us-east1-b.discord.gg", with: "gateway.example"))
        }

        try await f.waitForTimer(firstBackoff)
        #expect(socket.closedWith == .retry)
        #expect(socket.writes.count == (malformed.needsHello ? 1 : 0))
        if malformed == .backwardsSequence {
            try await f.advance(firstBackoff)
            let next = try await f.handshake(socket: 1)
            #expect(next.writes == [GatewayOutput(opcode: 6, sequence: 41, resumeIsValid: true)])
        }
        await f.connection.shutdown()
    }

    @Test func unknownOpcodeAndUnsolicitedACKAreHarmless() async throws {
        let f = try GatewayFixture()
        _ = try await f.connection.start()
        let socket = try await f.sockets.socket(0)
        try await socket.process(#"{"op":900,"d":{"future":true}}"#)
        try await socket.process(gatewayACK)
        #expect(socket.writes.isEmpty)
        try await socket.process(gatewayHello)
        try await socket.waitForWrites(1)
        #expect(socket.writes == [GatewayOutput(opcode: 2, identifyIsValid: true)])
        await f.connection.shutdown()
    }

    @Test func gatewayURLValidation() {
        let rejected = [
            "https://gateway.discord.gg/", "wss://discord.gg/", "wss://gateway.discord.gg.evil.example/",
            "wss://gateway.discord.gg@evil.example/", "wss://evil.example@gateway.discord.gg/",
            "wss://gateway.discord.gg:444/", "wss://gateway.discord.gg/#fragment", "wss:///example",
            "wss://gateway..discord.gg/", "wss://%67ateway.discord.gg/", "wss://gateway.discord.gg/\n",
        ]
        for endpoint in rejected { #expect(gatewayURL(endpoint) == nil) }
        let normalized = gatewayURL("WSS://Gateway-US-East1-B.discord.gg:443/path?v=9&compress=zlib-stream")
        #expect(normalized?.absoluteString == "wss://gateway-us-east1-b.discord.gg/path?v=10&encoding=json")
    }

    @Test func endpointsAndFailuresDoNotExposeSecrets() async throws {
        let f = try GatewayFixture(endpoint: "wss://\(fixtureToken)@gateway.discord.gg/")
        let events = try await f.connection.start()
        var iterator = events.makeAsyncIterator()
        do {
            _ = try await iterator.next()
            Issue.record("Expected discovery to fail.")
        } catch {
            #expect(error as? DiscordGatewayError == .invalidDiscovery)
            let diagnostics = "\(error) \(String(reflecting: error)) \((error as NSError).userInfo)"
            let safe = !diagnostics.contains(fixtureToken)
            #expect(safe)
        }
        #expect(f.sockets.count == 0)

        let event = DiscordGatewayEvent(
            name: fixtureToken, sequence: 1, deliveryIndex: 1, sessionIndex: 1, payload: .malformed
        )
        var reflection = ""
        dump(f.connection, to: &reflection)
        dump(event, to: &reflection)
        let safe = !reflection.contains(fixtureToken) && !String(reflecting: event).contains(fixtureToken)
        #expect(safe)
        await f.connection.shutdown()
    }

    @Test func RESTAuthenticationRejectionIsTerminal() async throws {
        let f = try GatewayFixture(status: 401)
        let events = try await f.connection.start()
        var iterator = events.makeAsyncIterator()
        await #expect(throws: DiscordGatewayError.discoveryRejected(statusCode: 401)) {
            _ = try await iterator.next()
        }
        #expect(f.discovery.calls == 1)
        #expect(f.sockets.count == 0)
        await f.connection.shutdown()
    }
}
