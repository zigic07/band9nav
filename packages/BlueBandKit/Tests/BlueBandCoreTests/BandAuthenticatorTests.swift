import CryptoSwift
import Foundation
import XCTest
import BlueBandCrypto
import BlueBandProtocol
@testable import BlueBandCore

final class BandAuthenticatorTests: XCTestCase {
    private let authKey = try! AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init)))
    private let phoneNonce = Data((0x20..<0x30).map(UInt8.init))
    private let watchNonce = Data((0x30..<0x40).map(UInt8.init))

    func testSuccessfulTranscriptReturnsKeysAndSendsTwoSteps() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let watchHMAC = SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
        let transport = ScriptedAuthTransport(responsesBySend: [
            [watchNonceMessage(hmac: watchHMAC)],
            [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))]
        ])
        let result = try await subject().authenticate(authKey: authKey, transport: transport)
        let sentCount = await transport.sentMessages.count
        XCTAssertEqual(result.keys, keys)
        XCTAssertEqual(sentCount, 2)
    }

    func testInvalidWatchHMACClosesTransport() async {
        let transport = ScriptedAuthTransport(responsesBySend: [
            [watchNonceMessage(hmac: Data(repeating: 0, count: 32))]
        ])
        do {
            _ = try await subject().authenticate(authKey: authKey, transport: transport)
            XCTFail("Expected mismatch")
        } catch {
            XCTAssertEqual(error as? BandAuthenticationError, .hmacMismatch)
        }
        let closed = await transport.isClosed
        XCTAssertTrue(closed)
    }

    func testTimeoutClosesTransport() async {
        let transport = ScriptedAuthTransport(responsesBySend: [])
        let subject = BandAuthenticator(
            timeout: .milliseconds(5),
            nonceGenerator: { self.phoneNonce },
            device: fixedDevice,
            cipher: CryptoSwiftAESBlockCipher()
        )
        do {
            _ = try await subject.authenticate(authKey: authKey, transport: transport)
            XCTFail("Expected timeout")
        } catch {
            XCTAssertEqual(error as? BandAuthenticationError, .timeout)
        }
        let closed = await transport.isClosed
        XCTAssertTrue(closed)
    }

    /// A Band whose session is held by another app connects but never answers the configuration.
    func testABandThatNeverAcceptsTheSessionCannotOutlastTheTimeLimitOrACancellation() async throws {
        for isCancelled in [false, true] {
            let transport = SilentConfigurationTransport()
            let subject = BandAuthenticator(
                timeout: isCancelled ? .seconds(60) : .milliseconds(20),
                nonceGenerator: { self.phoneNonce },
                device: fixedDevice,
                cipher: CryptoSwiftAESBlockCipher()
            )
            let ended = expectation(description: "sign-in ended, cancelled: \(isCancelled)")
            let signIn = Task {
                defer { ended.fulfill() }
                do {
                    _ = try await subject.authenticate(authKey: authKey, transport: transport)
                    XCTFail("Expected the sign-in to end")
                } catch {
                    XCTAssertEqual(error as? BandAuthenticationError, isCancelled ? nil : .timeout)
                }
            }
            await transport.waitUntilConfiguring()
            if isCancelled { signIn.cancel() }
            await fulfillment(of: [ended], timeout: 2)
            await transport.close()
        }
    }

    /// Both messages were computed by a separate AES-CCM/HKDF model (ADR 0025). The iOS one is what
    /// every ordinary connection has always sent.
    func testSignInMessageForEachIdentityMatchesAnIndependentVector() async throws {
        let shared = "0801101b1a5082024d0a203066f286877f7d2f104dfd1423a2d34cf79dd10a05d4c5074ab43507b1960f331229"
        let tail = "e9f4675834b1a7d7ec3fbf815e32e0298ee9abdbc4e172a98eda7b752ce86b4cedbdbf"
        let expected: [(platform: CompanionPlatform?, hex: String)] = [
            (nil, shared + "0bda" + tail + "7d911beb"),
            (.iOS, shared + "0bda" + tail + "7d911beb"),
            (.android, shared + "0bdb" + tail + "5cc4b3f0"),
        ]
        for (platform, hex) in expected {
            let transport = ScriptedAuthTransport(responsesBySend: [
                [watchNonceMessage(hmac: try validWatchHMAC())],
                [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))]
            ])
            if let platform {
                _ = try await subject().authenticate(authKey: authKey, transport: transport, platform: platform)
            } else {
                _ = try await subject().authenticate(authKey: authKey, transport: transport)
            }
            let sent = await transport.sentMessages
            XCTAssertEqual(sent.last?.body.map { String(format: "%02x", $0) }.joined(), hex)
        }
    }

    func testSilenceAfterTheIdentityIsToldApartFromSilenceBeforeIt() async throws {
        let cases: [(answersNonce: Bool, expected: BandAuthenticationError)] = [(false, .timeout), (true, .unanswered)]
        for (answersNonce, expected) in cases {
            let transport = ScriptedAuthTransport(
                responsesBySend: answersNonce ? [[watchNonceMessage(hmac: try validWatchHMAC())]] : []
            )
            do {
                _ = try await subject(timeout: .milliseconds(300)).authenticate(authKey: authKey, transport: transport)
                XCTFail("Expected the limit to end the sign-in")
            } catch {
                XCTAssertEqual(error as? BandAuthenticationError, expected)
            }
            let closed = await transport.isClosed
            XCTAssertTrue(closed)
        }
    }

    func testCancellingASignInIsNotReportedAsALostLink() async throws {
        for answersNonce in [false, true] {
            let transport = ScriptedAuthTransport(
                responsesBySend: answersNonce ? [[watchNonceMessage(hmac: try validWatchHMAC())]] : []
            )
            let subject = subject(timeout: .seconds(30))
            let signIn = Task { try await subject.authenticate(authKey: authKey, transport: transport) }
            while await transport.sentMessages.count < (answersNonce ? 2 : 1) {
                try await Task.sleep(for: .milliseconds(2))
            }

            signIn.cancel()

            do {
                _ = try await signIn.value
                XCTFail("Expected the cancellation to end the sign-in")
            } catch {
                XCTAssertTrue(error is CancellationError, "\(error)")
            }
        }
    }

    func testLinkEndingAfterTheIdentityWasSentIsToldApartFromOneThatEndedBefore() async throws {
        let cases: [(sends: Int, error: Swift.Error?, expected: BandAuthenticationError)] = [
            (1, nil, .disconnected), (2, nil, .linkLost), (2, ScriptedLinkError.dropped, .linkLost),
        ]
        for (sends, streamError, expected) in cases {
            let transport = ScriptedAuthTransport(
                responsesBySend: sends == 1 ? [] : [[watchNonceMessage(hmac: try validWatchHMAC())]],
                endsAfterSends: sends,
                endError: streamError
            )
            do {
                _ = try await subject().authenticate(authKey: authKey, transport: transport)
                XCTFail("Expected the link to end")
            } catch {
                XCTAssertEqual(error as? BandAuthenticationError, expected)
            }
        }
    }

    private func validWatchHMAC() throws -> Data {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        return SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
    }

    private var fixedDevice: AuthDeviceDescriptor {
        AuthDeviceDescriptor(apiLevel: 17, phoneName: "BlueBandMap iPhone", region: "US")
    }

    private func subject(timeout: Duration = .seconds(1)) -> BandAuthenticator {
        BandAuthenticator(
            timeout: timeout,
            nonceGenerator: { self.phoneNonce },
            device: fixedDevice,
            cipher: CryptoSwiftAESBlockCipher()
        )
    }

    private func watchNonceMessage(hmac: Data) -> BandTransportMessage {
        let authBody = Data([0xFA, 0x01, 0x34, 0x0A, 0x10]) + watchNonce + Data([0x12, 0x20]) + hmac
        return BandTransportMessage(
            channel: 1,
            opcode: 1,
            body: BandCommand(type: 1, subtype: 26, bodyField: 3, body: authBody).encode()
        )
    }
}

