import XCTest
@testable import BlueBandProtocol

final class ThirdPartyAppCodecTests: XCTestCase {
    private let identity = ThirdPartyAppIdentity(
        packageName: "demo",
        fingerprint: Data([0x01, 0x02, 0x03, 0x04])
    )

    func testDecodesStatusRequestWithPackageAndFingerprint() throws {
        let command = try BandCommand.decode(
            Data(testHex: "08141006b2010e2a0c0a0464656d6f120401020304")
        )

        XCTAssertEqual(try ThirdPartyAppCodec.decode(command), .statusRequest(identity))
    }

    func testDecodesWearMessageWithOpaqueContent() throws {
        let command = try BandCommand.decode(
            Data(testHex: "08141009b201164a140a0c0a0464656d6f120401020304120450494e47")
        )

        XCTAssertEqual(
            try ThirdPartyAppCodec.decode(command),
            .wearMessage(identity: identity, content: Data("PING".utf8))
        )
    }

    func testEncodesConnectedStatusExactly() {
        XCTAssertEqual(
            ThirdPartyAppCodec.status(identity: identity, connected: true).encode(),
            Data(testHex: "08141007b2011242100a0c0a0464656d6f1204010203041001")
        )
    }

    func testEncodesPhoneMessageExactly() {
        XCTAssertEqual(
            ThirdPartyAppCodec.phoneMessage(identity: identity, content: Data("PING".utf8)).encode(),
            Data(testHex: "08141008b201164a140a0c0a0464656d6f120401020304120450494e47")
        )
    }

    func testEncodesAppListRequestExactly() {
        XCTAssertEqual(ThirdPartyAppCodec.appListRequest.encode(), Data(testHex: "08141000"))
    }

    func testEncodesLaunchWithListedShaAndStartPageExactly() {
        XCTAssertEqual(
            ThirdPartyAppCodec.launch(identity: identity).encode(),
            Data(testHex: "08141004b2011e" + "321c" + "0a0c0a0464656d6f120401020304"
                + "120c2f70616765732f696e646578")
        )
    }

    func testDecodesInstalledAppListWithShaAndNameAndSkipsEntriesWithoutSha() throws {
        // rpkList{ {id "demo", sha 01020304, unknown3 1, name "Demo"}, {id "other"} }
        let command = try BandCommand.decode(Data(testHex:
            "08141000b20121" + "0a1f" + "0a14" + "0a0464656d6f" + "120401020304" + "1801" + "2a0444656d6f"
            + "0a07" + "0a056f74686572"))

        XCTAssertEqual(
            try ThirdPartyAppCodec.decodeAppList(command),
            [ThirdPartyAppListEntry(identity: identity, name: "Demo", versionCode: 1)]
        )
    }

    func testSummaryNamesEachQuickAppPacketForTheLog() throws {
        let launch = "08141004b2011e321c0a0c0a0464656d6f120401020304120c2f70616765732f696e646578"
        let list = "08141000b201210a1f0a140a0464656d6f12040102030418012a0444656d6f0a070a056f74686572"
        let expected: [String: String] = [
            "08141000": "appList",
            list: "appList apps=2",
            launch: "launchApp package=demo uri=/pages/index shaBytes=4",
            "08141004a00602": "launchApp status=2",
            "08141006b2010e2a0c0a0464656d6f120401020304": "requestPhoneStatus package=demo shaBytes=4",
            "08141007b2011242100a0c0a0464656d6f1204010203041001": "phoneStatus package=demo connection=1 shaBytes=4",
            "08141008b201164a140a0c0a0464656d6f120401020304120450494e47": "phoneMessage package=demo bytes=4",
            "08141009b201164a140a0c0a0464656d6f120401020304120450494e47": "wearMessage package=demo bytes=4",
        ]

        for (hex, summary) in expected {
            XCTAssertEqual(ThirdPartyAppCodec.summary(try BandCommand.decode(Data(testHex: hex))), summary)
        }
    }

    func testSummaryStaysUsefulForMalformedAndUnknownPackets() throws {
        // An identity without a sha is rejected by `decode`; the log must still say whose it was.
        let withoutSha = try BandCommand.decode(Data(testHex: "08141006b201082a060a0464656d6f"))
        XCTAssertThrowsError(try ThirdPartyAppCodec.decode(withoutSha))
        XCTAssertEqual(ThirdPartyAppCodec.summary(withoutSha), "requestPhoneStatus package=demo shaBytes=0")

        let truncated = BandCommand(type: 20, subtype: 6, bodyField: 22, body: Data([0x2A, 0x0C, 0x0A]))
        XCTAssertEqual(ThirdPartyAppCodec.summary(truncated), "requestPhoneStatus malformed bytes=3")

        let unknown = BandCommand(type: 20, subtype: 14, bodyField: 22, body: Data([0x08, 0x01]), status: 7)
        XCTAssertEqual(ThirdPartyAppCodec.summary(unknown), "subtype=14 bytes=2 status=7")
    }

    func testSummaryNeverRepeatsTheFingerprintTheMessageOrUnsafeText() {
        let secret = ThirdPartyAppIdentity(packageName: "evil\nforged=1 \u{1F600}", fingerprint: Data([0xDE, 0xAD, 0xBE, 0xEF]))
        let summaries = [
            ThirdPartyAppCodec.summary(ThirdPartyAppCodec.launch(identity: secret)),
            ThirdPartyAppCodec.summary(ThirdPartyAppCodec.phoneMessage(identity: secret, content: Data("TOP-SECRET".utf8))),
        ]

        for summary in summaries {
            XCTAssertTrue(summary.contains("package=evil?forged?1"), summary)
            XCTAssertFalse(summary.lowercased().contains("dead"), summary)
            XCTAssertFalse(summary.contains("TOP-SECRET"), summary)
            XCTAssertFalse(summary.contains("\n"), summary)
        }
        let long = ThirdPartyAppIdentity(packageName: String(repeating: "a", count: 500), fingerprint: Data([1]))
        XCTAssertLessThan(ThirdPartyAppCodec.summary(ThirdPartyAppCodec.launch(identity: long)).count, 160)
    }

    func testEmptyAppListAnswerHasNoEntriesAndOtherSubtypesAreRejected() throws {
        XCTAssertEqual(try ThirdPartyAppCodec.decodeAppList(BandCommand(type: 20, subtype: 0)), [])
        XCTAssertThrowsError(try ThirdPartyAppCodec.decodeAppList(BandCommand(type: 20, subtype: 6)))
    }

    func testRejectsWrongTypeAndMalformedIdentity() throws {
        XCTAssertThrowsError(
            try ThirdPartyAppCodec.decode(BandCommand(type: 2, subtype: 6, bodyField: 22, body: Data()))
        )
        let emptyFingerprint = try BandCommand.decode(
            Data(testHex: "08141006b2010a2a080a0464656d6f1200")
        )
        XCTAssertThrowsError(try ThirdPartyAppCodec.decode(emptyFingerprint))
    }
}
