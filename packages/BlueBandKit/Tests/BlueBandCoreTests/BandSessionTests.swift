import CryptoSwift
import Foundation
import XCTest
import BlueBandCrypto
@testable import BlueBandProtocol
@testable import BlueBandCore

final class BandSessionTests: XCTestCase {
    private let authKey = try! AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init)))
    private let phoneNonce = Data((0x20..<0x30).map(UInt8.init))
    private let watchNonce = Data((0x30..<0x40).map(UInt8.init))
    private let identity = ThirdPartyAppIdentity(
        packageName: "dev.lordierclaw.bluebandmap.band",
        fingerprint: Data([0x10, 0x20, 0x30])
    )

    func testConnectRetriesOnceOnlyForInitialHMACMismatch() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let hmac = SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
        let first = SessionTransport(responses: [[watchMessage(hmac: Data(repeating: 0, count: 32))]])
        let second = SessionTransport(responses: [
            [watchMessage(hmac: hmac)],
            [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))]
        ])
        let central = SessionCentral()
        let factory = TransportFactory([first, second])
        let session = makeSession(central: central, factory: factory)

        try await session.connect(
            candidate: BandCandidate(id: UUID(), name: "Xiaomi Smart Band 10", rssi: -42),
            authKey: authKey
        )

        let connectionCount = await central.count()
        let firstClosed = await first.closed()
        let secondClosed = await second.closed()
        let state = await session.state()
        XCTAssertEqual(connectionCount, 2)
        XCTAssertTrue(firstClosed)
        XCTAssertFalse(secondClosed)
        XCTAssertEqual(state, .readingDeviceProof)
    }

    func testDisconnectClearsKeysAndReturnsIdle() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let hmac = SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
        let transport = SessionTransport(responses: [
            [watchMessage(hmac: hmac)],
            [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))]
        ])
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 10", rssi: -50), authKey: authKey)
        await session.disconnect()
        let state = await session.state()
        let closed = await transport.closed()
        XCTAssertEqual(state, .idle)
        XCTAssertTrue(closed)
        do {
            _ = try await session.requestProofData()
            XCTFail("Expected not connected")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .notConnected)
        }
    }

    func testNormalIncomingEndTerminatesPendingAwaitedSendAndClearsBandSession() async throws {
        try await assertIncomingTermination(throwing: nil)
    }

    func testThrowingIncomingEndTerminatesPendingAwaitedSendAndClearsBandSession() async throws {
        try await assertIncomingTermination(throwing: SessionStreamError.failed)
    }

    private func assertIncomingTermination(throwing streamError: Swift.Error?) async throws {
        let transport = try readyTransport(suspendSendNumber: 7)
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 10", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()
        var events = await session.interconnectEvents().makeAsyncIterator()
        await transport.yield(BandTransportMessage(
            channel: 1,
            opcode: 1,
            body: ThirdPartyAppCodec.statusRequestForTesting(identity).encode()
        ))
        await transport.waitForSendCount(6)
        let connected = await events.next()
        XCTAssertEqual(connected, .connected)

        let completed = expectation(description: "physical stream termination resumes pending send")
        let result = Task<Result<String, Swift.Error>, Never> {
            defer { completed.fulfill() }
            do {
                return .success(try await session.sendAwaitingAcknowledgement(topic: "system.echo", body: [:]))
            } catch {
                return .failure(error)
            }
        }
        await transport.waitForSendCount(7)
        if let streamError {
            await transport.finishIncoming(throwing: streamError)
        } else {
            await transport.finishIncoming()
        }
        await fulfillment(of: [completed], timeout: 0.1)

        let stateAfterEnd = await session.state()
        do {
            _ = try await session.send(topic: "after.end", body: [:])
            XCTFail("Expected not connected after physical stream termination")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .notConnected)
        }
        await waitForLog(session, containing: "link result=lost")

        await transport.releaseSuspendedSend()
        await session.disconnect()
        let outcome = await result.value
        guard case let .failure(error) = outcome else {
            return XCTFail("Expected disconnected pending delivery")
        }
        var remainingEvents: [InterconnectEvent] = []
        while let event = await events.next() { remainingEvents.append(event) }
        XCTAssertEqual(error as? InterconnectDeliveryError, .disconnected)
        XCTAssertEqual(stateAfterEnd, .idle)
        XCTAssertEqual(remainingEvents, [.disconnected])
    }

    func testLaunchApplicationListsAppsThenLaunchesTheInstalledPackageWithItsSha() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        let launch = Task { try await session.launchApplication(timeout: .seconds(2)) }
        await transport.waitForSendCount(6)
        let firstSent = await transport.sentBodies()
        let listRequest = try SessionCrypto.cryptCTR(
            try XCTUnwrap(firstSent.last), key: keys.encryptKey, cipher: SessionAESBlockCipher())
        XCTAssertEqual(listRequest, ThirdPartyAppCodec.appListRequest.encode())

        await transport.yield(BandTransportMessage(channel: 1, opcode: 1, body: appList([
            ThirdPartyAppIdentity(packageName: "com.other.app", fingerprint: Data([0x99])),
            identity
        ]).encode()))
        let result = try await launch.value

        XCTAssertEqual(result, .launched)
        let sent = await transport.sentBodies()
        XCTAssertEqual(sent.count, 7)
        let launchCommand = try SessionCrypto.cryptCTR(
            try XCTUnwrap(sent.last), key: keys.encryptKey, cipher: SessionAESBlockCipher())
        XCTAssertEqual(launchCommand, ThirdPartyAppCodec.launch(identity: identity).encode())
        await session.disconnect()
    }

    func testLaunchApplicationReportsMissingPackageWithoutSendingLaunch() async throws {
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        let launch = Task { try await session.launchApplication(timeout: .seconds(2)) }
        await transport.waitForSendCount(6)
        await transport.yield(BandTransportMessage(channel: 1, opcode: 1, body: appList([
            ThirdPartyAppIdentity(packageName: "com.other.app", fingerprint: Data([0x99]))
        ]).encode()))

        let result = try await launch.value
        XCTAssertEqual(result, .notInstalled)
        XCTAssertEqual(logLines(session).last, "launch result=notInstalled")
        let sendCount = await transport.sentBodies().count
        XCTAssertEqual(sendCount, 6)
        await session.disconnect()
    }

    func testLaunchApplicationGivesUpWhenTheBandDoesNotAnswerTheList() async throws {
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        let result = try await session.launchApplication(timeout: .milliseconds(50))

        XCTAssertEqual(result, .noAnswer)
        XCTAssertEqual(logLines(session).last, "launch result=noAnswer")
        await session.disconnect()
    }

    func testLaunchApplicationDoesNotTakeARefusedListForAnEmptyOne() async throws {
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: band, authKey: authKey)
        _ = try await session.requestProofData()
        let launch = Task { try await session.launchApplication(timeout: .seconds(30)) }
        await waitForLog(session, containing: "tx 20/0")

        await transport.yield(plain(BandCommand(type: 20, subtype: 0, status: 1)))

        let result = try await launch.value
        XCTAssertEqual(result, .noAnswer)
        XCTAssertEqual(logLines(session).suffix(2), ["rx 20/0 appList status=1", "launch result=noAnswer"])
        await session.disconnect()
    }

    func testLaunchApplicationFailsWhenTheConnectionEndsBeforeTheListArrives() async throws {
        for end in ["link", "owner", "task"] {
            let transport = try readyTransport()
            let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
            try await session.connect(candidate: band, authKey: authKey)
            _ = try await session.requestProofData()
            let launch = Task { try await session.launchApplication(timeout: .seconds(30)) }
            await waitForLog(session, containing: "tx 20/0")

            switch end {
            case "link": await transport.finishIncoming()
            case "owner": await session.disconnect()
            default: launch.cancel()
            }

            do {
                let result = try await launch.value
                XCTFail("\(end): \(result) says that the Band did not answer")
            } catch {
                XCTAssertEqual(error as? BandSessionError, .disconnected, end)
            }
            XCTAssertEqual(
                logLines(session).last { $0.hasPrefix("launch") }, "launch result=failed reason=disconnected", end
            )
            await session.disconnect()
        }
    }

    func testLaunchApplicationRequiresAnAuthenticatedSession() async {
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([]))
        do {
            _ = try await session.launchApplication()
            XCTFail("Expected not connected")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .notConnected)
        }
    }

    func testLaunchApplicationReusesKnownIdentityWithoutRelistingAndClearsOnDisconnect() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let first = try readyTransport()
        let second = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([first, second]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        let initialLaunch = Task { try await session.launchApplication(timeout: .seconds(2)) }
        await first.waitForSendCount(6)
        await first.yield(BandTransportMessage(channel: 1, opcode: 1, body: appList([identity]).encode()))
        let initialResult = try await initialLaunch.value
        XCTAssertEqual(initialResult, .launched)
        let countAfterInitial = await first.sentBodies().count
        XCTAssertEqual(countAfterInitial, 7)

        // A second launch on the same connection must skip 20/0 and send 20/4 directly.
        let relaunchResult = try await session.launchApplication(timeout: .seconds(2))
        XCTAssertEqual(relaunchResult, .launched)
        let sentAfterRelaunch = await first.sentBodies()
        XCTAssertEqual(sentAfterRelaunch.count, 8)
        let relaunchCommand = try SessionCrypto.cryptCTR(
            try XCTUnwrap(sentAfterRelaunch.last), key: keys.encryptKey, cipher: SessionAESBlockCipher())
        XCTAssertEqual(relaunchCommand, ThirdPartyAppCodec.launch(identity: identity).encode())

        // Disconnecting must clear the cached identity so the next connection queries 20/0 again.
        await session.disconnect()
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        let nextLaunch = Task { try await session.launchApplication(timeout: .seconds(2)) }
        await second.waitForSendCount(6)
        let nextSent = await second.sentBodies()
        let nextListRequest = try SessionCrypto.cryptCTR(
            try XCTUnwrap(nextSent.last), key: keys.encryptKey, cipher: SessionAESBlockCipher())
        XCTAssertEqual(nextListRequest, ThirdPartyAppCodec.appListRequest.encode())
        await second.yield(BandTransportMessage(channel: 1, opcode: 1, body: appList([]).encode()))
        let nextResult = try await nextLaunch.value
        XCTAssertEqual(nextResult, .notInstalled)
        await session.disconnect()
    }

    func testLaunchApplicationUsesIdentityLearnedFromStatusRequestWithoutListing() async throws {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: BandCandidate(id: UUID(), name: "Band 9", rssi: -50), authKey: authKey)
        _ = try await session.requestProofData()

        var events = await session.interconnectEvents().makeAsyncIterator()
        await transport.yield(BandTransportMessage(
            channel: 1,
            opcode: 1,
            body: ThirdPartyAppCodec.statusRequestForTesting(identity).encode()
        ))
        await transport.waitForSendCount(6)
        let connected = await events.next()
        XCTAssertEqual(connected, .connected)
        while await session.state() != .applicationReady {
            try await Task.sleep(for: .milliseconds(5))
        }

        let result = try await session.launchApplication(timeout: .seconds(2))
        XCTAssertEqual(result, .launched)
        let sent = await transport.sentBodies()
        XCTAssertEqual(sent.count, 7)
        let launchCommand = try SessionCrypto.cryptCTR(
            try XCTUnwrap(sent.last), key: keys.encryptKey, cipher: SessionAESBlockCipher())
        XCTAssertEqual(launchCommand, ThirdPartyAppCodec.launch(identity: identity).encode())
        await session.disconnect()
    }

    // MARK: - Android visit (ADR 0025)

    func testAndroidVisitSignsInAsAndroidAsksReadOnlyQuestionsAndLeavesTheNextConnectionAlone() async throws {
        let visit = try signedInTransport()
        let ordinary = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([visit, ordinary]))

        try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(30))

        let visitBodies = await visit.sentBodies()
        XCTAssertEqual(visitBodies.count, 5)
        XCTAssertEqual(visitBodies[1], try signInBody(.android))
        XCTAssertEqual(try visitBodies.dropFirst(2).map(decrypted), [
            ThirdPartyAppCodec.appListRequest.encode(),
            BandCommands.batteryRequest.encode(),
            BandCommands.deviceInfoRequest.encode(),
        ])
        let closed = await visit.closed()
        let state = await session.state()
        XCTAssertTrue(closed)
        XCTAssertEqual(state, .idle)
        XCTAssertEqual(logLines(session), [
            "signIn identity=android result=ok",
            "tx 20/0 appList",
            "visit identity=android result=held answered=none",
        ])

        try await session.connect(candidate: band, authKey: authKey)
        let ordinaryBodies = await ordinary.sentBodies()
        XCTAssertEqual(ordinaryBodies[1], try signInBody(.iOS))
        await session.disconnect()
    }

    /// AstroBox tells its users that the Band hanging up here is normal, so it must not look like a failure.
    func testAndroidVisitCountsWhenTheBandHangsUpByItself() async throws {
        for lastSend in [2, 5] {
            let transport = try signedInTransport(endsAfterSends: lastSend)
            let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
            let startedAt = ContinuousClock.now

            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .seconds(30))

            XCTAssertLessThan(startedAt.duration(to: ContinuousClock.now), .seconds(5))
            let closed = await transport.closed()
            let state = await session.state()
            XCTAssertTrue(closed)
            XCTAssertEqual(state, .idle)
            XCTAssertEqual(
                logLines(session).last,
                "visit identity=android result=linkLost" + (lastSend == 2 ? "" : " answered=none")
            )
        }
    }

    func testAndroidVisitCountsWhenTheBandStaysSilentAboutTheIdentity() async throws {
        let transport = SessionTransport(responses: [[watchMessage(hmac: try validWatchHMAC())]])
        let session = makeSession(
            central: SessionCentral(), factory: TransportFactory([transport]), signInTimeout: .milliseconds(300)
        )

        try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .seconds(30))

        let closed = await transport.closed()
        XCTAssertTrue(closed)
        XCTAssertEqual(logLines(session), [
            "signIn identity=android result=failed reason=unanswered",
            "visit identity=android result=unanswered",
        ])
    }

    /// Encrypted answers prove that the Band took the identity even when it does not say so.
    func testAndroidVisitTellsWhichQuestionsTheBandAnswered() async throws {
        let battery = BandCommand(type: 2, subtype: 1).encode(), info = BandCommand(type: 2, subtype: 2).encode()
        for endsByItself in [false, true] {
            let transport = SessionTransport(responses: [
                [watchMessage(hmac: try validWatchHMAC())],
                [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))],
                [],
                [try encrypted(battery), try encrypted(battery), try encrypted(BandCommand(type: 8, subtype: 5).encode())],
                [try encrypted(info)],
            ], endsAfterSends: endsByItself ? 5 : nil)
            let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))

            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(200))

            XCTAssertEqual(
                logLines(session).last,
                "visit identity=android result=\(endsByItself ? "linkLost" : "held") answered=2/1,2/2"
            )
        }
    }

    /// Only the end of the link ends a visit early. A question that could not be sent must neither
    /// shorten it nor look as if the Band had hung up.
    func testAndroidVisitDoesNotCountAQuestionThatTheBandRefused() async throws {
        let transport = SessionTransport(responses: [
            [watchMessage(hmac: try validWatchHMAC())],
            [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))],
            [],
            [try encrypted(BandCommand(type: 2, subtype: 1, status: 3).encode())],
            [try encrypted(BandCommand(type: 2, subtype: 2, status: 0).encode())],
        ])
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))

        try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(200))

        XCTAssertEqual(logLines(session).last, "visit identity=android result=held answered=2/2")
    }

    func testAndroidVisitLastsWhenAQuestionCannotBeSent() async throws {
        let transport = try signedInTransport(failsFromSend: 3)
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        let startedAt = ContinuousClock.now

        try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(60))

        XCTAssertGreaterThanOrEqual(startedAt.duration(to: ContinuousClock.now), .milliseconds(60))
        XCTAssertEqual(logLines(session), [
            "signIn identity=android result=ok",
            "failed 20/0 reason=failed appList",
            "visit identity=android result=held answered=none",
        ])
        let closed = await transport.closed()
        XCTAssertTrue(closed)
    }

    func testAndroidVisitEndsOnTimeEvenWhenTheBandNeverAnswersAWrite() async throws {
        let transport = try signedInTransport(suspendSendNumber: 3)
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        let ended = expectation(description: "visit ended")
        let visit = Task {
            defer { ended.fulfill() }
            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(30))
        }

        await fulfillment(of: [ended], timeout: 2)

        await transport.releaseSuspendedSend()
        try await visit.value
        XCTAssertEqual(logLines(session).last, "visit identity=android result=held answered=none")
    }

    func testAndroidVisitReportsARefusedSignIn() async throws {
        let transport = SessionTransport(responses: [
            [watchMessage(hmac: try validWatchHMAC())],
            [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B, 0xA0, 0x06, 0x03]))]
        ])
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))

        do {
            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(30))
            XCTFail("Expected the refusal to be reported")
        } catch {
            XCTAssertEqual(error as? BandAuthenticationError, .rejected(status: 3))
        }
        let closed = await transport.closed()
        let state = await session.state()
        XCTAssertTrue(closed)
        XCTAssertEqual(state, .idle)
        XCTAssertEqual(logLines(session), ["signIn identity=android result=failed reason=rejected status=3"])
    }

    func testAndroidVisitNeverReplacesAConnectionThatIsInUse() async throws {
        let transport = try readyTransport()
        let central = SessionCentral()
        let session = makeSession(central: central, factory: TransportFactory([transport]))
        try await session.connect(candidate: band, authKey: authKey)

        do {
            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(30))
            XCTFail("Expected the open connection to be kept")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .alreadyConnected)
        }
        let connections = await central.count()
        let closed = await transport.closed()
        XCTAssertEqual(connections, 1)
        XCTAssertFalse(closed)
        await session.disconnect()
    }

    func testCancellingAnAndroidVisitClosesItsLink() async throws {
        let transport = try signedInTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        let visit = Task { try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .seconds(30)) }
        await transport.waitForSendCount(5)

        visit.cancel()

        do {
            try await visit.value
            XCTFail("Expected cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
        let closed = await transport.closed()
        let state = await session.state()
        XCTAssertTrue(closed)
        XCTAssertEqual(state, .idle)
    }

    func testConnectingWithALimitGivesUpOnABandThatNeverComesBack() async {
        let session = makeSession(central: AbsentCentral(), factory: TransportFactory([]))
        do {
            try await session.connect(candidate: band, authKey: authKey, linkLimit: .milliseconds(30))
            XCTFail("Expected the limit to end the attempt")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .unreachable)
        }
        let state = await session.state()
        XCTAssertEqual(state, .idle)
        XCTAssertEqual(logLines(session), ["signIn identity=iOS result=failed reason=unreachable"])
    }

    // MARK: - Band log

    /// The visit does not depend on the Band's answer, as in Navil, but the owner must
    /// see a refusal in the log before drawing conclusions from a visit that changed nothing.
    func testLogKeepsWhatTheBandAnsweredToTheSignIn() async throws {
        let refused = try signedInTransport(answer: Data([0x1A, 0x05, 0x8A, 0x02, 0x02, 0x08, 0x00]))
        let accepted = try signedInTransport(answer: Data([0x1A, 0x05, 0x8A, 0x02, 0x02, 0x08, 0x01]))
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([refused, accepted]))

        try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(30))
        try await session.connect(candidate: band, authKey: authKey)

        XCTAssertEqual(logLines(session), [
            "signIn identity=android result=ok confirm=false",
            "tx 20/0 appList",
            "visit identity=android result=held answered=none",
            "signIn identity=iOS result=ok confirm=true",
        ])
        await session.disconnect()
    }

    func testLogNamesTheReasonWhenTheDeviceProofFails() async throws {
        let session = makeSession(
            central: SessionCentral(), factory: TransportFactory([try signedInTransport()]),
            proofTimeout: .milliseconds(30)
        )
        try await session.connect(candidate: band, authKey: authKey)
        do {
            _ = try await session.requestProofData()
            XCTFail("Expected a timeout")
        } catch {
            XCTAssertEqual(error as? BandSessionError, .timeout)
        }
        XCTAssertEqual(logLines(session), [
            "signIn identity=iOS result=ok",
            "deviceProof result=failed reason=timeout",
        ])
    }

    func testLogShowsTheLaunchConversationAndWhyAPacketWasRefused() async throws {
        let package = identity.packageName
        let changed = ThirdPartyAppIdentity(packageName: package, fingerprint: Data([0x77, 0x88]))
        let other = ThirdPartyAppIdentity(packageName: "com.other.app", fingerprint: Data([0x99]))
        let transport = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: band, authKey: authKey)
        _ = try await session.requestProofData()
        let launch = Task { try await session.launchApplication(timeout: .seconds(2)) }
        await waitForLog(session, containing: "tx 20/0")
        await transport.yield(plain(appList([other, identity])))
        _ = try await launch.value

        await transport.yield(plain(BandCommand(type: 20, subtype: 4, status: 2)))
        await transport.yield(plain(ThirdPartyAppCodec.statusRequestForTesting(other)))
        await transport.yield(plain(ThirdPartyAppCodec.statusRequestForTesting(identity)))
        await transport.waitForSendCount(8)
        await transport.yield(plain(ThirdPartyAppCodec.statusRequestForTesting(changed)))
        await waitForLog(session, containing: "fingerprintMismatch")

        XCTAssertEqual(logLines(session), [
            "signIn identity=iOS result=ok",
            "tx 20/0 appList",
            "rx 20/0 appList apps=2",
            "rx 20/0 app package=com.other.app shaBytes=1",
            "rx 20/0 app package=\(package) shaBytes=3",
            "tx 20/4 launchApp package=\(package) uri=/pages/index shaBytes=3",
            "rx 20/4 launchApp status=2",
            "rx 20/6 requestPhoneStatus package=com.other.app shaBytes=1",
            "refused 20/6 reason=unexpectedPackage requestPhoneStatus package=com.other.app shaBytes=1",
            "rx 20/6 requestPhoneStatus package=\(package) shaBytes=3",
            "tx 20/7 phoneStatus package=\(package) connection=1 shaBytes=3",
            "rx 20/6 requestPhoneStatus package=\(package) shaBytes=2",
            "refused 20/6 reason=fingerprintMismatch requestPhoneStatus package=\(package) shaBytes=2",
        ])
        await session.disconnect()
        XCTAssertEqual(logLines(session).last, "tx 20/7 phoneStatus package=\(package) connection=2 shaBytes=3")
    }

    /// The Band app may already be open and ask first; the proof reader ignores it, the log must not.
    /// A Band asks for an app that is already open as soon as the phone has signed in, and does not
    /// ask again when the phone opens the app.
    func testAppThatIsAlreadyOpenIsAnsweredWhenItAsksDuringTheDeviceProof() async throws {
        let early = plain(ThirdPartyAppCodec.statusRequestForTesting(identity))
        let transport = try readyTransport(beforeDeviceInfo: [early])
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([transport]))
        try await session.connect(candidate: band, authKey: authKey)
        _ = try await session.requestProofData()

        guard await waitForLog(session, containing: "tx 20/7") else { return await session.disconnect() }
        XCTAssertEqual(logLines(session).suffix(2), [
            "rx 20/6 requestPhoneStatus package=\(identity.packageName) shaBytes=3",
            "tx 20/7 phoneStatus package=\(identity.packageName) connection=1 shaBytes=3",
        ])
        var events = await session.interconnectEvents().makeAsyncIterator()
        let first = await events.next()
        let state = await session.state()
        XCTAssertEqual(first, .connected)
        XCTAssertEqual(state, .applicationReady)
        await session.disconnect()
    }

    func testDeviceProofLimitEndsAWriteTheBandNeverAnswers() async throws {
        let transport = try readyTransport(suspendSendNumber: 3, releasesSuspendedSendOnClose: true)
        let session = makeSession(
            central: SessionCentral(), factory: TransportFactory([transport]), proofTimeout: .milliseconds(50)
        )
        try await session.connect(candidate: band, authKey: authKey)
        let ended = expectation(description: "device proof ended")
        let proof = Task {
            defer { ended.fulfill() }
            do {
                _ = try await session.requestProofData()
                XCTFail("Expected the limit to end the device proof")
            } catch {
                XCTAssertEqual(error as? BandSessionError, .timeout)
            }
        }

        await fulfillment(of: [ended], timeout: 2)
        await transport.releaseSuspendedSend()
        await proof.value
    }

    /// Apps on one iPhone share the Bluetooth link, so the answers to another app's sign-in arrive
    /// here too. That sign-in replaces ours.
    func testLogShowsThatAnotherAppSignsInOnTheSameLink() async throws {
        let foreign = watchMessage(hmac: Data(repeating: 0xAB, count: 32))
        let visit = try signedInTransport()
        let ordinary = try readyTransport()
        let session = makeSession(central: SessionCentral(), factory: TransportFactory([visit, ordinary]))
        let visiting = Task {
            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(200))
        }
        await waitForLog(session, containing: "tx 20/0")
        await visit.yield(foreign)
        try await visiting.value
        XCTAssertEqual(logLines(session).suffix(2), [
            "rx 1/26 signInAnswer", "visit identity=android result=held answered=none",
        ])

        try await session.connect(candidate: band, authKey: authKey)
        _ = try await session.requestProofData()
        await ordinary.yield(foreign)
        await waitForLog(session, containing: "rx 1/26", count: 2)
        await session.disconnect()
    }

    private var band: BandCandidate { BandCandidate(id: UUID(), name: "Band 9", rssi: -50) }

    /// The answer to it looks like ours, so only this line tells that "confirm=true" may not be about us.
    func testLogShowsThatAnotherAppSignsInWhileOursWaitsForItsAnswer() async throws {
        let foreign = watchMessage(hmac: Data(repeating: 0xAB, count: 32))
        let confirmed = BandTransportMessage(
            channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B, 0x1A, 0x05, 0x8A, 0x02, 0x02, 0x08, 0x01])
        )
        for (answers, result) in [([foreign, confirmed], "ok confirm=true"), ([foreign], "failed reason=unanswered")] {
            let transport = SessionTransport(responses: [[watchMessage(hmac: try validWatchHMAC())], answers])
            let session = makeSession(
                central: SessionCentral(), factory: TransportFactory([transport]), signInTimeout: .milliseconds(300)
            )

            try await session.visitAsAndroid(candidate: band, authKey: authKey, hold: .milliseconds(50))

            XCTAssertEqual(logLines(session).prefix(2), [
                "rx 1/26 signInAnswer", "signIn identity=android result=\(result)",
            ])
        }
    }

    private func plain(_ command: BandCommand) -> BandTransportMessage {
        BandTransportMessage(channel: 1, opcode: 1, body: command.encode())
    }

    private func logLines(_ session: BandSession) -> [String] {
        session.log.snapshot().map { "\($0.stage) \($0.detail)" }
    }

    @discardableResult
    private func waitForLog(_ session: BandSession, containing text: String, count: Int = 1) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            if logLines(session).filter({ $0.contains(text) }).count >= count { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Log never mentioned \(text)")
        return false
    }

    private func decrypted(_ body: Data) throws -> Data {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        return try SessionCrypto.cryptCTR(body, key: keys.encryptKey, cipher: SessionAESBlockCipher())
    }

    private func encrypted(_ body: Data) throws -> BandTransportMessage {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        return BandTransportMessage(
            channel: 1, opcode: 2,
            body: try SessionCrypto.cryptCTR(body, key: keys.decryptKey, cipher: SessionAESBlockCipher())
        )
    }

    private func signInBody(_ platform: CompanionPlatform) throws -> Data {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        return BandCommands.authStep3(
            encryptedNonces: SessionCrypto.hmacSHA256(message: phoneNonce + watchNonce, key: keys.encryptKey),
            encryptedDeviceInfo: try SessionCrypto.encryptCCM(
                BandCommands.authDeviceInfo(
                    apiLevel: 17, phoneName: "BlueBandMap iPhone", region: "US", platform: platform
                ),
                key: keys.encryptKey,
                nonce: keys.encryptNonce + Data(repeating: 0, count: 8),
                tagLength: 4,
                cipher: SessionAESBlockCipher()
            )
        ).encode()
    }

    private func validWatchHMAC() throws -> Data {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        return SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
    }

    /// Accepts the sign-in and then stays silent, like a Band that knows this phone as Android.
    private func signedInTransport(
        suspendSendNumber: Int? = nil,
        endsAfterSends: Int? = nil,
        failsFromSend: Int? = nil,
        answer: Data = Data()
    ) throws -> SessionTransport {
        SessionTransport(
            responses: [
                [watchMessage(hmac: try validWatchHMAC())],
                endsAfterSends == 2 ? [] : [BandTransportMessage(
                    channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]) + answer
                )]
            ],
            suspendSendNumber: suspendSendNumber,
            releasesSuspendedSendOnClose: true,
            endsAfterSends: endsAfterSends,
            failsFromSend: failsFromSend
        )
    }

    private func appList(_ identities: [ThirdPartyAppIdentity]) -> BandCommand {
        var list = ProtoWriter()
        for identity in identities {
            var entry = ProtoWriter()
            entry.putString(field: 1, value: identity.packageName)
            entry.putBytes(field: 2, value: identity.fingerprint)
            entry.putString(field: 5, value: identity.packageName)
            list.putBytes(field: 1, value: entry.data)
        }
        var rpk = ProtoWriter()
        rpk.putBytes(field: 1, value: list.data)
        return BandCommand(type: 20, subtype: 0, bodyField: 22, body: rpk.data)
    }

    private func makeSession(
        central: any BandCentralProtocol,
        factory: TransportFactory,
        proofTimeout: Duration = .seconds(10),
        signInTimeout: Duration = .seconds(1)
    ) -> BandSession {
        let cipher = SessionAESBlockCipher()
        return BandSession(
            central: central,
            authenticator: BandAuthenticator(
                timeout: signInTimeout,
                nonceGenerator: { self.phoneNonce },
                device: AuthDeviceDescriptor(apiLevel: 17, phoneName: "BlueBandMap iPhone", region: "US"),
                cipher: cipher
            ),
            cipher: cipher,
            trustedRPKStore: SessionTrustStore(),
            proofTimeout: proofTimeout,
            transportFactory: { link in factory.make(link) }
        )
    }

    private func watchMessage(hmac: Data) -> BandTransportMessage {
        let authBody = Data([0xFA, 0x01, 0x34, 0x0A, 0x10]) + watchNonce + Data([0x12, 0x20]) + hmac
        return BandTransportMessage(
            channel: 1, opcode: 1,
            body: BandCommand(type: 1, subtype: 26, bodyField: 3, body: authBody).encode()
        )
    }

    private func readyTransport(
        suspendSendNumber: Int? = nil,
        releasesSuspendedSendOnClose: Bool = false,
        beforeDeviceInfo: [BandTransportMessage] = []
    ) throws -> SessionTransport {
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let hmac = SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
        return SessionTransport(
            responses: [
                [watchMessage(hmac: hmac)],
                [BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B]))],
                beforeDeviceInfo + [BandTransportMessage(channel: 1, opcode: 1, body: Data([
                    0x08, 0x02, 0x10, 0x02, 0x22, 0x12, 0x1A, 0x10,
                    0x0A, 0x02, 0x53, 0x4E, 0x12, 0x03, 0x31, 0x2E, 0x30,
                    0x18, 0x63, 0x22, 0x03, 0x4D, 0x31, 0x30
                ]))],
                [],
                [BandTransportMessage(channel: 1, opcode: 1, body: Data([
                    0x08, 0x02, 0x10, 0x01, 0x22, 0x08,
                    0x12, 0x06, 0x0A, 0x04, 0x08, 0x57, 0x10, 0x02
                ]))]
            ],
            suspendSendNumber: suspendSendNumber,
            releasesSuspendedSendOnClose: releasesSuspendedSendOnClose
        )
    }
}