private struct CryptoSwiftAESBlockCipher: AESBlockCipher {
    func encrypt(block: Data, key: Data) throws -> Data {
        let aes = try AES(key: Array(key), blockMode: ECB(), padding: .noPadding)
        return Data(try aes.encrypt(Array(block)))
    }
}

private enum ScriptedLinkError: Swift.Error { case dropped }

private actor ScriptedAuthTransport: BandTransportProtocol {
    private let stream: AsyncThrowingStream<BandTransportMessage, Error>
    private let continuation: AsyncThrowingStream<BandTransportMessage, Error>.Continuation
    private var responsesBySend: [[BandTransportMessage]]
    private(set) var sentMessages: [BandTransportMessage] = []
    private(set) var isClosed = false
    private let endsAfterSends: Int?
    private let endError: Swift.Error?

    init(responsesBySend: [[BandTransportMessage]], endsAfterSends: Int? = nil, endError: Swift.Error? = nil) {
        self.responsesBySend = responsesBySend
        self.endsAfterSends = endsAfterSends
        self.endError = endError
        var continuation: AsyncThrowingStream<BandTransportMessage, Error>.Continuation!
        stream = AsyncThrowingStream { continuation = $0 }
        self.continuation = continuation
    }

    func configure() async throws {}
    func send(channel: UInt8, opcode: UInt8, body: Data) async throws {
        sentMessages.append(BandTransportMessage(channel: channel, opcode: opcode, body: body))
        if !responsesBySend.isEmpty { responsesBySend.removeFirst().forEach { continuation.yield($0) } }
        if sentMessages.count == endsAfterSends { continuation.finish(throwing: endError) }
    }
    func incoming() async -> AsyncThrowingStream<BandTransportMessage, Error> { stream }
    func close() async { isClosed = true; continuation.finish() }
}

/// `configure()` waits like `BandTransport.configure()`: only an answer or `close()` ends it.
private actor SilentConfigurationTransport: BandTransportProtocol {
    private var configuration: CheckedContinuation<Void, Swift.Error>?
    private var observer: CheckedContinuation<Void, Never>?
    private var isClosed = false

    func configure() async throws {
        guard !isClosed else { throw ScriptedLinkError.dropped }
        observer?.resume()
        observer = nil
        try await withCheckedThrowingContinuation { configuration = $0 }
    }
    func waitUntilConfiguring() async {
        guard configuration == nil, !isClosed else { return }
        await withCheckedContinuation { observer = $0 }
    }
    func send(channel: UInt8, opcode: UInt8, body: Data) async throws {}
    func incoming() async -> AsyncThrowingStream<BandTransportMessage, Error> { AsyncThrowingStream { $0.finish() } }
    func close() async {
        isClosed = true
        // The time limit can pass before the exchange got as far as `configure()`.
        observer?.resume()
        observer = nil
        configuration?.resume(throwing: ScriptedLinkError.dropped)
        configuration = nil
    }
}
