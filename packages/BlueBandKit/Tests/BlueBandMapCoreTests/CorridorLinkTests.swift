import Foundation
import XCTest
import BlueBandCore
@testable import BlueBandMapCore

@MainActor
final class CorridorLinkTests: XCTestCase {
    func testUnknownTopicACKDoesNotEnableStreaming() async {
        let link = CorridorLink(timeout: .milliseconds(5)) { _, _ in "ack-only" }
        let enabled = await link.open(scene: "scene-1")
        XCTAssertFalse(enabled)
        XCTAssertFalse(link.ready)
        XCTAssertTrue(link.diagnostic.contains("mode=full"))
        XCTAssertTrue(link.diagnostic.contains("failure=unsupportedOrTimeout"))
    }

    /// Ride of 26 December 2026: the Band was still clearing old files, only acknowledged the first
    /// opening, and the rider had one still picture until the end.
    func testAnOpeningThatIsOnlyAcknowledgedIsRepeatedWithTheSameEpoch() async throws {
        let peer = CorridorPeer()
        peer.silentOpenings = 2
        let link = CorridorLink(timeout: .milliseconds(20)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        let enabled = await link.open(scene: "scene-1")
        XCTAssertTrue(enabled)
        XCTAssertTrue(link.ready)
        let openings = peer.messages.filter { $0.topic == "map.stream.open" }
        XCTAssertEqual(openings.count, 3)
        XCTAssertTrue(openings.allSatisfy { $0.body["epoch"] == openings[0].body["epoch"] }, "The Band may still be working on the first one")
        XCTAssertTrue(link.diagnostic.contains("failure=none"))
    }

    func testABandThatNeverAnswersTheOpeningIsAskedFourTimes() async {
        let peer = CorridorPeer()
        peer.silentOpenings = 99
        let link = CorridorLink(timeout: .milliseconds(5)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        let enabled = await link.open(scene: "scene-1")
        XCTAssertFalse(enabled)
        XCTAssertEqual(peer.messages.filter { $0.topic == "map.stream.open" }.count, 4)
        XCTAssertTrue(link.diagnostic.contains("failure=unsupportedOrTimeout"))
        let isKnownNow = await link.open(scene: "scene-2", knowsCells: false)
        XCTAssertFalse(isKnownNow)
        XCTAssertEqual(peer.messages.filter { $0.topic == "map.stream.open" }.count, 5, "An old page must not hold up the next picture")
    }

    func testAnOpeningIsNotRepeatedForASceneThatIsGone() async {
        let peer = CorridorPeer()
        peer.silentOpenings = 99
        let link = CorridorLink(timeout: .milliseconds(20)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        let opening = Task { await link.open(scene: "scene-1") }
        while peer.messages.isEmpty { await Task.yield() }
        link.reset()
        let enabled = await opening.value
        XCTAssertFalse(enabled)
        XCTAssertEqual(peer.messages.count, 1)
        XCTAssertNil(link.failure, "The next scene starts without the failure of this one")
    }

    func testNativeCleanupBackpressureRetriesAdmissionWithoutResettingTheMap() async throws {
        let peer = CorridorPeer()
        peer.busyBegins = 2
        let link = CorridorLink(timeout: .seconds(1)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let stored = await link.sendCell(try CorridorViewport(x: 0, y: 0).visibleCells[0], data: Data(repeating: 42, count: 100))
        XCTAssertTrue(stored)
        XCTAssertEqual(peer.messages.filter { $0.topic == "map.cell.begin" }.count, 3)
        XCTAssertEqual(peer.messages.filter { $0.topic == "map.cell.chunk" }.count, 1, "do not send payload before admission")
        XCTAssertTrue(link.ready)
    }

    func testCellChunksAreBoundedAndStoredReplyIsCorrelatedToCommand() async throws {
        let peer = CorridorPeer()
        let link = CorridorLink(timeout: .milliseconds(30)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        let enabled = await link.open(scene: "scene-1")
        XCTAssertTrue(enabled)
        XCTAssertTrue(link.diagnostic.contains("mode=loading"))
        let cell = try XCTUnwrap(CorridorViewport(x: 0, y: 0).visibleCells.first)
        let data = Data(repeating: 0xA5, count: 1024)
        let stored = await link.sendCell(cell, data: data)
        XCTAssertTrue(stored)
        let chunks = peer.messages.filter { $0.topic == "map.cell.chunk" }
        XCTAssertEqual(chunks.count, 5)
        var restored = Data()
        for chunk in chunks.sorted(by: { number($0.body, "offset") < number($1.body, "offset") }) {
            guard case let .string(encoded)? = chunk.body["data"] else { return XCTFail("missing bytes") }
            restored.append(try XCTUnwrap(Data(base64Encoded: encoded)))
            XCTAssertLessThanOrEqual(try ApplicationEnvelope.message(id: "m-0123456789", source: .ios,
                topic: chunk.topic, body: chunk.body).encoded().count, 512)
        }
        XCTAssertEqual(restored, data)
        XCTAssertTrue(link.cachedCells.contains(cell.key))
        let count = peer.messages.count
        let reused = await link.sendCell(cell, data: data)
        XCTAssertTrue(reused)
        XCTAssertEqual(peer.messages.count, count, "already stored cells do not retransmit")
        let replacement = await link.sendCell(cell, data: Data(repeating: 42, count: 1024))
        XCTAssertTrue(replacement)
        XCTAssertGreaterThan(peer.messages.count, count, "changed route pixels replace only that cell")
        peer.correlate = false
        let other = try CorridorViewport(x: 0, y: 0).visibleCells[1]
        let wrongReply = await link.sendCell(other, data: data)
        XCTAssertFalse(wrongReply, "a stale stored response must not finish a new transfer")
        XCTAssertFalse(link.ready, "timeout must force a new epoch before retry")
    }

    func testAdvertisedLargeChunksCarryMoreBytesPerAcknowledgedMessage() async throws {
        let peer = CorridorPeer()
        peer.advertisedChunkBytes = 540
        let link = CorridorLink(timeout: .milliseconds(30)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let cell = try XCTUnwrap(CorridorViewport(x: 0, y: 0).visibleCells.first)
        let data = Data((0..<2_000).map { UInt8(truncatingIfNeeded: $0 &* 37) })
        let stored = await link.sendCell(cell, data: data)
        XCTAssertTrue(stored)
        let begin = try XCTUnwrap(peer.messages.first { $0.topic == "map.cell.begin" })
        XCTAssertEqual(begin.body["chunk"], .number(540), "the Band must know the declared chunk size")
        let chunks = peer.messages.filter { $0.topic == "map.cell.chunk" }
        XCTAssertEqual(chunks.count, 4, "2,000 bytes need 4 chunks instead of 10")
        var restored = Data()
        for chunk in chunks.sorted(by: { number($0.body, "offset") < number($1.body, "offset") }) {
            guard case let .string(encoded)? = chunk.body["data"] else { return XCTFail("missing bytes") }
            restored.append(try XCTUnwrap(Data(base64Encoded: encoded)))
            // Worst-case 32-byte command ID; the full-frame planner uses the same 940-byte hardware bound.
            XCTAssertLessThanOrEqual(try ApplicationEnvelope.message(id: String(repeating: "x", count: 32), source: .ios,
                topic: chunk.topic, body: chunk.body).encoded().count, 940)
        }
        XCTAssertEqual(restored, data)
    }

    func testUnknownAdvertisedChunkSizeKeepsTheOriginalContract() async throws {
        let peer = CorridorPeer()
        peer.advertisedChunkBytes = 4_096
        let link = CorridorLink(timeout: .milliseconds(30)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let cell = try XCTUnwrap(CorridorViewport(x: 0, y: 0).visibleCells.first)
        let stored = await link.sendCell(cell, data: Data(repeating: 7, count: 1_000))
        XCTAssertTrue(stored)
        XCTAssertNil(peer.messages.first { $0.topic == "map.cell.begin" }?.body["chunk"])
        XCTAssertEqual(peer.messages.filter { $0.topic == "map.cell.chunk" }.count, 5)
    }

    func testOnlyConfirmedViewMovesDisplayedCameraAndOldEpochCannotAffectNewScene() async throws {
        let peer = CorridorPeer()
        let link = CorridorLink(timeout: .milliseconds(30)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let oldEpoch = try XCTUnwrap(link.epoch)
        let view = try CorridorViewport(x: 0, y: 8)
        let timestamp = Date(timeIntervalSince1970: 1234)
        var observed = false
        link.onViewRequest = { received, sequence, fix, missing in
            XCTAssertEqual(received, view); XCTAssertEqual(sequence, 1); XCTAssertEqual(fix, timestamp)
            XCTAssertEqual(missing, view.visibleCells.count)
            observed = true
        }
        let accepted = await link.sendView(view, fixTimestamp: timestamp)
        XCTAssertTrue(observed)
        XCTAssertTrue(accepted)
        XCTAssertNil(link.displayedViewport, "ACK is not visual completion")
        peer.reply(topic: "map.stream.state", body: ["epoch": .string(oldEpoch), "seq": .number(1),
            "displayedSeq": .number(1), "code": .string("ok"), "missing": .array([])])
        XCTAssertEqual(link.displayedViewport, view)
        XCTAssertEqual(link.displayedFixTimestamp, timestamp, "latency must use the displayed fix, not the newest pending GPS")
        XCTAssertTrue(link.diagnostic.contains("mode=tiles sent=1 displayed=1"))
        _ = await link.open(scene: "scene-2")
        XCTAssertNotEqual(link.epoch, oldEpoch)
        peer.reply(topic: "map.stream.state", body: ["epoch": .string(oldEpoch), "seq": .number(1),
            "displayedSeq": .number(1), "code": .string("ok"), "missing": .array([])])
        XCTAssertNil(link.displayedViewport)
    }

    func testStartingNewEpochCannotOverlapACellTransfer() async throws {
        let peer = CorridorPeer()
        let link = CorridorLink(timeout: .milliseconds(30)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        peer.holdChunks = true
        let cell = try CorridorViewport(x: 0, y: 0).visibleCells[0]
        let transfer = Task { await link.sendCell(cell, data: Data(repeating: 42, count: 1024)) }
        while peer.held.isEmpty { await Task.yield() }
        link.reset()
        peer.holdChunks = false
        peer.held.forEach { $0.resume() }; peer.held = []
        let stored = await transfer.value
        XCTAssertFalse(stored)
        XCTAssertFalse(peer.messages.contains { $0.topic == "map.cell.end" }, "cancelled epoch never sends an end")
        XCTAssertTrue(link.cachedCells.isEmpty)
    }

    func testVisibleReplacementWaitsForMatchingNativeDecode() async throws {
        let peer = CorridorPeer()
        let link = CorridorLink(timeout: .milliseconds(20)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let view = try CorridorViewport(x: 0, y: 0), cell = view.visibleCells[0]
        _ = await link.sendCell(cell, data: Data(repeating: 42, count: 100))
        _ = await link.sendView(view)
        peer.reply(topic: "map.stream.state", body: ["epoch": .string(link.epoch!), "displayedSeq": .number(1),
            "code": .string("ok"), "missing": .array([])])
        let unconfirmed = await link.sendCell(cell, data: Data(repeating: 43, count: 100))
        XCTAssertFalse(unconfirmed, "stored bytes alone cannot release a visible replacement decode slot")
    }

    func testReplacementDoesNotWaitForDecodeAfterItsCellLeavesTheDisplayedViewport() async throws {
        let peer = CorridorPeer()
        let link = CorridorLink(timeout: .milliseconds(50)) { try await peer.send($0, $1) }
        peer.receive = link.consume
        _ = await link.open(scene: "scene-1")
        let view = try CorridorViewport(x: 0, y: 0), cell = view.visibleCells[0]
        _ = await link.sendCell(cell, data: Data(repeating: 42, count: 100))
        _ = await link.sendView(view)
        peer.reply(topic: "map.stream.state", body: ["epoch": .string(link.epoch!), "displayedSeq": .number(1),
            "code": .string("ok"), "missing": .array([])])
        let transfer = Task { await link.sendCell(cell, data: Data(repeating: 43, count: 100)) }
        while peer.messages.filter({ $0.topic == "map.cell.end" }).count < 2 { await Task.yield() }
        _ = await link.sendView(try CorridorViewport(x: -128, y: 0))
        peer.reply(topic: "map.stream.state", body: ["epoch": .string(link.epoch!), "displayedSeq": .number(2),
            "code": .string("ok"), "missing": .array([])])
        let stored = await transfer.value
        XCTAssertTrue(stored, "an unmounted prefetch file must not force a decode-timeout recovery")
    }

    private func number(_ body: [String: JSONValue], _ key: String) -> Double {
        guard case let .number(value)? = body[key] else { return -1 }; return value
    }
}

@MainActor
private final class CorridorPeer {
    var messages: [(topic: String, body: [String: JSONValue])] = []
    var receive: ((ApplicationEnvelope) -> Void)?
    var correlate = true
    var busyBegins = 0
    var silentOpenings = 0
    var holdChunks = false
    var advertisedChunkBytes: Double?
    var held: [CheckedContinuation<Void, Never>] = []
    func send(_ topic: String, _ body: [String: JSONValue]) async throws -> String {
        messages.append((topic, body))
        let id = "cmd-\(messages.count)"
        if topic == "map.stream.open", silentOpenings > 0 {
            silentOpenings -= 1
        } else if topic == "map.stream.open" {
            var ready: [String: JSONValue] = ["epoch": body["epoch"]!, "scene": body["scene"]!,
                "version": .number(1), "cellSize": .number(128), "maximumFiles": .number(30), "maximumResident": .number(24)]
            if let advertisedChunkBytes { ready["cellChunkBytes"] = .number(advertisedChunkBytes) }
            reply(topic: "map.stream.ready", body: ready)
        } else if topic == "map.cell.begin" {
            let busy = busyBegins > 0
            if busy { busyBegins -= 1 }
            reply(topic: "map.cell.result", body: ["epoch": body["epoch"]!, "cell": body["cell"]!,
                "status": .string(busy ? "error" : "accepted"), "code": .string(busy ? "busy" : "ok"),
                "evicted": .array([]), "request": .string(id)])
        } else if topic == "map.cell.end" {
            reply(topic: "map.cell.result", body: ["epoch": body["epoch"]!, "cell": body["cell"]!,
                "status": .string("stored"), "code": .string("ok"), "evicted": .array([]),
                "request": .string(correlate ? id : "old-end")])
        } else if topic == "map.cell.chunk", holdChunks {
            await withCheckedContinuation { held.append($0) }
        }
        return id
    }
    func reply(topic: String, body: [String: JSONValue]) {
        receive?(.message(id: "band-result", source: .band, topic: topic, body: body))
    }
}