private struct SessionAESBlockCipher: AESBlockCipher {
    func encrypt(block: Data, key: Data) throws -> Data {
        Data(try AES(key: Array(key), blockMode: ECB(), padding: .noPadding).encrypt(Array(block)))
    }
}

private actor SessionTrustStore: TrustedRPKStore {
    private var value: Data?
    func trustedRPKFingerprint() async throws -> Data? { value }
    func saveTrustedRPKFingerprint(_ fingerprint: Data) async throws { value = fingerprint }
    func resetTrustedRPKFingerprint() async throws { value = nil }
}

private final class TransportFactory: @unchecked Sendable {
    private let lock = NSLock()
    private var transports: [any BandTransportProtocol]
    init(_ transports: [any BandTransportProtocol]) { self.transports = transports }
    func make(_ link: any BandLink) -> any BandTransportProtocol {
        lock.lock(); defer { lock.unlock() }
        return transports.removeFirst()
    }
}

private actor SessionCentral: BandCentralProtocol {
    private var connectionCount = 0
    func scan() async -> AsyncThrowingStream<[BandCandidate], Error> { AsyncThrowingStream { $0.finish() } }
    func stopScan() async {}
    func connect(id: UUID) async throws -> any BandLink { connectionCount += 1; return UnusedLink() }
    func count() -> Int { connectionCount }
}

