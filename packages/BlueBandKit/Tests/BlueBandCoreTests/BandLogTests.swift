import Foundation
import XCTest
@testable import BlueBandCore
import BlueBandProtocol

final class BandLogTests: XCTestCase {
    private let identity = ThirdPartyAppIdentity(packageName: "demo", fingerprint: Data([0xDE, 0xAD]))

    func testKeepsTheNewestEntriesWithTheirOriginalNumbers() {
        let log = BandLog()
        for index in 1...(BandLog.capacity + 5) { log.write("stage", "index=\(index)") }

        let entries = log.snapshot()

        XCTAssertEqual(entries.count, BandLog.capacity)
        XCTAssertEqual(entries.first?.sequence, 6)
        XCTAssertEqual(entries.first?.detail, "index=6")
        XCTAssertEqual(entries.last?.sequence, BandLog.capacity + 5)
    }

    func testNamesTheDirectionSubtypeAndInstalledApps() {
        let log = BandLog()
        // apps=1: demo, sha 01020304, version 40.
        let list = BandCommand(type: 20, subtype: 0, bodyField: 22, body: Data([
            0x0A, 0x18, 0x0A, 0x16, 0x0A, 0x04, 0x64, 0x65, 0x6D, 0x6F, 0x12, 0x04, 0x01, 0x02, 0x03, 0x04,
            0x18, 0x28, 0x20, 0x01, 0x2A, 0x04, 0x44, 0x65, 0x6D, 0x6F
        ]))

        log.sent(ThirdPartyAppCodec.appListRequest)
        log.received(list)
        log.sent(ThirdPartyAppCodec.launch(identity: identity))
        log.received(BandCommand(type: 20, subtype: 4, status: 2))

        XCTAssertEqual(log.snapshot().map { "\($0.stage) \($0.detail)" }, [
            "tx 20/0 appList",
            "rx 20/0 appList apps=1",
            "rx 20/0 app package=demo version=40 shaBytes=4",
            "tx 20/4 launchApp package=demo uri=/pages/index shaBytes=2",
            "rx 20/4 launchApp status=2",
        ])
    }

    func testOnlyQuickAppPacketsAreLogged() {
        let log = BandLog()
        log.sent(BandCommands.batteryRequest)
        log.received(BandCommands.deviceInfoRequest)
        XCTAssertTrue(log.snapshot().isEmpty)
    }

    /// A streaming map sends many 20/8 a second; listing each would push the launch out of the log.
    func testCountsAppMessagesInsteadOfListingEachOne() {
        let log = BandLog()
        let message = ThirdPartyAppCodec.phoneMessage(identity: identity, content: Data("x".utf8))
        for _ in 1...2_001 { log.sent(message) }

        XCTAssertEqual(
            log.snapshot().map(\.detail),
            [1, 10, 100, 1_000, 2_000].map { "phoneMessage package=demo bytes=1 count=\($0)" }
        )

        log.signIn(.iOS)
        log.sent(message)
        XCTAssertEqual(log.snapshot().last?.detail, "phoneMessage package=demo bytes=1 count=1")
    }

    func testReasonsNameTheCaseAndNeverRepeatItsContents() {
        XCTAssertEqual(BandLog.reason(InterconnectSession.Error.fingerprintMismatch), "fingerprintMismatch")
        XCTAssertEqual(BandLog.reason(InterconnectDeliveryError.timeout("i-private")), "timeout")
        XCTAssertEqual(BandLog.reason(BandAuthenticationError.rejected(status: 3)), "rejected status=3")
        XCTAssertEqual(BandLog.reason(BandSessionError.rejected(status: 4)), "rejected status=4")
        XCTAssertEqual(BandLog.reason(CancellationError()), "CancellationError")
        XCTAssertEqual(BandLog.reason(PrivateFailure(text: "serial 1234")), "PrivateFailure")
    }

    func testChangesSignalsReadersOnceForABurst() async {
        let log = BandLog()
        for index in 1...50 { log.write("stage", "index=\(index)") }

        var changes = log.changes.makeAsyncIterator()
        let signalled: Void? = await changes.next()

        XCTAssertNotNil(signalled)
        XCTAssertEqual(log.snapshot().count, 50)
        log.write("stage", "index=51")
        let again: Void? = await changes.next()
        XCTAssertNotNil(again)
    }

    func testReadersEndWhenTheLogGoesAway() async {
        var log: BandLog? = BandLog()
        let changes = log!.changes
        let ended = expectation(description: "reader ended")
        let reader = Task {
            for await _ in changes {}
            ended.fulfill()
        }
        log = nil
        await fulfillment(of: [ended], timeout: 2)
        reader.cancel()
    }
}

private struct PrivateFailure: Swift.Error { let text: String }