/// A Band that is out of reach: CoreBluetooth keeps such a request open until it is withdrawn.
private struct AbsentCentral: BandCentralProtocol {
    func scan() async -> AsyncThrowingStream<[BandCandidate], Error> { AsyncThrowingStream { $0.finish() } }
    func stopScan() async {}
    func connect(id: UUID) async throws -> any BandLink {
        try await Task.sleep(for: .seconds(60))
        return UnusedLink()
    }
}

private final class UnusedLink: BandLink, @unchecked Sendable {
    let maximumWriteLength = 512
    func write(_ data: Data) async throws {}
    func notifications() async -> AsyncThrowingStream<Data, Error> { AsyncThrowingStream { $0.finish() } }
    func close() async {}
}

private actor SessionTransport: BandTransportProtocol {
    private let stream: AsyncThrowingStream<BandTransportMessage, Error>
    private let continuation: AsyncThrowingStream<BandTransportMessage, Error>.Continuation
    private var responses: [[BandTransportMessage]]
    private let suspendSendNumber: Int?
    /// Like a real link: closing it ends a write that the Band never answered.
    private let releasesSuspendedSendOnClose: Bool
    private let endsAfterSends: Int?
    private let failsFromSend: Int?
    private var sendCount = 0
    private var sent: [Data] = []
    private var sendCountWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var suspendedSend: CheckedContinuation<Void, Never>?
    private var isClosed = false
    init(
        responses: [[BandTransportMessage]],
        suspendSendNumber: Int? = nil,
        releasesSuspendedSendOnClose: Bool = false,
        endsAfterSends: Int? = nil,
        failsFromSend: Int? = nil
    ) {
        self.responses = responses
        self.releasesSuspendedSendOnClose = releasesSuspendedSendOnClose
        self.failsFromSend = failsFromSend
        self.suspendSendNumber = suspendSendNumber
        self.endsAfterSends = endsAfterSends
        var continuation: AsyncThrowingStream<BandTransportMessage, Error>.Continuation!
        stream = AsyncThrowingStream { continuation = $0 }
        self.continuation = continuation
    }
    func configure() async throws {}
    func send(channel: UInt8, opcode: UInt8, body: Data) async throws {
        sendCount += 1
        sent.append(body)
        let readyWaiters = sendCountWaiters.filter { sendCount >= $0.0 }
        sendCountWaiters.removeAll { sendCount >= $0.0 }
        readyWaiters.forEach { $0.1.resume() }
        if let failsFromSend, sendCount >= failsFromSend { throw SessionStreamError.failed }
        if !responses.isEmpty { responses.removeFirst().forEach { continuation.yield($0) } }
        if sendCount == endsAfterSends { continuation.finish(throwing: SessionStreamError.failed) }
        if sendCount == suspendSendNumber {
            await withCheckedContinuation { suspendedSend = $0 }
        }
    }
    func incoming() async -> AsyncThrowingStream<BandTransportMessage, Error> { stream }
    func close() async {
        isClosed = true
        continuation.finish()
        if releasesSuspendedSendOnClose { releaseSuspendedSend() }
    }
    func closed() -> Bool { isClosed }
    func sentBodies() -> [Data] { sent }
    func yield(_ message: BandTransportMessage) { continuation.yield(message) }
    func finishIncoming(throwing error: Swift.Error? = nil) {
        if let error { continuation.finish(throwing: error) }
        else { continuation.finish() }
    }
    func waitForSendCount(_ count: Int) async {
        if sendCount >= count { return }
        await withCheckedContinuation { sendCountWaiters.append((count, $0)) }
    }
    func releaseSuspendedSend() {
        suspendedSend?.resume()
        suspendedSend = nil
    }
}

private enum SessionStreamError: Swift.Error {
    case failed
}

private extension ThirdPartyAppCodec {
    static func statusRequestForTesting(_ identity: ThirdPartyAppIdentity) -> BandCommand {
        var basicInfo = ProtoWriter()
        basicInfo.putString(field: 1, value: identity.packageName)
        basicInfo.putBytes(field: 2, value: identity.fingerprint)
        var thirdPartyApp = ProtoWriter()
        thirdPartyApp.putBytes(field: 5, value: basicInfo.data)
        return BandCommand(type: 20, subtype: 6, bodyField: 22, body: thirdPartyApp.data)
    }
}
