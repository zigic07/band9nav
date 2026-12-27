import Foundation
import CoreGraphics
import CoreLocation
import SwiftUI
import UIKit
import XCTest
import BlueBandCore
import BlueBandCrypto
import BlueBandMapCore
import BlueBandProtocol
@testable import BlueBandMap

@MainActor
final class AppModelPickerTests: XCTestCase {
    func testFullFlowRunsAllPhasesAndExportsAfterDrainWithoutManualStop() async throws {
        let clock = ReplayClock(), sender = MeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: ShortAutomaticRouteTransport(), sender: sender,
            render: { request in
                let context = try XCTUnwrap(CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 1536, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: try XCTUnwrap(context.makeImage()), retainedFillLayers: 0,
                    retainedLineLayers: 0, retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0,
                    snapshotMilliseconds: 0, cacheState: "fixture", configuration: config)
            }, replayFactory: { full in NavigationReplay(now: { clock.time }, date: { clock.date },
                sleep: { try await clock.sleep($0) }, fullFlow: full) })
        defer { model.stopNavigation(); clock.finishSleeps() }
        model.performanceMapMode = .full
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.consume(.connected); model.startAutomaticNavigationTest(fullFlow: true)
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil { model.navigationInstructions.contains { $0.maneuver == .uTurn } }
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "band.displayed" } }
        // A controlled source clock covers five minutes without a long simulator test.
        for seconds in [1.0, 29, 60, 60, 40, 90] { await clock.advance(by: seconds) }
        await waitUntil { await sender.requests.count == 4 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await clock.advance(by: 10)
        await waitUntil { await sender.requests.count == 6 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        XCTAssertFalse(model.isNavigationRunning)
        let rows = try XCTUnwrap(model.preparedPerformanceTrace).split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        let phases = rows.filter { $0["event"] as? String == "automatic.phase" }.compactMap {
            ($0["metrics"] as? [String: Any])?["phase"] as? String
        }
        for phase in ["cachedMovement", "coverage", "turns", "zoomOut", "zoomIn", "drain", "fullFlowComplete"] {
            XCTAssertTrue(phases.contains(phase), phase)
        }
        let end = rows.first { $0["event"] as? String == "session.end" }?["metrics"] as? [String: Any]
        XCTAssertEqual(end?["reason"] as? String, "full-flow-complete")
        // Per-send callback bookkeeping froze RPK 0.6.23 on hardware; never request it.
        let requested = await sender.requests
        XCTAssertFalse(requested.contains { $0["callbacks"] != nil })
        XCTAssertFalse(rows.contains { $0["event"] as? String == "band.callbacks" })
        XCTAssertTrue(rows.contains { $0["event"] as? String == "replay.fix" })
    }

    func testLatencyQueuedArrivalDoesNotWaitAnotherSecondAfterDelayedACK() async throws {
        let sender = MeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: ShortAutomaticRouteTransport(), sender: sender,
            render: { request in
                let context = try XCTUnwrap(CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 1536, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: try XCTUnwrap(context.makeImage()), retainedFillLayers: 0,
                    retainedLineLayers: 0, retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0,
                    snapshotMilliseconds: 0, cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation(); Task { await sender.releaseNavigation() } }
        model.performanceMapMode = .full
        await sender.holdFirstNavigation()
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.navigationState == .arrived }, timeout: .seconds(4))
        await sender.releaseNavigation()
        await waitUntil({ await sender.navigationUpdates.contains { $0["status"] == .string("arrived") } },
            timeout: .milliseconds(500))
    }

    func testAutomaticRejectedArrivalStopsAndExportsFailureWithoutFinalProbe() async throws {
        try await assertAutomaticNavigationRejection(status: "arrived")
    }

    func testAutomaticRejectedMovementStopsAndExportsFailureWithoutFinalProbe() async throws {
        try await assertAutomaticNavigationRejection(status: "navigating")
    }

    private func assertAutomaticNavigationRejection(status: String) async throws {
        let sender = MeasurementProbeSender()
        await sender.rejectNavigation(status: status)
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: ShortAutomaticRouteTransport(), sender: sender,
            render: { request in
                let context = try XCTUnwrap(CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: try XCTUnwrap(context.makeImage()), retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation() }
        model.performanceMapMode = .full
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ await sender.navigationUpdates.contains { $0["status"] == .string(status) } }, timeout: .seconds(5))
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertEqual(model.navigationState, .failed("TEST_NAV_DELIVERY_FAILED"))
        let data = try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus)
        let text = String(decoding: data, as: UTF8.self)
        let rows = try data.split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        let end = rows.first { $0["event"] as? String == "session.end" }?["metrics"] as? [String: Any]
        XCTAssertEqual(end?["reason"] as? String, "TEST_NAV_DELIVERY_FAILED")
        XCTAssertTrue(text.contains("nav.delivery.failed"))
        XCTAssertTrue(text.contains("TEST_NAV_DELIVERY_FAILED"))
        XCTAssertFalse(text.contains("automatic.finished"), "a rejected update cannot become a successful arrival")
        let requests = await sender.requests.count
        XCTAssertEqual(requests, 2, "stop locally without probing a peer that rejected navigation")
    }

    func testAutomaticDisconnectPreservesFailureReasonAndExportsWithoutFinalProbe() async throws {
        let sender = MeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, sender: sender)
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        model.consume(.disconnected)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertEqual(model.navigationState, .failed("TEST_BAND_DISCONNECTED"))
        let rows = try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus).split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        XCTAssertTrue(rows.contains { $0["event"] as? String == "band.connection.disconnected" })
        let end = rows.first { $0["event"] as? String == "session.end" }?["metrics"] as? [String: Any]
        XCTAssertEqual(end?["reason"] as? String, "TEST_BAND_DISCONNECTED")
        // Replies already in flight must not revive the stopped test.
        try await answerAutomaticDiagnostics(model, sender: sender)
        XCTAssertFalse(model.isNavigationRunning)
        let requests = await sender.requests.count
        XCTAssertEqual(requests, 2)
    }

    func testAutomaticSamplesWhileRouteWaitsAndMissingPeriodicProbeStopsAndExports() async throws {
        let sender = MeasurementProbeSender(), gate = AutomaticRenderGate()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: SuspendedAutomaticRouteTransport(gate: gate), sender: sender)
        defer { model.stopNavigation(); Task { await gate.release() } }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil { model.navigationState == .routing }
        await waitUntil({ await sender.requests.count == 4 }, timeout: .seconds(12))
        guard await sender.requests.count == 4 else { return }
        try await answerAutomaticDiagnostics(model, sender: sender)
        XCTAssertTrue(model.isNavigationRunning)
        await waitUntil({ await sender.requests.count == 6 }, timeout: .seconds(12))
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertEqual(model.navigationState, .failed("TEST_BAND_DIAGNOSTICS_TIMEOUT"))
        let text = String(decoding: try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus), as: UTF8.self)
        XCTAssertTrue(text.contains("automatic.health.sample"))
        XCTAssertTrue(text.contains("measurement.probe.incomplete"))
        XCTAssertTrue(text.contains("TEST_BAND_DIAGNOSTICS_TIMEOUT"))
        try await answerAutomaticDiagnostics(model, sender: sender)
        await gate.release()
        for _ in 0..<100 { await Task.yield() }
        XCTAssertFalse(model.isNavigationRunning)
        let requests = await sender.requests.count
        XCTAssertEqual(requests, 6, "do not add a final probe to a silent peer")
    }

    func testAutomaticStopWhileProbeBlockedExportsAndOldWorkCannotRestartNavigation() async throws {
        let sender = BlockedMeasurementProbeSender(), manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true, sender: sender)
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.count == 2 }
        XCTAssertTrue(model.isNavigationRunning)
        model.stopNavigation()
        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertFalse(manager.backgroundEnabled)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        let data = try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("navigation.stopped")); XCTAssertTrue(text.contains("session.end"))
        await sender.releaseAll()
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(model.navigationState, .idle)
        XCTAssertNil(model.navigationRouteDistanceMeters)
    }

    func testAutomaticMissingDiagnosticsStopsAndPreparesExportByDeadline() async throws {
        let sender = BlockedMeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, sender: sender)
        defer { model.stopNavigation(); Task { await sender.releaseAll() } }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.count == 2 }
        try await Task.sleep(for: .seconds(9))
        XCTAssertEqual(model.navigationState, .failed("TEST_DIAGNOSTICS_INCOMPLETE"))
        XCTAssertFalse(model.isNavigationRunning)
        // The stop is bounded by the deadline; trace export (file sync) completes afterwards.
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        XCTAssertNotNil(model.preparedPerformanceTrace, model.automaticTestStatus)
        await diagnoseMissingAutomaticExport(model)
        XCTAssertNil(model.navigationStart)
    }

    func testAutomaticRouteFailureCollectsFinalDiagnosticsStopsAndExports() async throws {
        let sender = MeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: FailingAutomaticRouteTransport(), sender: sender)
        defer { model.stopNavigation() }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil { await sender.requests.count == 4 }
        XCTAssertTrue(model.isNavigationRunning, "Stop remains available during final diagnostics")
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        XCTAssertFalse(model.isNavigationRunning)
        let text = String(decoding: try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus), as: UTF8.self)
        XCTAssertTrue(text.contains("automatic.finished")); XCTAssertTrue(text.contains("navigation.failed"))
        XCTAssertTrue(text.contains("session.end"))
    }

    func testAutomaticArrivalStopsAndExportsWithoutManualLocationOrStop() async throws {
        let sender = MeasurementProbeSender()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: ShortAutomaticRouteTransport(), sender: sender,
            render: { request in
                let context = try XCTUnwrap(CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: try XCTUnwrap(context.makeImage()), retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation() }
        model.performanceMapMode = .full
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ await sender.requests.count == 4 }, timeout: .seconds(5))
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        XCTAssertFalse(model.isNavigationRunning)
        let text = String(decoding: try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus), as: UTF8.self)
        XCTAssertTrue(text.contains("replay.fix")); XCTAssertTrue(text.contains("automatic.finished"))
        XCTAssertTrue(text.contains("session.end"))
        let arrival = await sender.navigationUpdates.last { $0["status"] == .string("arrived") }
        XCTAssertNotNil(arrival, "endpoint must reach the normal navigation sender before teardown")
        XCTAssertTrue(text.contains("nav.delivery.ack"))
    }

    private func answerAutomaticDiagnostics(_ model: AppModel, sender: MeasurementProbeSender) async throws {
        let requests = Array(await sender.requests.suffix(2))
        let resource = try XCTUnwrap(requests.first { $0["transport"] == nil }?["request"])
        let transport = try XCTUnwrap(requests.first { $0["transport"] == .bool(true) }?["request"])
        model.consume(.received(.message(id: UUID().uuidString, source: .band, topic: "diagnostics.report", body: [
            "request": resource, "rpk": .number(40), "versionName": .string("0.7.0"), "perfVersion": .number(1),
            "perf": .object(["v": .number(1), "clockValid": .bool(true), "files": .number(0), "nodes": .number(0), "pendingDeletes": .number(0)])])))
        let native: [String: JSONValue] = ["v": .number(1), "clockValid": .bool(true), "saturated": .bool(false),
            "attempted": .number(2), "succeeded": .number(1), "failed": .number(0), "pending": .number(1),
            "peakPending": .number(2), "timeouts204": .number(0), "abandoned": .number(0),
            "lastCallbackMs": .number(5), "maxCallbackMs": .number(5)]
        model.consume(.received(.message(id: UUID().uuidString, source: .band, topic: "diagnostics.report",
            body: ["request": transport, "transport": .object(native)])))
    }

    // Called only after the bounded export assertion has already failed. Keep
    // storage failure distinct from lifecycle/queue delay in simulator logs.
    private func diagnoseMissingAutomaticExport(_ model: AppModel) async {
        guard model.preparedPerformanceTrace == nil else { return }
        let status = model.automaticTestStatus
        do {
            let data = try await model.performanceTrace.export()
            print("AUTOMATIC_EXPORT_DIAGNOSTIC status=\(status) directBytes=\(data.count)")
        } catch {
            let value = error as NSError
            print("AUTOMATIC_EXPORT_DIAGNOSTIC status=\(status) domain=\(value.domain) code=\(value.code)")
        }
    }

    func testLateMapPublicationCannotOverwriteQueuedAutomaticArrival() async throws {
        let sender = MeasurementProbeSender(), gate = AutomaticRenderGate()
        var renders = 0
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            navigationConfigured: true, routeTransport: ShortAutomaticRouteTransport(longer: true), sender: sender,
            render: { request in
                renders += 1
                if renders == 2 { await gate.pause() }
                let context = try XCTUnwrap(CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: try XCTUnwrap(context.makeImage()), retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation(); Task { await gate.release(); await sender.releaseNavigation() } }
        model.performanceMapMode = .full
        await sender.holdFirstNavigation()
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.navigationState == .arrived }, timeout: .seconds(5))
        XCTAssertGreaterThanOrEqual(renders, 2)
        await gate.release()
        for _ in 0..<100 { await Task.yield() }
        XCTAssertEqual(model.navigationDebugEntries.filter { $0.stage == "band.displayed" }.count, 1,
            "a cancelled late render cannot replace the arrival scene")
        await sender.releaseNavigation()
        await waitUntil({ await sender.requests.count == 4 }, timeout: .seconds(5))
        try await answerAutomaticDiagnostics(model, sender: sender)
        await waitUntil({ model.preparedPerformanceTrace != nil }, timeout: Self.exportTimeout)
        await diagnoseMissingAutomaticExport(model)
        let updates = await sender.navigationUpdates
        XCTAssertEqual(updates.last?["status"], .string("arrived"))
        let finalScene = await sender.finalScene()
        XCTAssertEqual(updates.last?["scene"], finalScene)
        let rows = try XCTUnwrap(model.preparedPerformanceTrace, model.automaticTestStatus).split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        let delivery = rows.first { $0["event"] as? String == "automatic.arrival.delivery" }?["metrics"] as? [String: Any]
        XCTAssertEqual(delivery?["acknowledged"] as? Bool, true)
    }

    func testStopRecordsAdmissionAndCleanupBeforeTerminalEvent() async throws {
        let manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true)
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        model.stopNavigation()
        let rows = try await model.performanceTrace.export().split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        let events = rows.compactMap { $0["event"] as? String }
        let requested = try XCTUnwrap(events.firstIndex(of: "navigation.stop.requested"))
        let stopped = try XCTUnwrap(events.firstIndex(of: "navigation.stopped"))
        let ended = try XCTUnwrap(events.firstIndex(of: "session.end"))
        XCTAssertLessThan(requested, stopped); XCTAssertLessThan(stopped, ended)
        XCTAssertEqual(model.navigationState, .idle)
        XCTAssertFalse(manager.backgroundEnabled)
    }

    func testAutomaticTestRejectsInstalledOldRPKWithoutWaitingForGPS() async throws {
        let sender = MeasurementProbeSender(), manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true, sender: sender)
        defer { model.stopNavigation() }
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        let requests = await sender.requests
        let resourceID = try XCTUnwrap(requests.first { $0["transport"] == nil }?["request"])
        model.consume(.received(.message(id: "old-rpk", source: .band, topic: "diagnostics.report",
            body: ["request": resourceID, "rpk": .number(31)])))
        await waitUntil { if case .failed("TEST_RPK_MISMATCH") = model.navigationState { return true }; return false }
        XCTAssertNil(model.navigationRouteDistanceMeters)
        XCTAssertFalse(manager.backgroundEnabled, "automatic tests cannot accidentally wait on physical GPS")
        let rows = try await model.performanceTrace.export().split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        XCTAssertTrue(rows.contains { $0["event"] as? String == "automatic.preflight.failed" })
        XCTAssertTrue(rows.contains { $0["event"] as? String == "session.end" })
    }

    func testAutomaticTestUsesSyntheticFixesOnlyAfterCompleteMatchingPreflight() async throws {
        let sender = MeasurementProbeSender(), manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true, routeTransport: ReplayRouteTransport(), sender: sender,
            render: { _ in throw CancellationError() })
        defer { model.stopNavigation() }
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.consume(.connected); model.startAutomaticNavigationTest()
        await waitUntil { await sender.requests.count == 2 }
        XCTAssertNil(model.navigationRouteDistanceMeters)
        let requests = await sender.requests
        let resourceID = try XCTUnwrap(requests.first { $0["transport"] == nil }?["request"])
        let transportID = try XCTUnwrap(requests.first { $0["transport"] == .bool(true) }?["request"])
        model.consume(.received(.message(id: "resource-good", source: .band, topic: "diagnostics.report", body: [
            "request": resourceID, "rpk": .number(40), "versionName": .string("0.7.0"), "perfVersion": .number(1),
            "perf": .object(["v": .number(1), "clockValid": .bool(true), "files": .number(0), "nodes": .number(0), "pendingDeletes": .number(0)])])))
        let native: [String: JSONValue] = ["v": .number(1), "clockValid": .bool(true), "saturated": .bool(false),
            "attempted": .number(2), "succeeded": .number(1), "failed": .number(0), "pending": .number(1),
            "peakPending": .number(2), "timeouts204": .number(0), "abandoned": .number(0),
            "lastCallbackMs": .number(5), "maxCallbackMs": .number(5)]
        model.consume(.received(.message(id: "transport-good", source: .band, topic: "diagnostics.report",
            body: ["request": transportID, "transport": .object(native)])))
        await waitUntil { model.navigationRouteDistanceMeters == 270 }
        XCTAssertFalse(manager.backgroundEnabled)
        XCTAssertEqual(model.activeMeasurement?.gpsSource, .replay)
        model.stopNavigation()
        let rows = try await model.performanceTrace.export().split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        XCTAssertTrue(rows.contains { $0["event"] as? String == "automatic.preflight.ready" })
        XCTAssertTrue(rows.contains { $0["event"] as? String == "gps.fix" })
    }

    func testBlockedDiagnosticSendExpiresAndOldCompletionCannotClearNextProbe() async throws {
        let sender = BlockedMeasurementProbeSender()
        let manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true, sender: sender)
        defer { model.stopNavigation(); Task { await sender.releaseAll() } }
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.consume(.connected); model.startNavigation()
        await waitUntil { await sender.count == 2 }
        try await Task.sleep(for: .seconds(9))
        XCTAssertTrue(model.performanceDiagnosticsStatus.hasPrefix("Thiếu chẩn đoán"))
        model.capturePerformanceDiagnostics()
        await waitUntil { await sender.count == 4 }
        await sender.releaseFirstPair()
        for _ in 0..<100 { await Task.yield() }
        model.capturePerformanceDiagnostics()
        let count = await sender.count
        XCTAssertEqual(count, 4, "late completion must not release a successor's capture guard")
        let data = try await model.performanceTrace.export()
        let rows = try data.split(separator: 10).map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]) }
        XCTAssertTrue(rows.contains { $0["event"] as? String == "measurement.probe.incomplete" })
    }

    func testDiagnosticsRequireMatchingLiveSessionAndCompleteResourceReply() async throws {
        let sender = MeasurementProbeSender()
        let manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true, sender: sender)
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.consume(.connected); model.startNavigation()
        await waitUntil { await sender.requests.count == 2 }
        let requests = await sender.requests
        let resourceID = try XCTUnwrap(requests.first { $0["transport"] == nil }?["request"])
        let transportID = try XCTUnwrap(requests.first { $0["transport"] == .bool(true) }?["request"])
        var resource: [String: JSONValue] = ["request": resourceID, "rpk": .number(34), "versionName": .string("0.6.19"),
            "perfVersion": .number(1), "perf": .object(["v": .number(1), "clockValid": .bool(true)])]
        let native: [String: JSONValue] = ["v": .number(1), "clockValid": .bool(true), "saturated": .bool(false),
            "attempted": .number(2), "succeeded": .number(1), "failed": .number(0), "pending": .number(1),
            "peakPending": .number(2), "timeouts204": .number(0), "abandoned": .number(0),
            "lastCallbackMs": .number(5), "maxCallbackMs": .number(5)]
        let transport = ApplicationEnvelope.message(id: "native", source: .band, topic: "diagnostics.report",
            body: ["request": transportID, "transport": .object(native)])
        model.consume(.received(.message(id: "resource", source: .band, topic: "diagnostics.report", body: resource)))
        model.consume(.received(transport))
        XCTAssertFalse(model.performanceDiagnosticsStatus.hasPrefix("Đã nhận đủ"), "partial perf is not measurement readiness")
        resource["perf"] = .object(["v": .number(1), "clockValid": .bool(true), "files": .number(0), "nodes": .number(0), "pendingDeletes": .number(0)])
        model.consume(.received(.message(id: "complete", source: .band, topic: "diagnostics.report", body: resource)))
        XCTAssertTrue(model.performanceDiagnosticsStatus.hasPrefix("Đã nhận đủ"))
        model.stopNavigation(); model.startNavigation()
        model.consume(.received(transport))
        model.consume(.received(.message(id: "late", source: .band, topic: "diagnostics.report", body: resource)))
        model.stopNavigation()
        let data = try await model.performanceTrace.export()
        let rows = try data.split(separator: 10).map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]) }
        let latest = rows.last?["sessionId"] as? String
        XCTAssertFalse(rows.contains { $0["sessionId"] as? String == latest && $0["event"] as? String == "band.transport" })
    }

    func testFullFrameComparisonDoesNotOpenCorridorEvenIfInputsChangeDuringSession() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(streaming: true)
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender, render: { request in
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "fixture", configuration: config)
            })
        defer { model.stopNavigation() }
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.performanceMapMode = .full
        model.consume(.connected); model.startNavigation()
        model.performanceMapMode = .automatic
        await waitUntil { manager.updating }
        location.locationManager(manager, didUpdateLocations: [CLLocation(coordinate: .init(latitude: 0, longitude: 0),
            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())])
        await waitUntil { model.routePreviewPNG != nil }
        let opens = await sender.streamOpens
        XCTAssertEqual(opens, 0)
        XCTAssertNil(model.routePreviewTiles)
    }

    func testMeasurementSnapshotIsBoundedAndDoesNotChangeDuringNavigation() async throws {
        let manager = TestLocationManager()
        let model = makeModel(central: PickerCentral(), authMode: .missing,
            location: ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true }),
            navigationConfigured: true)
        model.destinationLatitudeInput = "21.1"; model.destinationLongitudeInput = "106.1"
        model.performanceCaseID = "fg test/中文-01" + String(repeating: "x", count: 40)
        model.performanceGPSSource = .replay; model.performanceMapMode = .full
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        let snapshot = try XCTUnwrap(model.activeMeasurement)
        XCTAssertEqual(snapshot.caseID, "fgtest-01" + String(repeating: "x", count: 23))
        XCTAssertEqual(snapshot.caseID.utf8.count, 32)
        model.performanceMapMode = .automatic; model.performanceCaseID = "next-case"
        model.startNavigation() // duplicate Start must not replace the running trace
        XCTAssertEqual(model.activeMeasurement, snapshot)
        model.markMeasurementPhase(.turn); model.markVisibleProblem()
        model.stopNavigation()
        let rows = try await model.performanceTrace.export().split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        XCTAssertEqual(rows.filter { $0["event"] as? String == "navigation.intent" }.count, 1)
        let metadata = try XCTUnwrap(rows.first?["metrics"] as? [String: Any])
        XCTAssertEqual(metadata["mapMode"] as? String, "full")
        XCTAssertEqual(metadata["testCaseID"] as? String, snapshot.caseID)
        XCTAssertTrue(rows.contains { $0["event"] as? String == "measurement.phase" })
        XCTAssertTrue(rows.contains { $0["event"] as? String == "measurement.observation" })
    }

    func testRejectedStartStillRecordsIntentAndTerminalReason() async throws {
        let model = makeModel(central: PickerCentral(), authMode: .missing)
        model.startNavigation()
        let data = try await model.performanceTrace.export()
        let rows = try data.split(separator: 10).map { try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]) }
        XCTAssertEqual(rows.prefix(2).compactMap { $0["event"] as? String }, ["session.start", "navigation.intent"])
        let metadata = try XCTUnwrap(rows.first?["metrics"] as? [String: Any])
        XCTAssertEqual(metadata["measurementVersion"] as? Int, 2)
        XCTAssertNotNil(metadata["osVersion"])
        XCTAssertNotNil(metadata["deviceModel"])
        XCTAssertTrue(rows.contains { $0["event"] as? String == "navigation.rejected" })
        XCTAssertTrue(rows.contains { $0["event"] as? String == "session.end" })
    }

    func testPhoneTileViewClipsAndTranslatesNativePixelsWithoutSeams() throws {
        for (x, y) in [(0, 0), (-17, 9), (127, -129)] {
            let viewport = try CorridorViewport(x: x, y: y)
            var images: [CorridorCell: UIImage] = [:]
            for cell in viewport.visibleCells {
                let red = UInt8((cell.column + 2) * 40), green = UInt8((cell.row + 2) * 25)
                let bytes = (0..<128).flatMap { row in
                    (0..<128).flatMap { _ in [red, green, UInt8(row), UInt8(255)] }
                }
                let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
                let pixels = try XCTUnwrap(CGImage(width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 32,
                    bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
                images[cell] = UIImage(cgImage: pixels)
            }
            let renderer = ImageRenderer(content: CorridorPreviewView(viewport: viewport, images: images))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage)
            XCTAssertEqual(image.size, CGSize(width: 192, height: 490))
            let attachment = XCTAttachment(image: image)
            attachment.name = "phone-tiles-\(x)-\(y)"; attachment.lifetime = .keepAlways
            add(attachment)
            for (px, py) in [(0, 0), (17, 9), (128, 128), (96, 353), (191, 489)] {
                let column = Int(floor(Double(px - x) / 128)), row = Int(floor(Double(py - y) / 128))
                let expected = [(column + 2) * 40, (row + 2) * 25, py - y - row * 128, 255]
                let pixel = try XCTUnwrap(image.cgImage?.cropping(to: CGRect(x: px, y: py, width: 1, height: 1)))
                var rgba = [UInt8](repeating: 0, count: 4)
                let context = try XCTUnwrap(CGContext(data: &rgba, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
                for channel in 0..<4 {
                    XCTAssertLessThanOrEqual(abs(Int(rgba[channel]) - expected[channel]), 1,
                        "offset \(x),\(y) pixel \(px),\(py) channel \(channel)")
                }
            }
        }
    }

    func testTheAttributionIsReadableOnTheDarkAndOnTheLightPreview() throws {
        let viewport = try CorridorViewport(x: 0, y: 0)
        for (isLight, ground) in [(false, UInt8(14)), (true, UInt8(241))] {
            let provider = try XCTUnwrap(CGDataProvider(data: Data((0..<128 * 128).flatMap { _ in [ground, ground, ground, UInt8(255)] }) as CFData))
            let pixels = try XCTUnwrap(CGImage(width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
            let images = Dictionary(uniqueKeysWithValues: viewport.visibleCells.map { ($0, UIImage(cgImage: pixels)) })
            let renderer = ImageRenderer(content: CorridorPreviewView(viewport: viewport, images: images, isLight: isLight))
            renderer.scale = 3
            let text = try XCTUnwrap(renderer.uiImage?.cgImage?.cropping(to: CGRect(x: 180, y: 1_350, width: 216, height: 60)))
            var rgba = [UInt8](repeating: 0, count: 216 * 60 * 4)
            let context = try XCTUnwrap(CGContext(data: &rgba, width: 216, height: 60, bitsPerComponent: 8, bytesPerRow: 216 * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(text, in: CGRect(x: 0, y: 0, width: 216, height: 60))
            let contrast = stride(from: 0, to: rgba.count, by: 4).map { abs(Int(rgba[$0]) - Int(ground)) }.max() ?? 0
            XCTAssertGreaterThan(contrast, 120, isLight ? "light" : "dark")
        }
    }

    func testCorridorConsumesGPSInBackgroundWithoutFullFrameReloads() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(streaming: true)
        let cellProbe = CellRenderProbe()
        var fullFrames = 0
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender, render: { request in
                fullFrames += 1
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "fixture", configuration: config)
            }, cellRender: { _, _, cell in try await cellProbe.render(cell) })
        defer { model.stopNavigation() }
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "map.stream.displayed" } }
        await waitUntil { await sender.cellKeys.count >= 10 }
        await waitUntil { model.routePreviewTiles != nil }
        let initialPreview = model.routePreviewTiles
        XCTAssertEqual(initialPreview?.viewport, try CorridorViewport(x: 0, y: 0))
        XCTAssertEqual(initialPreview?.images.count, initialPreview?.viewport.visibleCells.count)
        let initialRenders = await cellProbe.count
        let initialCells = await sender.cellKeys
        await cellProbe.pause()
        await sender.holdViewAcknowledgements()
        model.applicationStateChanged("inactive")
        model.applicationStateChanged("background")
        location.locationManager(manager, didUpdateLocations: [fix(0.00001), fix(0.00002)])
        await waitUntil { await sender.streamY > 0 }
        await waitUntil { await cellProbe.blockedCell != nil }
        let nextCell = await cellProbe.blockedCell
        XCTAssertNotNil(nextCell)
        if let nextCell {
            XCTAssertFalse(initialCells.contains(nextCell.key),
                "entering forward coverage must precede route recoloring, or continuous GPS can starve prefetch")
        }
        await sender.releaseViewAcknowledgements()
        await cellProbe.resume()
        await waitUntil { await sender.cellKeys.count >= 12 }
        let additionalRenders = await cellProbe.count - initialRenders
        XCTAssertLessThanOrEqual(additionalRenders, 5, "reuse unchanged base/route cells, render only changed path plus entering margin")
        XCTAssertEqual(fullFrames, 1, "movement must translate the cached map, not render another full frame")
        XCTAssertTrue(manager.updating)
        XCTAssertLessThan(model.lastMapFixAgeMilliseconds ?? .max, 1_000)
        XCTAssertEqual(model.routePreviewTiles?.viewport, initialPreview?.viewport,
            "background navigation should not do invisible phone preview work")
        model.applicationStateChanged("active")
        let displayedY = await sender.streamY
        await waitUntil { model.routePreviewTiles?.viewport.y == displayedY }
        if let moved = model.routePreviewTiles, let initialPreview {
            XCTAssertNotEqual(moved.viewport, initialPreview.viewport)
            XCTAssertEqual(Set(moved.images.keys), Set(moved.viewport.visibleCells), "publish only complete coverage")
            // Translation reuses native images; no full PNG re-encode on each fix.
            let cell = try XCTUnwrap(initialPreview.viewport.visibleCells.first { $0.column == 0 && $0.row == 0 })
            XCTAssertTrue(moved.images[cell] === initialPreview.images[cell])
        }
        let cells = await sender.cellKeys.count
        XCTAssertLessThanOrEqual(cells, 30)
        location.locationManager(manager, didUpdateLocations: [fix(0.0011)])
        await waitUntil { await sender.streamOpens >= 2 }
        XCTAssertEqual(fullFrames, 2, "a large camera change needs one fresh full frame and epoch")
        model.stopNavigation()
        XCTAssertNil(model.routePreviewTiles)
        let views = await sender.streamViews
        location.locationManager(manager, didUpdateLocations: [fix(0.00003)])
        try await Task.sleep(for: .milliseconds(50))
        let stoppedViews = await sender.streamViews
        XCTAssertEqual(stoppedViews, views)
        XCTAssertNil(model.routePreviewTiles, "late GPS must not restore a stopped preview")
        let exported = try await model.performanceTrace.export()
        let records = try exported.split(separator: 10).map { try JSONSerialization.jsonObject(with: Data($0)) as! [String: Any] }
        let currentSession = records.last?["sessionId"] as? String
        let current = records.filter { $0["sessionId"] as? String == currentSession }
        XCTAssertTrue(current.contains { $0["event"] as? String == "session.end" })
        let received = current.filter { $0["event"] as? String == "gps.fix" }
        XCTAssertFalse(received.isEmpty)
        XCTAssertTrue(received.allSatisfy { $0["fixId"] != nil && ($0["metrics"] as? [String: Any])?["gpsInputAgeMs"] != nil })
        let confirmed = current.filter { $0["event"] as? String == "map.confirmed" }
        XCTAssertFalse(confirmed.isEmpty)
        XCTAssertTrue(confirmed.allSatisfy { $0["fixId"] != nil })

    }

    func testNextMapRendersWhilePreviousMapAwaitsBandDisplay() async throws {
        try await exercisePreparedFrame(supersede: false, stop: false)
    }

    func testPreparedMapIsDiscardedWhenNewGPSMovesBeyondItsCamera() async throws {
        try await exercisePreparedFrame(supersede: true, stop: false)
    }

    func testStoppingNavigationDiscardsThePreparedFrameAndLateDisplay() async throws {
        try await exercisePreparedFrame(supersede: false, stop: true)
    }

    func testRerouteDiscardsThePreparedFrameFromThePreviousRoute() async throws {
        try await exercisePreparedFrame(supersede: true, stop: false, reroute: true)
    }

    private func exercisePreparedFrame(supersede: Bool, stop: Bool, reroute: Bool = false) async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(deferResults: true)
        let replacementTransport = ReplacementRouteTransport()
        let routeTransport: any MapHTTPTransport = reroute ? replacementTransport : ReplayRouteTransport()
        var requests: [VietmapSnapshotRequest] = []
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: routeTransport, sender: sender, render: { request in
                requests.append(request)
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation() }
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { await sender.pendingResult != nil }
        let firstScene = await sender.prepareValue("sceneId")
        location.locationManager(manager, didUpdateLocations: [fix(0.0001), fix(0.0002)])
        await waitUntil { requests.count == 2 }
        XCTAssertEqual(requests.last?.matchedPosition.latitude ?? -1, 0.0002, accuracy: 0.00001)
        let stillFirstScene = await sender.prepareValue("sceneId")
        XCTAssertEqual(stillFirstScene, firstScene, "preparing B must not send it before A is confirmed")
        XCTAssertNil(model.routePreviewPNG)
        if stop {
            model.stopNavigation()
            await sender.deliverResult()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertNil(model.routePreviewPNG)
            XCTAssertEqual(model.navigationState, .idle)
            XCTAssertEqual(requests.count, 2)
            let sceneAfterStop = await sender.prepareValue("sceneId")
            XCTAssertEqual(sceneAfterStop, firstScene)
            return
        }
        if supersede {
            if reroute {
                for _ in 0..<3 {
                    let processed = model.navigationDebugEntries.filter { $0.stage == "guidance.fix" }.count
                    location.locationManager(manager, didUpdateLocations: [CLLocation(coordinate: .init(latitude: 0.0002, longitude: -0.001),
                        altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())])
                    await waitUntil { model.navigationDebugEntries.filter { $0.stage == "guidance.fix" }.count > processed }
                }
                await waitUntil { model.navigationInstructions.first?.streetName == "Replacement" }
            }
            location.locationManager(manager, didUpdateLocations: [fix(0.0006)])
            await waitUntil { model.navigationDebugEntries.contains { $0.stage == "guidance.fix" && $0.detail.contains("remainingM=44") } }
        }
        await sender.deliverResult()
        await waitUntil { await sender.prepareValue("sceneId") != firstScene }
        await waitUntil { await sender.pendingResult != nil }
        await sender.deliverResult()
        await waitUntil { model.navigationDebugEntries.filter { $0.stage == "band.displayed" }.count == 2 }
        XCTAssertEqual(requests.count, supersede ? 3 : 2, "reuse only a current prepared camera")
        XCTAssertEqual(requests.last?.matchedPosition.latitude ?? -1, supersede ? 0.0006 : 0.0002, accuracy: 0.00001)
        if supersede { XCTAssertTrue(model.navigationDebugEntries.contains { $0.stage == "map.prepared.discard" }) }
        if reroute { XCTAssertEqual(requests.last?.route.instructions.first?.streetName, "Replacement") }
        XCTAssertTrue(model.navigationDebugEntries.contains { $0.stage == "map.pipeline" && $0.detail.contains("queueMs=") && $0.detail.contains("frameGapMs=") })
    }

    func testTransferTimeoutResumesOnTheLatestGPSWithoutRestartingNavigation() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(failChunks: true)
        var requests: [VietmapSnapshotRequest] = []
        let resumed = expectation(description: "fresh map after Band reset")
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender, render: { request in
                requests.append(request)
                if requests.count == 2 { resumed.fulfill() }
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        defer { model.stopNavigation() }
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "map.refresh.failed" } }
        model.applicationStateChanged("inactive")
        model.applicationStateChanged("background")
        location.locationManager(manager, didUpdateLocations: [fix(0.0004)])
        await sender.wakeForReset()
        await fulfillment(of: [resumed], timeout: 8)
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "band.displayed" } }
        XCTAssertEqual(requests.count, 2, "do not reload provider maps while waiting for Band reset")
        XCTAssertEqual(requests.last?.matchedPosition.latitude ?? -1, 0.0004, accuracy: 0.00001)
        XCTAssertTrue(model.navigationDebugEntries.contains { $0.stage == "map.resume.result" && $0.detail == "ready" })
        XCTAssertTrue(manager.updating)
    }

    func testMovingGPSIsNotBlockedByRenderingAndFinalFixPublishesAfterCooldown() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(deferResults: true)
        var requests: [VietmapSnapshotRequest] = []
        let renderedTwice = expectation(description: "newest GPS snapshot after cooldown")
        let model = makeModel(
            central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender,
            render: { request in
                requests.append(request)
                if requests.count == 1 { try await Task.sleep(for: .milliseconds(200)) }
                if requests.count == 2 { renderedTwice.fulfill() }
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                                        bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(),
                                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let configuration = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0,
                    retainedLineLayers: 0, retainedSymbolLayers: 0, zoom: configuration.zoom,
                    styleLoadMilliseconds: 0, snapshotMilliseconds: 200, cacheState: "cpu-warm",
                    configuration: configuration)
            }
        )
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        let delivery = Task {
            for _ in 0..<2 {
                await waitUntil { await sender.pendingResult != nil }
                // Model the Band's asynchronous image decode after the final command ACK.
                try? await Task.sleep(for: .milliseconds(50))
                if Task.isCancelled { return }
                await sender.deliverResult()
            }
        }
        defer { delivery.cancel(); model.stopNavigation() }
        model.destinationLatitudeInput = "0.002"
        model.destinationLongitudeInput = "0.001"
        model.consume(.connected)
        model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                       horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { requests.count == 1 }
        location.locationManager(manager, didUpdateLocations: [fix(0.0001), fix(0.0002)])
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "guidance.fix" } }
        XCTAssertEqual(requests.count, 1, "guidance must consume movement before slow render finishes")
        XCTAssertEqual(location.acceptedFixCount, 3)
        await fulfillment(of: [renderedTwice], timeout: 3)
        await waitUntil { model.navigationDebugEntries.filter { $0.stage == "band.displayed" }.count == 2 }
        XCTAssertNotNil(model.routePreviewPNG)
        XCTAssertNotNil(model.lastMapFixAgeMilliseconds)
        XCTAssertGreaterThanOrEqual(model.navigationDebugEntries.filter { $0.stage == "nav.update" }.count, 2,
                                    "a displayed scene must unblock live guidance updates")
        XCTAssertLessThan(model.lastMapFixAgeMilliseconds ?? .max, 5_000)
        let concurrentChunks = await sender.maximumConcurrentChunks
        XCTAssertLessThanOrEqual(concurrentChunks, 4)
        XCTAssertTrue(model.navigationDebugExport.contains("window=4"),
                      "navigation uses four bounded slots even when a compact frame needs only one chunk")
        XCTAssertEqual(requests.last?.matchedPosition.latitude ?? -1, 0.0002, accuracy: 0.00001)
        let updates = model.navigationDebugEntries.filter { $0.stage == "nav.update" }
        XCTAssertFalse(updates.contains { $0.detail.contains("distanceM=111 ") },
                       "the initial frame must not overwrite the newer 89 m guidance after its delayed display")
        for request in requests {
            let config = try VietmapSnapshotConfiguration.make(request)
            let marker = config.point(for: request.matchedPosition)
            XCTAssertEqual(marker.x, 96, accuracy: 0.5)
            XCTAssertEqual(marker.y, 353, accuracy: 0.5)
        }
        model.stopNavigation()
    }

    func testInterruptedRenderRetriesTheFinalFixWithoutAnotherGPSCallback() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession()
        var attempts = 0
        let retry = expectation(description: "retry interrupted foreground render on the final fix")
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender, render: { request in
                attempts += 1
                if attempts == 1 { throw CancellationError() }
                retry.fulfill()
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        location.locationManager(manager, didUpdateLocations: [CLLocation(coordinate: .init(latitude: 0, longitude: 0),
            altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())])
        await fulfillment(of: [retry], timeout: 3)
        model.stopNavigation()
    }

    func testFailedMapRefreshDoesNotHammerProviderWhileGPSKeepsAdvancing() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        var attempts = 0
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), render: { _ in
                attempts += 1
                throw VietmapStyleError.httpStatus(429)
            })
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "map.refresh.failed" } }
        location.locationManager(manager, didUpdateLocations: [fix(0.0001), fix(0.0002)])
        try await Task.sleep(for: .milliseconds(1300))
        XCTAssertEqual(attempts, 1, "a failed map request needs a cooldown independent of GPS cadence")
        XCTAssertEqual(location.acceptedFixCount, 3)
        model.stopNavigation()
    }

    func testTerminalBandFailureDoesNotRenderAgainAfterTheRetryCooldown() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let sender = WindowedRouteCardSession(failChunks: true)
        var renders = 0
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: ReplayRouteTransport(), sender: sender, render: { request in
                renders += 1
                let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
                    bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
                let config = try VietmapSnapshotConfiguration.make(request)
                return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
                    retainedSymbolLayers: 0, zoom: config.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
                    cacheState: "cpu-warm", configuration: config)
            })
        await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        model.consume(.connected); model.startNavigation()
        await waitUntil { manager.updating }
        func fix(_ latitude: Double) -> CLLocation {
            CLLocation(coordinate: .init(latitude: latitude, longitude: 0), altitude: 0,
                horizontalAccuracy: 5, verticalAccuracy: 5, course: 0, speed: 3, timestamp: Date())
        }
        location.locationManager(manager, didUpdateLocations: [fix(0)])
        await waitUntil { model.navigationDebugEntries.contains { $0.stage == "map.refresh.failed" } }
        location.locationManager(manager, didUpdateLocations: [fix(0.0001)])
        try await Task.sleep(for: .milliseconds(5500))
        XCTAssertEqual(renders, 1, "a terminal Band session cannot display a newly fetched/rendered map")
        XCTAssertEqual(location.acceptedFixCount, 2, "keep consuming GPS while waiting for reconnect")
        model.stopNavigation()
    }

    func testCancelledNavigationEpilogueCannotStopRestartedGPS() async {
        let central = PickerCentral()
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let model = makeModel(central: central, authMode: .missing, location: location, navigationConfigured: true)
        model.destinationLatitudeInput = "21.1"
        model.destinationLongitudeInput = "106.1"
        model.consume(.connected)
        model.startNavigation()
        await waitUntil { manager.updating }
        model.stopNavigation()
        model.startNavigation()
        for _ in 0..<100 { await Task.yield() }
        XCTAssertTrue(manager.updating, "old navigation defer must not stop the new session")
        XCTAssertTrue(manager.backgroundEnabled)
        XCTAssertEqual(model.navigationState, .waitingForGPS)
        model.stopNavigation()
    }

    func testNavigationMarkerIsFixedAtTheLowerCenter() {
        XCTAssertEqual(AppModel.fixedNavigationMarker, ScreenPoint(x: 96, y: 353))
    }

    func testHeadingBucketRoundsCompassCourseIntoEightResources() {
        XCTAssertEqual(AppModel.headingBucket(-1), 0)
        XCTAssertEqual(AppModel.headingBucket(22), 0)
        XCTAssertEqual(AppModel.headingBucket(23), 1)
        XCTAssertEqual(AppModel.headingBucket(180), 4)
        XCTAssertEqual(AppModel.headingBucket(359), 0)
    }

    func testRouteHeadingRequiresReliableMovement() {
        XCTAssertNil(AppModel.initialRouteHeading(courseDegrees: 214, speedMetersPerSecond: -1))
        XCTAssertNil(AppModel.initialRouteHeading(courseDegrees: 214, speedMetersPerSecond: 0))
        XCTAssertNil(AppModel.initialRouteHeading(courseDegrees: -1, speedMetersPerSecond: 5))
        XCTAssertNil(AppModel.initialRouteHeading(courseDegrees: 361, speedMetersPerSecond: 5))
        XCTAssertEqual(AppModel.initialRouteHeading(courseDegrees: 214.4, speedMetersPerSecond: 1), 214)
        XCTAssertEqual(AppModel.routeHeading(courseDegrees: 214.4), 214)
    }

    func testSelectingWithoutAuthKeyKeepsOwnedScanActive() async {
        let central = PickerCentral()
        let model = makeModel(central: central, authMode: .missing)
        let scanTask = Task { await model.scan() }
        await waitUntil { await central.scanCount() == 1 }

        await model.connect(to: candidate)

        XCTAssertEqual(model.sessionState, .scanning)
        XCTAssertEqual(model.errorMessage, "Hãy lưu AuthKey trước khi kết nối.")
        await finishAndAwait(scanTask, central: central, scanIndex: 0)
    }

    func testSelectingWithUnreadableAuthKeyKeepsOwnedScanActive() async {
        let central = PickerCentral()
        let model = makeModel(central: central, authMode: .invalid)
        let scanTask = Task { await model.scan() }
        await waitUntil { await central.scanCount() == 1 }

        await model.connect(to: candidate)

        XCTAssertEqual(model.sessionState, .scanning)
        XCTAssertEqual(model.errorMessage, "Không đọc được AuthKey trong Keychain.")
        await finishAndAwait(scanTask, central: central, scanIndex: 0)
    }

    func testStaleScanEpilogueCannotResetExplicitRescan() async {
        let central = PickerCentral()
        let model = makeModel(central: central, authMode: .missing)
        let firstScan = Task { await model.scan() }
        await waitUntil { await central.scanCount() == 1 }

        await model.stopScan()
        let secondScan = Task { await model.scan() }
        await waitUntil {
            let count = await central.scanCount()
            return count == 2 && model.sessionState == .scanning
        }

        await central.finishScan(at: 0)
        await firstScan.value

        XCTAssertEqual(model.sessionState, .scanning)
        await finishAndAwait(secondScan, central: central, scanIndex: 1)
    }

    func testCancellingScanConsumerStopsItsOwnedCentralScan() async {
        let central = PickerCentral()
        let model = makeModel(central: central, authMode: .missing)
        let scanTask = Task { await model.scan() }
        await waitUntil { await central.scanCount() == 1 }

        scanTask.cancel()

        await waitUntil { await central.stopCount() == 1 }
        await scanTask.value
        XCTAssertEqual(model.sessionState, .idle)
    }

    // MARK: - Band 9 fork: destination search

    func testPlaceSearchDebouncesTypingAndSavesThePickedPlaceAsDestination() async throws {
        let transport = PlaceSearchTransport()
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "place-search-" + UUID().uuidString))
        let model = makeModel(central: PickerCentral(), authMode: .missing, navigationConfigured: true,
            placeTransport: transport, defaults: defaults)
        XCTAssertNil(model.destinationLabel)
        for text in ["ch", "cho", "cho ben thanh"] {
            model.placeQuery = text
            model.placeQueryChanged()
        }
        XCTAssertTrue(model.isSearchingPlaces)
        await waitUntil { model.placeSuggestions.count == 1 }
        let lookups = await transport.count(path: "/api/autocomplete/v4")
        XCTAssertEqual(lookups, 1, "typing must be debounced into one provider request")
        XCTAssertFalse(model.isSearchingPlaces)
        let suggestion = try XCTUnwrap(model.placeSuggestions.first)
        XCTAssertEqual(suggestion.display, "Chợ Bến Thành, Phường Bến Thành")

        let saved = await model.selectPlace(suggestion)

        XCTAssertTrue(saved)
        XCTAssertEqual(model.destinationLatitudeInput, "10.772500")
        XCTAssertEqual(model.destinationLongitudeInput, "106.698000")
        XCTAssertEqual(model.destinationLabel, "Chợ Bến Thành, Phường Bến Thành")
        XCTAssertEqual(defaults.string(forKey: "destinationLatitude"), "10.772500")
        XCTAssertEqual(defaults.string(forKey: "destinationName"), "Chợ Bến Thành, Phường Bến Thành")
        XCTAssertTrue(model.placeSuggestions.isEmpty)
        XCTAssertNil(model.resolvingPlaceID)
        let details = await transport.count(path: "/api/place/v4")
        XCTAssertEqual(details, 1, "coordinates are fetched once, for the picked suggestion only")
        XCTAssertEqual(model.destinationTitle?.name, "Chợ Bến Thành")
        XCTAssertEqual(model.destinationTitle?.address, "Phường Bến Thành")
        // Hand-edited coordinates no longer belong to the picked place.
        model.destinationLatitudeInput = "10.5"
        XCTAssertEqual(model.destinationLabel, "10.5, 106.698000")
    }

    func testPlaceSearchWithoutServiceKeyAsksForConfigurationAndSendsNothing() async throws {
        let transport = PlaceSearchTransport()
        let model = makeModel(central: PickerCentral(), authMode: .missing, placeTransport: transport)
        model.placeQuery = "cho ben thanh"
        model.placeQueryChanged()
        XCTAssertEqual(model.placeSearchMessage, "Hãy lưu Vietmap Service/API key trong Cài đặt trước khi tìm.")
        XCTAssertFalse(model.isSearchingPlaces)
        try await Task.sleep(for: .milliseconds(400))
        let lookups = await transport.count(path: "/api/autocomplete/v4")
        XCTAssertEqual(lookups, 0)
    }

    func testPlaceSearchExplainsQuotaOrWrongKeyAndClearsOnShortText() async throws {
        let transport = PlaceSearchTransport(status: 423)
        let model = makeModel(central: PickerCentral(), authMode: .missing, navigationConfigured: true,
            placeTransport: transport)
        model.placeQuery = "cho ben thanh"
        model.placeQueryChanged()
        await waitUntil { model.placeSearchMessage != nil }
        XCTAssertTrue(model.placeSearchMessage?.contains("423") == true)
        XCTAssertTrue(model.placeSuggestions.isEmpty)
        XCTAssertFalse(model.isSearchingPlaces)
        model.placeQuery = "c"
        model.placeQueryChanged()
        XCTAssertNil(model.placeSearchMessage)
    }

    // MARK: - Band 9 fork: phone launches and relaunches Band app

    func testOpenBandApplicationRelaunchesEvenAfterRPKReady() async throws {
        let (model, transport) = try makeLaunchableModel(installed: [band9Identity])
        defer { Task { await model.disconnect() } }

        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready && model.sessionState == .applicationReady }
        let initialLists = await transport.listRequestCount
        let initialLaunches = await transport.launchCommands.count
        XCTAssertEqual(initialLists, 1)
        XCTAssertEqual(initialLaunches, 1)

        // Closing the app on the Band leaves the BLE session alive (rpkState stays .ready).
        // Tapping "Mở app trên vòng" must still send 20/4 directly without re-listing 20/0.
        let relaunch = await model.openBandApplication()
        XCTAssertEqual(relaunch, .launched)
        let listsAfterRelaunch = await transport.listRequestCount
        let launchesAfterRelaunch = await transport.launchCommands.count
        XCTAssertEqual(listsAfterRelaunch, 1)
        XCTAssertEqual(launchesAfterRelaunch, 2)
        XCTAssertNil(model.errorMessage)
        await model.disconnect()
    }

    func testStartNavigationOpeningBandApplicationRelaunchesWhenAlreadyReadyWithoutBlocking() async throws {
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let (model, transport) = try makeLaunchableModel(
            installed: [band9Identity],
            location: location,
            navigationConfigured: true,
            sender: MeasurementProbeSender()
        )
        defer {
            model.stopNavigation()
            Task { await model.disconnect() }
        }
        model.destinationLatitudeInput = "10.772500"
        model.destinationLongitudeInput = "106.698000"

        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        // Even when the Band ignores a second 20/4 (app already open) and sends no new 20/6,
        // starting navigation sends 20/4 to wake a closed app and proceeds immediately.
        let startedAt = ContinuousClock.now
        await model.startNavigationOpeningBandApplication()
        let elapsed = startedAt.duration(to: ContinuousClock.now)

        XCTAssertLessThan(elapsed, .seconds(2))
        XCTAssertTrue(model.isNavigationRunning)
        XCTAssertFalse(model.isStartingNavigation)
        let launches = await transport.launchCommands.count
        XCTAssertEqual(launches, 2)
        model.stopNavigation()
        await model.disconnect()
    }

    func testStartNavigationOpeningBandApplicationStopsImmediatelyWhenNotInstalled() async throws {
        let (model, transport) = try makeLaunchableModel(installed: [], navigationConfigured: true)
        defer { Task { await model.disconnect() } }
        model.destinationLatitudeInput = "10.772500"
        model.destinationLongitudeInput = "106.698000"

        await model.connect(to: candidate)
        XCTAssertEqual(model.sessionState, .waitingForRpk)
        XCTAssertEqual(model.rpkState, .waiting)
        XCTAssertTrue(model.errorMessage?.contains("Chưa thấy BlueBandMap trên vòng") == true)

        let startedAt = ContinuousClock.now
        await model.startNavigationOpeningBandApplication()
        let elapsed = startedAt.duration(to: ContinuousClock.now)

        XCTAssertLessThan(elapsed, .seconds(2), "must not sleep for 8 s when 20/0 proved the RPK is absent")
        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertFalse(model.isStartingNavigation)
        let launches = await transport.launchCommands.count
        XCTAssertEqual(launches, 0)
        await model.disconnect()
    }

    func testStartNavigationOpeningBandApplicationRefusesToLaunchWhenTrustRejected() async throws {
        let (model, transport) = try makeLaunchableModel(installed: [band9Identity], navigationConfigured: true)
        defer { Task { await model.disconnect() } }
        model.destinationLatitudeInput = "10.772500"
        model.destinationLongitudeInput = "106.698000"

        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        let launchesBefore = await transport.launchCommands.count

        model.consume(.trustRejected)
        await model.startNavigationOpeningBandApplication()

        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertFalse(model.isStartingNavigation)
        let launchesAfter = await transport.launchCommands.count
        XCTAssertEqual(launchesAfter, launchesBefore)
        XCTAssertTrue(model.errorMessage?.contains("Fingerprint RPK") == true)
        await model.disconnect()
    }

    // MARK: - Band 9 fork: Android visit before opening the Band app (ADR 0025)

    func testActivationVisitsAsAndroidOnceThenOpensTheAppAsAnIPhoneAgain() async throws {
        let link = LaunchBandScript(installed: [band9Identity])
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        await model.activateBandApplication()

        let identities = await link.identities
        let launches = await link.launchCount
        XCTAssertEqual(identities, [.iOS, .android, .iOS])
        XCTAssertEqual(launches, 2, "one launch on connect, one after the visit, none as Android")
        XCTAssertEqual(model.rpkState, .ready)
        XCTAssertEqual(model.sessionState, .applicationReady)
        XCTAssertNil(model.bandActivationStatus)
        XCTAssertNil(model.errorMessage)
        await model.disconnect()
    }

    func testActivationReturnsAsAnIPhoneEvenWhenTheBandRefusesTheAndroidSignIn() async throws {
        let link = LaunchBandScript(installed: [band9Identity], refusedSignIns: [2], appAnswers: false)
        let model = try makeActivationModel(link, answerLimit: .milliseconds(300))
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)

        await model.activateBandApplication()

        let identities = await link.identities
        XCTAssertEqual(identities, [.iOS, .android, .iOS])
        XCTAssertNotEqual(model.sessionState, .idle)
        XCTAssertTrue(model.errorMessage?.contains("Android") == true, model.errorMessage ?? "nil")
        XCTAssertTrue(model.errorMessage?.contains("Debug log") == true, model.errorMessage ?? "nil")

        model.consume(.connected)
        XCTAssertNil(model.errorMessage, "the app answered after all")
        await model.disconnect()
    }

    func testActivationShowsNoErrorWhenTheAppAnswersAlthoughTheAndroidSignInWasRefused() async throws {
        let link = LaunchBandScript(installed: [band9Identity], refusedSignIns: [2])
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        await model.activateBandApplication()

        XCTAssertEqual(model.rpkState, .ready)
        XCTAssertNil(model.errorMessage)
        await model.disconnect()
    }

    func testActivationTriesTheReturnAsAnIPhoneASecondTime() async throws {
        let link = LaunchBandScript(installed: [band9Identity], refusedSignIns: [3])
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        await model.activateBandApplication()

        let identities = await link.identities
        XCTAssertEqual(identities, [.iOS, .android, .iOS, .iOS])
        XCTAssertEqual(model.rpkState, .ready)
        XCTAssertNil(model.errorMessage)
        await model.disconnect()
    }

    func testActivationLeavesTheOwnerAbleToConnectAgainWhenTheReturnFailsTwice() async throws {
        let link = LaunchBandScript(installed: [band9Identity], refusedSignIns: [3, 4])
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        await model.activateBandApplication()

        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertEqual(model.rpkState, .locked)
        XCTAssertNil(model.bandActivationStatus)
        XCTAssertTrue(model.errorMessage?.contains("Kết nối") == true, model.errorMessage ?? "nil")

        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        let identities = await link.identities
        XCTAssertEqual(identities, [.iOS, .android, .iOS, .iOS, .iOS])
        await model.disconnect()
    }

    func testActivationExplainsWhatToDoWhenTheAppStaysSilent() async throws {
        let link = LaunchBandScript(installed: [band9Identity], appAnswers: false)
        let model = try makeActivationModel(link, answerLimit: .milliseconds(300))
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)

        await model.activateBandApplication()

        XCTAssertEqual(model.sessionState, .waitingForRpk)
        XCTAssertTrue(model.errorMessage?.contains("Debug log") == true, model.errorMessage ?? "nil")

        model.consume(.connected)
        XCTAssertNil(model.errorMessage, "the app answered after all")
        await model.disconnect()
    }

    func testActivationSaysThatTheLinkWasLostWhenTheBandHangsUpAfterTheLaunch() async throws {
        let link = LaunchBandScript(installed: [band9Identity], appAnswers: false, hangsUpAfter: ("20/4", 2))
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        let started = ContinuousClock.now

        await model.activateBandApplication()

        XCTAssertLessThan(ContinuousClock.now - started, .seconds(3), "nothing can answer on a lost link")
        XCTAssertEqual(model.rpkState, .locked)
        XCTAssertTrue(model.errorMessage?.contains("Mất kết nối") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    /// The link can end before the phone listens for it, so nothing reports that to the screen.
    func testActivationSaysThatTheLinkWasLostWhenTheBandHangsUpBeforeTheLaunch() async throws {
        let link = LaunchBandScript(installed: [band9Identity], hangsUpAfter: ("2/1", 3))
        let model = try makeActivationModel(link, settle: .milliseconds(100))
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)

        await model.activateBandApplication()

        let launches = await link.launchCount
        XCTAssertEqual(launches, 1, "only the launch on connect")
        XCTAssertTrue(model.errorMessage?.contains("Mất kết nối") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    func testOpeningTheAppSaysThatTheLinkWasLostWhileTheListWasAwaited() async throws {
        let link = LaunchBandScript(installed: [band9Identity], listAnswer: .nothing, hangsUpAfter: ("20/0", 1))
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }

        await model.connect(to: candidate)
        XCTAssertTrue(model.errorMessage?.contains("Mất kết nối") == true, model.errorMessage ?? "nil")

        await model.openBandApplication()
        XCTAssertTrue(model.errorMessage?.contains("Mất kết nối") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    func testStartingNavigationSaysThatTheLinkWasLostWhileTheAppWasAwaited() async throws {
        let link = LaunchBandScript(installed: [band9Identity], appAnswers: false, hangsUpAfter: ("20/4", 2))
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)

        await model.startNavigationOpeningBandApplication()

        XCTAssertFalse(model.isNavigationRunning)
        XCTAssertTrue(model.errorMessage?.contains("Mất kết nối") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    /// The goodbye to a Band that is just out of range takes a while, and the launch can end before it.
    func testDisconnectingWhileNavigationOpensTheAppDoesNotStartNavigation() async throws {
        for failure in [nil, BandBLEError.closed] {
            let link = LaunchBandScript(installed: [band9Identity], held: ["20/4#2", "20/7#2"])
            let model = try makeActivationModel(link, navigationConfigured: true)
            defer { model.stopNavigation() }
            await model.connect(to: candidate)
            await waitUntil { model.rpkState == .ready }
            let starting = Task { await model.startNavigationOpeningBandApplication() }
            await waitUntil { await link.isHolding("20/4#2") }
            let disconnecting = Task { await model.disconnect() }
            await waitUntil { await link.isHolding("20/7#2") }
            XCTAssertEqual(model.rpkState, .locked, "the screen must not offer to start navigation meanwhile")

            await link.release("20/4#2", failure: failure)
            await starting.value

            XCTAssertFalse(model.isNavigationRunning, "launch write: \(failure.map { "\($0)" } ?? "confirmed")")
            XCTAssertNil(model.errorMessage)
            await link.release("20/7#2")
            await disconnecting.value
            XCTAssertEqual(model.sessionState, .idle)
        }
    }

    func testNavigationStartsWhenTheAppAnswersWhileTheListIsAwaited() async throws {
        let link = LaunchBandScript(installed: [band9Identity], listAnswer: .refusal, held: ["20/0#2"])
        let model = try makeActivationModel(link, navigationConfigured: true)
        defer { model.stopNavigation() }
        await model.connect(to: candidate)
        XCTAssertTrue(model.errorMessage?.contains("danh sách app") == true, model.errorMessage ?? "nil")
        let starting = Task { await model.startNavigationOpeningBandApplication() }
        await waitUntil { await link.isHolding("20/0#2") }

        model.consume(.connected)
        await link.release("20/0#2")
        await starting.value

        XCTAssertTrue(model.isNavigationRunning)
        XCTAssertNil(model.errorMessage)
        model.stopNavigation()
        await model.disconnect()
    }

    func testARefusalWhileTheListIsAwaitedStaysOnScreen() async throws {
        let link = LaunchBandScript(installed: [band9Identity], listAnswer: .refusal, held: ["20/0#1"])
        let model = try makeActivationModel(link)
        let connecting = Task { await model.connect(to: candidate) }
        await waitUntil { await link.isHolding("20/0#1") }

        model.consume(.trustRejected)
        await link.release("20/0#1")
        await connecting.value

        XCTAssertTrue(model.errorMessage?.contains("Fingerprint RPK") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    /// The connection attempt then continues while the disconnect is waiting.
    func testDisconnectingAtTheEndOfTheDeviceProofLeavesTheScreenLocked() async throws {
        let link = LaunchBandScript(installed: [band9Identity], held: ["2/1#1"])
        let model = try makeActivationModel(link)
        let connecting = Task { await model.connect(to: candidate) }
        await waitUntil { await link.isHolding("2/1#1") }
        await link.release("2/1#1")
        keepMainActorBusy()

        await model.disconnect()
        await connecting.value

        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertEqual(model.rpkState, .locked)
    }

    private func keepMainActorBusy() {
        Thread.sleep(forTimeInterval: 0.05)
    }

    func testDisconnectingWhileTheListIsAwaitedLeavesNoMessage() async throws {
        let link = LaunchBandScript(installed: [band9Identity], listAnswer: .nothing)
        let model = try makeActivationModel(link)
        let connecting = Task { await model.connect(to: candidate) }
        await waitUntil { model.bandLog.contains { $0.stage == "tx 20/0" } }

        await model.disconnect()
        await connecting.value

        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertNil(model.errorMessage)
    }

    func testConnectingToAnAppThatIsAlreadyOpenNeedsNoList() async throws {
        let link = LaunchBandScript(installed: [band9Identity], listAnswer: .refusal, isOpenAtConnect: true)
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }

        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }

        XCTAssertNil(model.errorMessage)
        await model.disconnect()
    }

    func testConnectingExplainsABandThatStaysSilentAfterTheSignIn() async throws {
        let link = LaunchBandScript(installed: [band9Identity], silentSignIns: [1])
        let model = try makeActivationModel(link)

        await model.connect(to: candidate)

        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertTrue(model.errorMessage?.contains("thời gian chờ") == true, model.errorMessage ?? "nil")
    }

    func testDisconnectingDuringActivationStaysDisconnected() async throws {
        let link = LaunchBandScript(installed: [band9Identity])
        let model = try makeActivationModel(link, androidHold: .seconds(30))
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        let activation = Task { await model.activateBandApplication() }
        await waitUntil { await link.identities.count == 2 }

        await model.disconnect()
        await activation.value

        let identities = await link.identities
        XCTAssertEqual(identities, [.iOS, .android], "no sign-in may follow the owner's disconnect")
        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertEqual(model.rpkState, .locked)
        XCTAssertNil(model.bandActivationStatus)
        XCTAssertNil(model.errorMessage)
    }

    /// A Bluetooth write ends only with its answer or with the link, so the link has to go first.
    func testDisconnectingDuringActivationDoesNotWaitForAWriteTheBandNeverAnswers() async throws {
        let link = LaunchBandScript(installed: [band9Identity], stalledConnection: 3)
        let model = try makeActivationModel(link)
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        let activation = Task { await model.activateBandApplication() }
        await waitUntil { await link.stalledWrites > 0 }

        let disconnected = expectation(description: "disconnected")
        Task {
            await model.disconnect()
            disconnected.fulfill()
        }
        await fulfillment(of: [disconnected], timeout: 2)

        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertNil(model.errorMessage)
        activation.cancel()
    }

    /// BlueBandMap can still be open on the Band and answer before it is opened again.
    func testActivationKeepsTheReasonWhenTheAppAnsweredAndWasRefused() async throws {
        let link = LaunchBandScript(installed: [band9Identity], appAnswers: false)
        let model = try makeActivationModel(link, settle: .seconds(1))
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        let activation = Task { await model.activateBandApplication() }
        await waitUntil { await link.identities.count == 3 && model.sessionState == .waitingForRpk }

        model.consume(.trustRejected)
        await activation.value

        let launches = await link.launchCount
        XCTAssertEqual(launches, 1, "only the launch on connect; a refused app is not opened again")
        XCTAssertTrue(model.errorMessage?.contains("Fingerprint RPK") == true, model.errorMessage ?? "nil")
        await model.disconnect()
    }

    func testActivationSaysThatTheAppIsMissingEvenWhenTheVisitWasRefused() async throws {
        let link = LaunchBandScript(installed: [], refusedSignIns: [2])
        let model = try makeActivationModel(link)
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)

        await model.activateBandApplication()

        XCTAssertTrue(
            model.errorMessage?.contains("Chưa thấy BlueBandMap trên vòng") == true, model.errorMessage ?? "nil"
        )
        await model.disconnect()
    }

    func testActivationNeedsAnOpenConnection() async throws {
        let link = LaunchBandScript(installed: [band9Identity])
        let model = try makeActivationModel(link)

        await model.activateBandApplication()

        let identities = await link.identities
        XCTAssertTrue(identities.isEmpty)
        XCTAssertEqual(model.sessionState, .idle)
    }

    func testBandLogReachesTheExportAndSurvivesStartingNavigation() async throws {
        let (model, _) = try makeLaunchableModel(installed: [band9Identity])
        defer { Task { await model.disconnect() } }
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        await waitUntil { model.bandLog.contains { $0.stage == "tx 20/7" } }

        model.startNavigation() // No destination: rejected, but it resets the navigation log.

        let export = model.navigationDebugExport
        for line in ["signIn identity=iOS result=ok", "tx 20/0 appList", "rx 20/0 app package=dev.lordierclaw.bluebandmap.band",
                     "tx 20/4 launchApp", "uri=/pages/index", "rx 20/6 requestPhoneStatus", "tx 20/7 phoneStatus"] {
            XCTAssertTrue(export.contains(line), line)
        }
        XCTAssertFalse(export.contains("102030"), "the fingerprint must stay out of the export")
        await model.disconnect()
    }

    func makeActivationModel(
        _ script: LaunchBandScript,
        androidHold: Duration = .milliseconds(30),
        settle: Duration = .milliseconds(1),
        answerLimit: Duration = .seconds(5),
        navigationConfigured: Bool = false
    ) throws -> AppModel {
        let authKey = try AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init)))
        let phoneNonce = LaunchBandScript.phoneNonce
        let cipher = PickerCipher()
        let session = BandSession(
            central: LaunchBandCentral(),
            authenticator: BandAuthenticator(
                timeout: .seconds(1),
                nonceGenerator: { phoneNonce },
                device: LaunchBandScript.device,
                cipher: cipher
            ),
            cipher: cipher,
            trustedRPKStore: PickerTrustStore(),
            transportFactory: { _ in ScriptedBandTransport(script: script) }
        )
        let model = makeModel(
            central: PickerCentral(),
            authMode: .valid(authKey),
            location: navigationConfigured ? ForegroundLocationClient(
                manager: TestLocationManager(), makeBackgroundActivity: { nil }, servicesEnabled: { true }
            ) : nil,
            navigationConfigured: navigationConfigured,
            defaults: try XCTUnwrap(UserDefaults(suiteName: "band-activation-" + UUID().uuidString)),
            sender: navigationConfigured ? MeasurementProbeSender() : nil,
            session: session,
            activation: BandActivationTiming(
                androidHold: androidHold, settle: settle,
                linkLimit: .seconds(2), answerLimit: answerLimit
            )
        )
        if navigationConfigured {
            model.destinationLatitudeInput = "10.772500"
            model.destinationLongitudeInput = "106.698000"
        }
        return model
    }

    var band9Identity: ThirdPartyAppIdentity {
        ThirdPartyAppIdentity(
            packageName: "dev.lordierclaw.bluebandmap.band",
            fingerprint: Data([0x10, 0x20, 0x30])
        )
    }

    private func makeLaunchableModel(
        installed: [ThirdPartyAppIdentity],
        location: ForegroundLocationClient? = nil,
        navigationConfigured: Bool = false,
        sender: (any RouteCardSessionSending)? = nil,
        routeTransport: (any MapHTTPTransport)? = nil,
        uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        heartbeat: Duration = .seconds(1)
    ) throws -> (AppModel, LaunchBandTransport) {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "band-launch-" + UUID().uuidString))
        let authKey = try AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init)))
        let phoneNonce = Data((0x20..<0x30).map(UInt8.init))
        let watchNonce = Data((0x30..<0x40).map(UInt8.init))
        let keys = try SessionCrypto.derive(authKey: authKey, phoneNonce: phoneNonce, watchNonce: watchNonce)
        let cipher = PickerCipher()
        let trustStore = PickerTrustStore()
        let central = LaunchBandCentral()
        let transport = LaunchBandTransport(
            keys: keys,
            phoneNonce: phoneNonce,
            watchNonce: watchNonce,
            installed: installed
        )
        let session = BandSession(
            central: central,
            authenticator: BandAuthenticator(
                timeout: .seconds(1),
                nonceGenerator: { phoneNonce },
                device: AuthDeviceDescriptor(apiLevel: 17, phoneName: "BlueBandMap iPhone", region: "VN"),
                cipher: cipher
            ),
            cipher: cipher,
            trustedRPKStore: trustStore,
            transportFactory: { _ in transport }
        )
        let model = makeModel(
            central: PickerCentral(),
            authMode: .valid(authKey),
            location: location,
            navigationConfigured: navigationConfigured,
            routeTransport: routeTransport,
            defaults: defaults,
            sender: sender,
            session: session,
            uptime: uptime,
            heartbeat: heartbeat
        )
        return (model, transport)
    }

    var candidate: BandCandidate {
        BandCandidate(
            id: UUID(uuidString: "70000000-0000-0000-0000-000000000000")!,
            name: "Xiaomi Smart Band 10",
            rssi: -42
        )
    }

    func makeModel(
        central: PickerCentral,
        authMode: PickerAuthKeyStore.Mode,
        location: ForegroundLocationClient? = nil,
        navigationConfigured: Bool = false,
        routeTransport: (any MapHTTPTransport)? = nil,
        placeTransport: (any MapHTTPTransport)? = nil,
        defaults: UserDefaults = .standard,
        sender: (any RouteCardSessionSending)? = nil,
        session customSession: BandSession? = nil,
        render: (@MainActor (VietmapSnapshotRequest) async throws -> VietmapSnapshotOutput)? = nil,
        cellRender: @escaping @Sendable (VietmapSnapshotRequest, VietmapSnapshotConfiguration, CorridorCell) async throws -> Data = { _, _, _ in Data() },
        replayFactory: @escaping @MainActor (Bool) -> NavigationReplay = { NavigationReplay(fullFlow: $0) },
        remembered: RememberedBand? = nil,
        activation: BandActivationTiming = BandActivationTiming(),
        uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        heartbeat: Duration = .seconds(1),
        freePauses: (stop: Duration, arrival: Duration) = (.seconds(5), .seconds(30)),
        routeFixLimit: Duration = .seconds(2),
        tileMapKey: String = "test-provider-key",
        // No address: a test must not ask the provider for a map.
        mapStyle: @escaping @MainActor (String) -> URL? = { _ in nil }
    ) -> AppModel {
        let cipher = PickerCipher()
        let trustStore = PickerTrustStore()
        let session = customSession ?? BandSession(
            central: central,
            authenticator: BandAuthenticator(cipher: cipher),
            cipher: cipher,
            trustedRPKStore: trustStore
        )
        let transport = URLSessionHTTPTransport()
        return AppModel(
            keyStore: PickerAuthKeyStore(mode: authMode),
            vietmapKeyStore: PickerVietmapKeyStore(configured: navigationConfigured, tileMapKey: tileMapKey),
            bandStore: PickerRememberedBandStore(band: remembered),
            trustedRPKStore: trustStore,
            central: central,
            session: session,
            routeClient: VietmapRouteClient(transport: routeTransport ?? transport),
            placeClient: placeTransport.map { VietmapPlaceClient(transport: $0) },
            snapshotRenderer: VietmapSnapshotRenderer(),
            locationClient: location ?? ForegroundLocationClient(),
            routeCardSession: sender,
            snapshotRender: render,
            cellRender: cellRender,
            defaults: defaults,
            scanDuration: .seconds(3_600),
            performanceTrace: PerformanceTraceRecorder(directory: FileManager.default.temporaryDirectory
                .appendingPathComponent("trace-tests-" + UUID().uuidString)),
            replayFactory: replayFactory,
            activation: activation,
            uptime: uptime,
            heartbeat: heartbeat,
            freePauses: freePauses,
            routeFixLimit: routeFixLimit,
            mapStyle: mapStyle
        )
    }

    // MARK: - Band display (ADR 0027)

    func testTheNewPageGuidesBeforeTheFirstMapIsThere() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 16)
        await waitUntil { await !ride.sender.updates.isEmpty }
        let updates = await ride.sender.updates
        let update = try XCTUnwrap(updates.last), hud = try XCTUnwrap(object(update["hud"]))
        XCTAssertEqual(update["status"], .string("navigating"))
        XCTAssertEqual(update["distanceM"], .number(111))
        XCTAssertEqual(hud["speed"], .number(58))
        XCTAssertEqual(hud["limit"], .number(50))
        XCTAssertEqual(hud["over"], .bool(true))
        XCTAssertEqual(hud["screen"], .string("on"))
        XCTAssertEqual(hud["size"], .number(80))
        XCTAssertEqual(object(hud["buzz"])?["pattern"], .string("ll"), "the turn is 111 m ahead")
        ride.move(0.0001, speed: 16)
        await waitUntil { await ride.sender.updates.count > updates.count }
        let next = await ride.sender.updates.last
        XCTAssertNil(object(next?["hud"])?["buzz"], "the Band has acknowledged the vibration")
    }

    func testTheTurnBehindAChangeOfTheRoadNameIsShownAndAnnounced() async throws {
        let ride = try makeRide(routeTransport: NameChangeRouteTransport())
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0.0004, speed: 5)
        await waitUntil { await !ride.sender.updates.isEmpty }
        await waitUntil { await ride.sender.count("render.prepare") == 1 }
        let update = await ride.sender.updates.first, prepare = await ride.sender.bodies("render.prepare").first
        for shown in [update, object(prepare?["preview"])] {
            XCTAssertEqual(shown?["maneuver"], .string("right"))
            XCTAssertEqual(shown?["distanceM"], .number(178), "67 m to the new name and 111 m from there")
            XCTAssertEqual(shown?["street"], .string("Đường C"))
        }
        XCTAssertEqual(object(object(update?["hud"])?["buzz"])?["pattern"], .string("ll"))
    }

    func testWaitingBeforeACornerKeepsItsTurnOnTheBand() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0.00095, speed: 5)
        await waitUntil { await ride.sender.updates.last?["maneuver"] == .string("right") }
        let count = await ride.sender.updates.count
        ride.move(0.00105, speed: 0)
        await waitUntil { await ride.sender.updates.count > count }
        let last = await ride.sender.updates.last
        XCTAssertEqual(last?["maneuver"], .string("right"), "the position drifts past the corner, the bike does not")
        ride.move(0.00098, 0.00012, speed: 5)
        await waitUntil { await ride.sender.updates.count > count + 1 }
        let heading = await ride.sender.updates.last
        XCTAssertEqual(heading?["maneuver"], .string("right"), "it still heads for the corner")
        ride.move(0.001, 0.0004, speed: 5, course: 90)
        await waitUntil { await ride.sender.updates.last?["maneuver"] == .string("arrive") }
    }

    func testAStandingBikeFarFromTheRoadDoesNotAskForRoutesAgainAndAgain() async throws {
        let routes = CountedRouteTransport()
        let ride = try makeRide(routeTransport: routes)
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        for _ in 0..<8 {
            ride.move(-0.0006, speed: 0)
            try await Task.sleep(for: .milliseconds(30))
        }
        let count = await routes.count
        XCTAssertEqual(count, 1, "a new route from the same place would begin at the same road")
        for _ in 0..<4 {
            ride.move(-0.0009, speed: 2)
            try await Task.sleep(for: .milliseconds(30))
        }
        await waitUntil { await routes.count == 2 }
    }

    func testAMapThatFailsWhileTheBikeStandsIsTriedAgain() async throws {
        var requests: [VietmapSnapshotRequest] = []
        let ride = try makeRide(render: { request in
            requests.append(request)
            if requests.count == 2 { throw VietmapStyleError.httpStatus(429) }
            return try Self.picture(of: request)
        })
        defer { ride.model.stopNavigation() }
        ride.model.bandDisplay.mapTheme = .dark
        await ride.start(page: "p-1")
        ride.move(0, speed: 0)
        await waitUntil { ride.model.routePreviewPNG != nil }
        ride.model.bandDisplay.mapTheme = .light
        await waitUntil({ requests.count == 2 }, timeout: .seconds(3))
        let deadline = ContinuousClock.now + .seconds(8)
        while requests.count < 3, ContinuousClock.now < deadline {
            ride.move(0, speed: 0)
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(requests.map(\.isLight), [false, true, true])
    }

    func testNoGuidanceFollowsTheEndWhenTheGPSFailsOnTheWay() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.updates.count == 1 }
        await ride.sender.hold("nav.update")
        ride.move(0.0001, speed: 5)
        await waitUntil { await ride.sender.updates.count == 2 }
        ride.move(0.0002, speed: 5)
        await waitUntil { ride.model.navigationDebugEntries.filter { $0.stage == "nav.update" }.count == 3 }
        ride.location.locationManager(ride.manager, didFailWithError: NSError(domain: kCLErrorDomain, code: 1))
        await waitUntil { !ride.model.isNavigationRunning }
        await waitUntil { await ride.sender.count("nav.stop") == 1 }
        await ride.sender.release()
        try await Task.sleep(for: .milliseconds(400))
        let updates = await ride.sender.updates.count
        XCTAssertEqual(updates, 2, "the Band would light up again and show the last turn for minutes")
    }

    func testAPageThatStartsWhileTheGPSIsStillSearchedSaysSo() async throws {
        let ride = try makeRide()
        defer { ride.model.stopNavigation() }
        func reasons() async -> Int { await ride.sender.bodies("nav.status").filter { $0["status"] == .string("locating") }.count }
        await ride.start(page: "p-1")
        await waitUntil { await reasons() == 1 }
        ride.introduce("p-1")
        try await Task.sleep(for: .milliseconds(40))
        let count = await reasons()
        XCTAssertEqual(count, 1, "the same page still shows it")
        ride.introduce("p-2")
        await waitUntil { await reasons() == 2 }
    }

    func testAStandingBikeKeepsReportingButGetsNoSecondMapOfThePlace() async throws {
        let ride = try makeRide()
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { ride.model.routePreviewPNG != nil }
        for _ in 0..<6 {
            ride.move(0, speed: 0)
            try await Task.sleep(for: .milliseconds(300))
        }
        await waitUntil { await self.object(ride.sender.updates.last?["hud"])?["speed"] == .number(0) }
        let maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 1)
        ride.move(0.0002, speed: 5)
        await waitUntil({ await ride.sender.count("render.prepare") == 2 }, timeout: .seconds(3))
    }

    func testAnOlderPageKeepsTheMessagesItKnows() async throws {
        let ride = try makeRide()
        defer { ride.model.stopNavigation() }
        await ride.start(page: nil)
        ride.move(0, speed: 16)
        await waitUntil { ride.model.routePreviewPNG != nil }
        ride.move(0.0001, speed: 16)
        await waitUntil { await !ride.sender.updates.isEmpty }
        let updates = await ride.sender.updates
        XCTAssertTrue(updates.allSatisfy { $0["hud"] == nil })
        ride.model.stopNavigation()
        try await Task.sleep(for: .milliseconds(50))
        let stops = await ride.sender.count("nav.stop")
        XCTAssertEqual(stops, 0)
    }

    func testAnUnknownPageIsAskedAndGetsGuidanceWithItsFirstAnswer() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        defer { ride.model.stopNavigation() }
        await ride.start(page: nil, introduces: false)
        await waitUntil { await ride.sender.bodies("nav.status").contains { $0["hello"] == .bool(true) } }
        ride.move(0, speed: 5)
        await waitUntil { ride.model.navigationDebugEntries.contains { $0.stage == "route.response" } }
        try await Task.sleep(for: .milliseconds(30))
        var updates = await ride.sender.updates
        XCTAssertTrue(updates.isEmpty)
        ride.introduce("p-1")
        await waitUntil { await !ride.sender.updates.isEmpty }
        updates = await ride.sender.updates
        XCTAssertNotNil(updates.last?["hud"], "without waiting for another fix")
    }

    func testStoppingTellsTheBandOnceAndADisconnectDoesNot() async throws {
        let ride = try makeRide()
        await ride.start(page: "p-1")
        ride.model.stopNavigation()
        ride.model.stopNavigation()
        await waitUntil { await ride.sender.count("nav.stop") == 1 }
        ride.model.startNavigation()
        await waitUntil { ride.manager.updating }
        ride.model.consume(.disconnected)
        try await Task.sleep(for: .milliseconds(50))
        let stops = await ride.sender.count("nav.stop")
        XCTAssertEqual(stops, 1)
        XCTAssertNil(ride.model.bandPage, "another Band may answer next time")
    }

    /// Guidance with the name of the old map would keep that map on the Band.
    func testTheNextRideDoesNotUseTheMapOfOneThatArrivedOrFailed() async throws {
        for arrives in [true, false] {
            var maps = 0
            let ride = try makeRide(render: { request in
                maps += 1
                if maps > 1 { try await Task.sleep(for: .seconds(60)) }
                return try Self.picture(of: request)
            })
            await ride.start(page: "p-1")
            ride.move(0, speed: 5)
            await waitUntil { ride.model.routePreviewPNG != nil }
            ride.move(0.0001, speed: 5)
            await waitUntil { await ride.sender.updates.last?["scene"]?.isMapScene == true }
            if arrives { ride.move(0.002, 0.001, speed: 5) }
            else { ride.location.locationManager(ride.manager, didFailWithError: NSError(domain: kCLErrorDomain, code: 1)) }
            await waitUntil { !ride.model.isNavigationRunning }
            if !arrives { await waitUntil { await ride.sender.count("nav.stop") == 1 } }
            let stops = await ride.sender.count("nav.stop")
            XCTAssertEqual(stops, arrives ? 0 : 1, "an arrival stays on the Band")
            await waitUntil { await ride.sender.updates.last?["status"] == .string(arrives ? "arrived" : "navigating") }

            let count = await ride.sender.updates.count
            ride.model.destinationLatitudeInput = "0.01"
            ride.model.startNavigation()
            await waitUntil { ride.manager.updating }
            ride.move(0.002, 0.001, speed: 5)
            await waitUntil { await ride.sender.updates.count > count }
            let scene = await ride.sender.updates[count]["scene"]
            XCTAssertEqual(scene?.isMapScene, false, arrives ? "after an arrival" : "after a failure")
            ride.model.stopNavigation()
        }
    }

    /// Nothing follows an arrival that could make up for a lost one.
    func testAnArrivalThatTheBandMissedIsSentAgain() async throws {
        for waits in [false, true] {
            let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
            await ride.start(page: "p-1")
            ride.move(0, speed: 5)
            await waitUntil { await ride.sender.updates.count == 1 }
            if waits {
                await ride.sender.hold("nav.update")
                ride.move(0.0001, speed: 5)
                await waitUntil { await ride.sender.updates.count == 2 }
            }
            await ride.sender.missUpdates(1)
            ride.move(0.002, 0.001, speed: 5)
            await waitUntil { !ride.model.isNavigationRunning }
            await ride.sender.release()
            await waitUntil { await ride.sender.updates.count == 3 }
            let last = await ride.sender.updates.last
            XCTAssertEqual(last?["status"], .string("arrived"), waits ? "it waited behind the lost one" : "it was the lost one")
        }
    }

    func testAnArrivalIsNotSentForeverWhenTheBandIsGone() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.updates.count == 1 }
        await ride.sender.missUpdates(100)
        ride.move(0.002, 0.001, speed: 5)
        await waitUntil { await ride.sender.updates.count == 4 }
        try await Task.sleep(for: .milliseconds(400))
        let count = await ride.sender.updates.count
        XCTAssertEqual(count, 4, "three attempts")
    }

    /// The stop may wait for its answer longer than the next ride for its first position.
    func testTheFirstWordOfARideDoesNotCoverGuidanceThatWasFaster() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        await waitUntil { await ride.sender.count("nav.status") == 1 }
        await ride.sender.hold("nav.stop")
        ride.model.stopNavigation()
        await waitUntil { await ride.sender.count("nav.stop") == 1 }
        ride.model.startNavigation()
        await waitUntil { ride.manager.updating }
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.updates.count == 1 }
        await ride.sender.release()
        try await Task.sleep(for: .milliseconds(100))
        let words = await ride.sender.count("nav.status")
        XCTAssertEqual(words, 1)
    }

    func testANavigationThatFailsAlsoLetsTheBandRest() async throws {
        let ride = try makeRide(routeTransport: FailingAutomaticRouteTransport())
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { !ride.model.isNavigationRunning }
        await waitUntil { await ride.sender.count("nav.stop") == 1 }
    }

    func testStoppingInTheMiddleOfAMapStillGivesTheNextNavigationItsMap() async throws {
        let ride = try makeRide(session: WindowedRouteCardSession(deferResults: true))
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.renderer.pendingResult != nil }
        ride.model.stopNavigation()
        await ride.sender.renderer.wakeForReset()
        ride.model.startNavigation()
        ride.move(0.0001, speed: 5)
        await waitUntil({ ride.model.routePreviewPNG != nil }, timeout: .seconds(4))
        let resets = await ride.sender.renderer.resetCount
        XCTAssertEqual(resets, 1)
    }

    func testAPageThatStartedAgainGetsAFreshMapAtOnce() async throws {
        let ride = try makeRide()
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.count("render.prepare") == 1 && ride.model.routePreviewPNG != nil }
        let firstScene = await ride.sender.updates.last?["scene"]
        ride.introduce("p-1")
        ride.introduce("p-1", hidden: true)
        ride.introduce("p-1")
        try await Task.sleep(for: .milliseconds(1_200))
        var maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 1, "the same page still has its map")
        ride.introduce("p-2")
        await waitUntil({ await ride.sender.count("render.prepare") == 2 }, timeout: .seconds(3))
        await waitUntil { ride.model.navigationDebugEntries.filter { $0.stage == "band.displayed" }.count == 2 }
        await waitUntil { await ride.sender.updates.last?["scene"] != firstScene }
        maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 2)
    }

    func testAPageThatStartedAgainDuringATransferDoesNotWaitForTheLostAnswer() async throws {
        let ride = try makeRide(session: WindowedRouteCardSession(deferResults: true))
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.renderer.pendingResult != nil }
        await ride.sender.renderer.wakeForReset()
        ride.introduce("p-2")
        await waitUntil({ ride.model.routePreviewPNG != nil }, timeout: .seconds(3))
        let resets = await ride.sender.renderer.resetCount
        XCTAssertEqual(resets, 0, "a new page has nothing to reset")
    }

    func testAnOlderPageThatStartsAgainAlsoGetsAFreshMap() async throws {
        var now = 1_000.0
        let ride = try makeRide(uptime: { now })
        defer { ride.model.stopNavigation() }
        await ride.start(page: nil)
        ride.move(0, speed: 5)
        await waitUntil { ride.model.routePreviewPNG != nil }
        now += 10
        ride.model.consume(.connected)
        try await Task.sleep(for: .milliseconds(1_200))
        var maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 1, "a page may ask for its status more than once")
        now += 60
        ride.model.consume(.connected)
        await waitUntil({ await ride.sender.count("render.prepare") == 2 }, timeout: .seconds(3))
        maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 2)
    }

    func testTheTextViewSendsNoMapAndTheMapReturnsWithTheSetting() async throws {
        let ride = try makeRide()
        defer { ride.model.stopNavigation() }
        ride.model.bandDisplay.view = .text
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await !ride.sender.updates.isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        var maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 0)
        let view = await object(ride.sender.updates.last?["hud"])?["view"]
        XCTAssertEqual(view, .string("text"))
        ride.model.bandDisplay.view = .map
        await waitUntil({ await ride.sender.count("render.prepare") == 1 }, timeout: .seconds(3))
        maps = await ride.sender.count("render.prepare")
        XCTAssertEqual(maps, 1)
    }

    func testTheMapColoursFollowTheSettingButNotOnAnOlderPage() async throws {
        for (page, expected) in [("p-1", true), (nil, false)] as [(String?, Bool)] {
            var requests: [VietmapSnapshotRequest] = []
            let ride = try makeRide(render: { requests.append($0); throw VietmapStyleError.httpStatus(429) })
            ride.model.bandDisplay.mapTheme = .light
            await ride.start(page: page)
            ride.move(0, speed: 5)
            await waitUntil { !requests.isEmpty }
            XCTAssertEqual(requests.first?.isLight, expected)
            ride.model.stopNavigation()
        }
    }

    func testSettingsAreSavedAndReachTheBandAtOnce() async throws {
        let suite = "band-display-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let ride = try makeRide(defaults: defaults)
        defer { ride.model.stopNavigation() }
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await !ride.sender.updates.isEmpty }
        ride.model.bandDisplay.speedLimit = 60
        await waitUntil { await self.object(ride.sender.updates.last?["hud"])?["limit"] == .number(60) }
        let next = makeModel(central: PickerCentral(), authMode: .missing, defaults: defaults)
        XCTAssertEqual(next.bandDisplay.speedLimit, 60)
        XCTAssertEqual(next.bandDisplay, ride.model.bandDisplay)
    }

    func testGuidanceIsRepeatedWhileTheGPSIsSilent() async throws {
        var now = 1_000.0
        let ride = try makeRide(uptime: { now }, heartbeat: .milliseconds(10))
        defer { ride.model.stopNavigation() }
        ride.model.bandDisplay.view = .text
        await ride.start(page: "p-1")
        ride.move(0, speed: 16)
        await waitUntil { await !ride.sender.updates.isEmpty }
        try await Task.sleep(for: .milliseconds(60))
        let count = await ride.sender.updates.count
        XCTAssertEqual(count, 1)
        now += 6
        await waitUntil { await ride.sender.updates.count == 2 }
        let hud = await object(ride.sender.updates.last?["hud"])
        XCTAssertEqual(hud?["speed"], .number(-1), "the last speed is too old to be shown")
        XCTAssertNil(hud?["over"])
        now += 6
        await waitUntil { await ride.sender.updates.last?["status"] == .string("gpsLow") }
    }

    func testTheBandAppIsOpenedAgainWhenTheBandLeftItButNotAgainstTheRider() async throws {
        var now = 1_000.0
        let manager = TestLocationManager(), sender = RideSender()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let (model, transport) = try makeLaunchableModel(installed: [band9Identity], location: location,
            navigationConfigured: true, sender: sender, routeTransport: ReplayRouteTransport(),
            uptime: { now }, heartbeat: .milliseconds(10))
        defer { model.stopNavigation(); Task { await model.disconnect() } }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        func hello(_ hidden: Bool) { model.consume(.received(RideSender.hello("p-1", hidden: hidden))) }
        hello(false)
        model.startNavigation()
        await waitUntil { manager.updating }
        hello(true)
        now += 7
        try await Task.sleep(for: .milliseconds(60))
        var launches = await transport.launchCommands.count
        XCTAssertEqual(launches, 1, "the rider may only be reading a message")
        now += 2
        await waitUntil { await transport.launchCommands.count == 2 }
        XCTAssertNil(model.errorMessage)
        now += 2
        hello(false)
        now += 20
        hello(true)
        now += 100
        try await Task.sleep(for: .milliseconds(60))
        launches = await transport.launchCommands.count
        XCTAssertEqual(launches, 2, "leaving again right away is the rider's wish")
        await model.disconnect()
    }

    func testAPageThatWasLeftBeforeTheStartIsOpenedAsWell() async throws {
        var now = 1_000.0
        let manager = TestLocationManager()
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let (model, transport) = try makeLaunchableModel(installed: [band9Identity], location: location,
            navigationConfigured: true, sender: RideSender(), uptime: { now }, heartbeat: .milliseconds(10))
        defer { model.stopNavigation(); Task { await model.disconnect() } }
        model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        model.consume(.received(RideSender.hello("p-1", hidden: true)))
        model.startNavigation()
        await waitUntil { manager.updating }
        now += 9
        await waitUntil { await transport.launchCommands.count == 2 }
        await model.disconnect()
    }

    func testTheBandAppStaysClosedWhenTheOwnerWantsItSo() async throws {
        for change in [\BandDisplaySettings.reopensApplication, \.keepsScreenOn] as [WritableKeyPath<BandDisplaySettings, Bool>] {
            var now = 1_000.0
            let manager = TestLocationManager()
            let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
            let (model, transport) = try makeLaunchableModel(installed: [band9Identity], location: location,
                navigationConfigured: true, sender: RideSender(), uptime: { now }, heartbeat: .milliseconds(10))
            model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
            model.bandDisplay[keyPath: change] = false
            await model.connect(to: candidate)
            await waitUntil { model.rpkState == .ready }
            model.startNavigation()
            model.consume(.received(RideSender.hello("p-1", hidden: true)))
            now += 100
            try await Task.sleep(for: .milliseconds(60))
            let launches = await transport.launchCommands.count
            XCTAssertEqual(launches, 1)
            model.stopNavigation()
            await model.disconnect()
        }
    }

    func testTheOwnerCanTryTheVibrationWithoutNavigation() async throws {
        let ride = try makeRide()
        await ride.model.testBandVibration()
        XCTAssertEqual(ride.model.vibrationTestMessage, "Hãy kết nối với vòng trước.")
        ride.model.consume(.connected)
        await ride.model.testBandVibration(.turn)
        var tests = await ride.sender.bodies("nav.status")
        XCTAssertEqual(tests.count, 1, "the page may be new and only silent so far")
        XCTAssertEqual(tests.last?["hello"], .bool(true))
        XCTAssertEqual(object(tests.last?["buzz"])?["pattern"], .string("ll"))
        XCTAssertEqual(ride.model.vibrationTestMessage?.contains("Nếu vòng không rung"), true)
        ride.introduce(nil)
        await ride.model.testBandVibration()
        tests = await ride.sender.bodies("nav.status")
        XCTAssertEqual(tests.count, 1, "an older page cannot vibrate")
        XCTAssertEqual(ride.model.vibrationTestMessage?.contains("bản cũ"), true)
        ride.introduce("p-1")
        await ride.model.testBandVibration()
        tests = await ride.sender.bodies("nav.status")
        XCTAssertEqual(object(tests.last?["buzz"])?["pattern"], .string("lll"))
        XCTAssertNil(tests.last?["hello"])
        XCTAssertEqual(ride.model.vibrationTestMessage, "Đã gửi, vòng phải rung ba nhịp.")
    }

    // MARK: - Moving map, longer log (build 51)

    /// The page only acknowledged the first opening on the owner's Band, and the ride kept a still picture to its end.
    func testTheMovingMapIsAskedForAgainLaterInTheRide() async throws {
        for (page, openings) in [("p-1", 2), (nil, 1)] as [(String?, Int)] {
            var now = 1_000.0
            let ride = try makeRide(session: WindowedRouteCardSession(streaming: true), uptime: { now })
            await ride.sender.refuse("map.stream.open")
            await ride.start(page: page)
            ride.move(0, speed: 5)
            await waitUntil { ride.model.navigationDebugEntries.contains { $0.stage == "map.stream.fallback" } }
            await ride.sender.refuse(nil)
            now += 5
            ride.move(0.0002, speed: 5)
            await waitUntil({ await ride.sender.count("render.prepare") == 2 }, timeout: .seconds(3))
            try await Task.sleep(for: .milliseconds(100))
            var opened = await ride.sender.count("map.stream.open")
            XCTAssertEqual(opened, 1, "not again at once")
            now += 20
            ride.move(0.0004, speed: 5)
            await waitUntil({ await ride.sender.count("render.prepare") == 3 }, timeout: .seconds(3))
            try await Task.sleep(for: .milliseconds(100))
            opened = await ride.sender.count("map.stream.open")
            XCTAssertEqual(opened, openings, "an older page may not know the moving map at all")
            XCTAssertEqual(ride.model.navigationDebugEntries.contains { $0.stage == "map.stream.open" }, openings == 2)
            ride.model.stopNavigation()
        }
    }

    func testTheExportKeepsTheRideBeforeThisOneAndSaysWhen() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.updates.count == 1 }
        ride.model.stopNavigation()
        ride.model.startNavigation()
        defer { ride.model.stopNavigation() }
        let parts = ride.model.navigationDebugExport.components(separatedBy: "previousRide:")
        XCTAssertEqual(parts.count, 2)
        XCTAssertTrue(parts.last?.contains("guidance") == true || parts.last?.contains("nav.update") == true)
        XCTAssertNotNil(parts.last?.range(of: #"\[\d\d:\d\d:\d\d\.\d{3} \d+ms\] #1 "#, options: .regularExpression))
    }

    func testAStandingBikeWithoutASpeedShowsZeroInsteadOfNothing() async throws {
        var now = 1_000.0
        let ride = try makeRide(uptime: { now })
        defer { ride.model.stopNavigation() }
        ride.model.bandDisplay.view = .text
        await ride.start(page: "p-1")
        ride.move(0, speed: -1, course: -1)
        await waitUntil { await self.object(ride.sender.updates.last?["hud"])?["speed"] == .number(-1) }
        now += 6
        ride.move(0.00001, speed: -1, course: -1)
        await waitUntil { await self.object(ride.sender.updates.last?["hud"])?["speed"] == .number(0) }
    }

    // MARK: - Choice of routes

    func testTheOwnerChoosesAmongRoutesAndRidesThePickedOneWithoutASecondRequest() async throws {
        let routes = ChoiceRouteTransport()
        let ride = try makeRide(routeTransport: routes)
        defer { ride.model.stopNavigation() }
        await ride.offer()
        let offer = try XCTUnwrap(ride.model.routeOffer)
        XCTAssertEqual(offer.routes.count, 3)
        XCTAssertEqual(offer.picked.distanceMeters, 268, "the shortest one is preselected")
        XCTAssertEqual(ride.model.feed.scene.active, offer.picked.points)
        XCTAssertEqual(ride.model.feed.scene.alternatives.count, 2)
        ride.model.pickRoute(1)
        XCTAssertEqual(ride.model.routeOffer?.picked.distanceMeters, 425)
        XCTAssertEqual(ride.model.feed.scene.active, offer.routes[1].points)
        await ride.start(page: "p-1", destination: nil)
        ride.move(0.0001, speed: 5, course: 300)
        await waitUntil { await !ride.sender.updates.isEmpty }
        XCTAssertEqual(ride.model.navigationRouteDistanceMeters, 425)
        XCTAssertNil(ride.model.routeOffer, "it is on the road now")
        let queries = await routes.queries
        XCTAssertEqual(queries.count, 1)
        XCTAssertEqual(queries.first?["alternative"], "true")
        XCTAssertEqual(queries.first?["vehicle"], "motorcycle")
        XCTAssertTrue(ride.model.navigationDebugEntries.contains { $0.stage == "route.offer" && $0.detail.contains("used") })
    }

    func testAnOfferFromAnotherPlaceIsAskedForAgainButThePickedRoadStays() async throws {
        let routes = ChoiceRouteTransport()
        let ride = try makeRide(routeTransport: routes)
        defer { ride.model.stopNavigation() }
        await ride.offer()
        ride.model.pickRoute(1)
        ride.move(0.0005, speed: 5)
        await ride.start(page: "p-1", destination: nil)
        await waitUntil { await !ride.sender.updates.isEmpty }
        let queries = await routes.queries
        XCTAssertEqual(queries.count, 2)
        XCTAssertEqual(queries.last?["alternative"], "true")
        XCTAssertEqual(ride.model.navigationRouteDistanceMeters, 425, "not the shortest one, which was not picked")
        XCTAssertTrue(ride.model.navigationDebugEntries.contains { $0.stage == "route.offer" && $0.detail.contains("refused=place") })
    }

    func testAMissedTurnLeadsBackToThePickedRoad() async throws {
        let routes = ChoiceRouteTransport()
        let ride = try makeRide(routeTransport: routes)
        defer { ride.model.stopNavigation() }
        await ride.offer()
        ride.model.pickRoute(1)
        await ride.start(page: "p-1", destination: nil)
        await waitUntil { ride.model.routeOffer == nil }
        for step in 0..<5 {
            ride.move(-0.0006 - Double(step) * 0.0001, speed: 5, course: 180)
            try await Task.sleep(for: .milliseconds(40))
        }
        await waitUntil { await routes.queries.count == 2 }
        await waitUntil { ride.model.navigationDebugEntries.filter { $0.stage == "route.response" }.count == 2 }
        let last = await routes.queries.last
        XCTAssertEqual(last?["alternative"], "true")
        XCTAssertEqual(ride.model.navigationRouteDistanceMeters, 425)
    }

    func testANewDestinationOrVehicleMakesTheOldOfferDisappear() async throws {
        let routes = ChoiceRouteTransport()
        let suite = "vehicle-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let ride = try makeRide(routeTransport: routes, defaults: defaults)
        XCTAssertEqual(ride.model.routeVehicle, .motorcycle)
        await ride.offer()
        ride.model.routeVehicle = .car
        XCTAssertNil(ride.model.routeOffer)
        await waitUntil { ride.model.routeOffer != nil }
        let queries = await routes.queries
        XCTAssertEqual(queries.map { $0["vehicle"] }, ["motorcycle", "car"], "the owner looks at the routes, so they are renewed")
        ride.model.destinationLatitudeInput = "0.003"
        ride.model.saveDestination()
        XCTAssertNil(ride.model.routeOffer)
        XCTAssertTrue(ride.model.feed.scene.active.isEmpty)
        let next = makeModel(central: PickerCentral(), authMode: .missing, defaults: defaults)
        XCTAssertEqual(next.routeVehicle, .car)
    }

    func testTheDestinationCanBeRemovedAndEnteredAsCoordinates() async throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "destination-" + UUID().uuidString))
        let ride = try makeRide(routeTransport: ChoiceRouteTransport(), defaults: defaults), model = ride.model
        defer { model.stopNavigation() }
        await ride.offer()
        model.clearDestination()
        XCTAssertNil(model.destinationLabel)
        XCTAssertNil(model.destinationTitle)
        XCTAssertNil(model.routeOffer)
        XCTAssertNil(model.feed.scene.destination)
        XCTAssertNil(defaults.string(forKey: "destinationLatitude"))

        XCTAssertFalse(model.setDestination(coordinates: "91, 106"))
        XCTAssertNil(model.destinationLabel, "a wrong text changes nothing")
        XCTAssertTrue(model.setDestination(coordinates: "0.002, 0.001"))
        XCTAssertEqual(model.destinationTitle?.name, "0.002000, 0.001000")
        XCTAssertEqual(model.destinationTitle?.address, "")
        XCTAssertEqual(defaults.string(forKey: "destinationLongitude"), "0.001000")

        await ride.start(page: nil, destination: nil)
        XCTAssertFalse(model.isTestRunning)
        model.clearDestination()
        XCTAssertFalse(model.setDestination(coordinates: "0.003, 0.001"))
        XCTAssertEqual(model.destinationTitle?.name, "0.002000, 0.001000", "the ride goes on to where it started for")
    }

    func testARideWithoutAChoiceAsksForOneRouteOfTheChosenVehicle() async throws {
        let routes = ChoiceRouteTransport()
        let ride = try makeRide(routeTransport: routes)
        defer { ride.model.stopNavigation() }
        ride.model.routeVehicle = .car
        await ride.start(page: "p-1")
        ride.move(0, speed: 5)
        await waitUntil { await !ride.sender.updates.isEmpty }
        let queries = await routes.queries
        XCTAssertEqual(queries.count, 1)
        XCTAssertEqual(queries.first?["vehicle"], "car")
        XCTAssertNil(queries.first?["alternative"])
    }

    func testTheOwnerReadsWhyThereAreNoRoutes() async throws {
        let ride = try makeRide(routeTransport: StatusRouteTransport(status: 401), routeFixLimit: .milliseconds(50))
        ride.model.destinationLatitudeInput = "0.002"; ride.model.destinationLongitudeInput = "0.001"
        ride.model.findRoutes()
        await waitUntil { !ride.model.isFindingRoutes }
        XCTAssertEqual(ride.model.routeMessage?.contains("GPS"), true)
        await ride.offer(expectsRoutes: false)
        XCTAssertEqual(ride.model.routeMessage?.contains("401"), true)
        let keyless = makeModel(central: PickerCentral(), authMode: .missing)
        keyless.destinationLatitudeInput = "0.002"; keyless.destinationLongitudeInput = "0.001"
        keyless.findRoutes()
        XCTAssertEqual(keyless.routeMessage?.contains("Cài đặt"), true)
        XCTAssertFalse(keyless.isFindingRoutes)
    }

    // MARK: - Position and guidance for the iPhone's own map

    func testTheOpenMapGetsThePositionWithoutABandAndWithoutARide() async throws {
        let ride = try makeRide()
        ride.move(0.001, speed: 5)
        XCTAssertNil(ride.model.feed.position)
        XCTAssertFalse(ride.manager.updating)
        ride.model.navigationScreenActive(true)
        await waitUntil { ride.manager.updating }
        ride.move(0.001, speed: 5)
        XCTAssertEqual(ride.model.feed.position?.coordinate.latitude, 0.001)
        XCTAssertFalse(ride.model.feed.isRiding)
        ride.model.applicationStateChanged("background")
        XCTAssertFalse(ride.manager.updating, "only a ride may use the GPS in the background")
        ride.model.applicationStateChanged("active")
        await waitUntil { ride.manager.updating }
        ride.model.navigationScreenActive(false)
        XCTAssertFalse(ride.manager.updating)
    }

    func testTheIPhoneShowsTheSameGuidanceAsTheBand() async throws {
        let ride = try makeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        await ride.start(page: "p-1")
        await ride.sender.hold("nav.update")
        ride.move(0.0005, speed: 10)
        await waitUntil { await ride.sender.updates.count == 1 }
        let feed = ride.model.feed
        XCTAssertTrue(feed.isRiding)
        XCTAssertEqual(feed.update?.maneuver, .right)
        XCTAssertEqual(feed.update?.street, "Đường B")
        XCTAssertEqual(feed.update?.hud?.speed, .kilometersPerHour(36))
        XCTAssertNil(feed.shown, "the Band has not answered yet")
        XCTAssertEqual(feed.scene.travelled.last?.latitude ?? 0, 0.0005, accuracy: 0.00001)
        XCTAssertEqual(feed.rest?.meters ?? 0, 213, accuracy: 3)
        await ride.sender.release()
        await waitUntil { feed.shown == feed.update }
        ride.model.stopNavigation()
        XCTAssertNil(feed.update)
        XCTAssertNil(feed.shown)
        XCTAssertFalse(feed.isRiding)
        XCTAssertTrue(feed.scene.active.isEmpty)
    }

    // MARK: - Map and speed without a route

    private func makeFreeRide(
        session: WindowedRouteCardSession = WindowedRouteCardSession(),
        uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        heartbeat: Duration = .seconds(1),
        render: (@MainActor (VietmapSnapshotRequest) async throws -> VietmapSnapshotOutput)? = nil
    ) async throws -> Ride {
        let ride = try makeRide(session: session, uptime: uptime, heartbeat: heartbeat, freePauses: (.milliseconds(20), .milliseconds(20)), render: render)
        await ride.sender.setReceiver { [weak model = ride.model] envelope in model?.consume(.received(envelope)) }
        return ride
    }

    func testTheSpeedIsOnTheBandWithoutARoute() async throws {
        let ride = try await makeFreeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        ride.model.bandDisplay.showsWithoutRoute = true
        XCTAssertFalse(ride.model.isFreeDriving, "no Band yet")
        ride.model.consume(.connected)
        await waitUntil { await ride.sender.bodies("nav.status").contains { $0["hello"] == .bool(true) } }
        ride.introduce("p-1")
        await waitUntil { ride.manager.updating && ride.model.isFreeDriving }
        ride.move(0.0005, speed: 16)
        await waitUntil { await !ride.sender.updates.isEmpty }
        let update = await ride.sender.updates.last, hud = await object(ride.sender.updates.last?["hud"])
        XCTAssertEqual(hud?["free"], .bool(true))
        XCTAssertEqual(hud?["speed"], .number(58))
        XCTAssertEqual(hud?["over"], .bool(true))
        XCTAssertEqual(hud?["view"], .string("text"), "until the Band has a map it would only say that it loads one")
        XCTAssertNil(hud?["trip"])
        XCTAssertEqual(update?["street"], .string("Không dẫn đường"))
        XCTAssertEqual(update?["destinationMode"], .string("hidden"))
        XCTAssertEqual(ride.model.navigationState, .idle)
        XCTAssertFalse(ride.model.isNavigationRunning)
        ride.model.bandDisplay.showsWithoutRoute = false
        await waitUntil { await ride.sender.count("nav.stop") == 1 }
        XCTAssertFalse(ride.model.isFreeDriving)
        XCTAssertFalse(ride.manager.updating)
        XCTAssertNil(ride.model.feed.update)
    }

    func testTheMapWithoutARouteShowsNoLineAndTurnsOnlyWithTheRider() async throws {
        var requests: [VietmapSnapshotRequest] = []
        let ride = try await makeFreeRide(render: { requests.append($0); return try Self.picture(of: $0) })
        ride.model.bandDisplay.showsWithoutRoute = true
        ride.model.consume(.connected)
        ride.introduce("p-1")
        await waitUntil { ride.manager.updating }
        ride.move(0.0005, 0.0002, speed: 10, course: 90)
        await waitUntil { await self.object(ride.sender.updates.last?["hud"])?["view"] == .string("map") }
        let request = try XCTUnwrap(requests.first)
        XCTAssertEqual(request.matchedPosition, GeoPoint(latitude: 0.0005, longitude: 0.0002))
        XCTAssertEqual(request.zoomOverride, 16)
        XCTAssertTrue(request.isLight)
        let overlay = request.overlayGeometry
        XCTAssertTrue(overlay.subdued.isEmpty && overlay.traveled.isEmpty && overlay.active.isEmpty && overlay.context.isEmpty)
        ride.move(0.0005, 0.0006, speed: 10, course: 90)
        await waitUntil({ requests.last?.headingDegrees == 90 && requests.count >= 2 }, timeout: .seconds(3))
        for _ in 0..<5 {
            ride.move(0.0005, 0.0006, speed: 0, course: -1)
            try await Task.sleep(for: .milliseconds(20))
        }
        ride.move(0.0005, 0.0008, speed: 0.5, course: -1)
        await waitUntil({ requests.last?.matchedPosition.longitude == 0.0008 }, timeout: .seconds(3))
        XCTAssertEqual(requests.last?.headingDegrees, 90, "a standing rider must not make the map turn")
        XCTAssertNotNil(ride.model.routePreviewPNG)
        ride.model.bandDisplay.showsWithoutRoute = false
    }

    func testTheMovingMapWorksWithoutARouteAndColoursNoLine() async throws {
        let session = WindowedRouteCardSession(streaming: true)
        let ride = try await makeFreeRide(session: session)
        ride.model.bandDisplay.showsWithoutRoute = true
        ride.model.consume(.connected)
        ride.introduce("p-1")
        await waitUntil { ride.manager.updating }
        ride.move(0, speed: 5)
        var cells = -1
        for _ in 0..<30 {
            try await Task.sleep(for: .milliseconds(100))
            let count = await ride.sender.count("map.cell.begin")
            if count > 0, count == cells { break }
            cells = count
        }
        XCTAssertGreaterThanOrEqual(cells, 10, "the visible part and what lies ahead")
        ride.move(0.00002, speed: 5)
        await waitUntil { await session.streamY > 0 }
        try await Task.sleep(for: .milliseconds(100))
        let after = await ride.sender.count("map.cell.begin"), pictures = await ride.sender.count("render.prepare")
        XCTAssertLessThanOrEqual(after, cells + 2, "two metres need at most the next row ahead")
        XCTAssertEqual(pictures, 1)
        ride.model.bandDisplay.showsWithoutRoute = false
    }

    func testARideTakesOverAndTheSpeedReturnsAfterIt() async throws {
        let ride = try await makeFreeRide(render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        ride.model.bandDisplay.showsWithoutRoute = true
        ride.model.consume(.connected)
        ride.introduce("p-1")
        await waitUntil { ride.manager.updating }
        ride.move(0, speed: 5)
        await waitUntil { await ride.sender.updates.count == 1 }
        await ride.start(page: "p-1", introduces: false)
        XCTAssertFalse(ride.model.isFreeDriving)
        var stops = await ride.sender.count("nav.stop")
        XCTAssertEqual(stops, 0, "the Band would go dark in between")
        ride.move(0.0001, speed: 5)
        await waitUntil { await ride.sender.updates.last?["street"] == .string("Đường B") }
        let free = await object(ride.sender.updates.last?["hud"])?["free"]
        XCTAssertNil(free)
        ride.model.stopNavigation()
        XCTAssertFalse(ride.model.isFreeDriving, "the Band first says that the ride is over")
        await waitUntil { ride.model.isFreeDriving && ride.manager.updating }
        stops = await ride.sender.count("nav.stop")
        XCTAssertEqual(stops, 1)
        let count = await ride.sender.updates.count
        ride.move(0.0002, speed: 5)
        await waitUntil { await ride.sender.updates.count > count }
        let last = await object(ride.sender.updates.last?["hud"])?["free"]
        XCTAssertEqual(last, .bool(true))
        ride.model.bandDisplay.showsWithoutRoute = false
    }

    func testTheSpeedWithoutARouteNeedsTheSwitchANewPageAndTheOpenApp() async throws {
        let ride = try await makeFreeRide()
        ride.model.consume(.connected)
        ride.introduce("p-1")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(ride.model.isFreeDriving, "off until the owner wants it")
        ride.introduce(nil)
        ride.model.bandDisplay.showsWithoutRoute = true
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(ride.model.isFreeDriving, "an older page cannot show it")
        ride.model.applicationStateChanged("background")
        ride.introduce("p-2")
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(ride.model.isFreeDriving, "iOS starts no GPS from the background")
        ride.model.applicationStateChanged("active")
        await waitUntil { ride.model.isFreeDriving && ride.manager.updating }
        ride.model.applicationStateChanged("background")
        XCTAssertTrue(ride.manager.updating, "but it goes on when the phone is locked")
        ride.model.consume(.disconnected)
        XCTAssertFalse(ride.model.isFreeDriving)
        XCTAssertFalse(ride.manager.updating)
    }

    func testTheBandMayGoDarkWhenNobodyRidesForLong() async throws {
        var now = 1_000.0
        let ride = try await makeFreeRide(uptime: { now }, render: { _ in try await Task.sleep(for: .seconds(60)); throw CancellationError() })
        ride.model.bandDisplay.showsWithoutRoute = true
        ride.model.consume(.connected)
        ride.introduce("p-1")
        await waitUntil { ride.manager.updating }
        func screen() async -> JSONValue? { await object(ride.sender.updates.last?["hud"])?["screen"] }
        ride.move(0, speed: 0)
        await waitUntil { await screen() == .string("on") }
        now += 601
        ride.move(0.00005, speed: 0)
        await waitUntil { await screen() == .string("auto") }
        ride.move(0.001, speed: 8)
        await waitUntil { await screen() == .string("on") }
        ride.model.bandDisplay.showsWithoutRoute = false
    }

    // MARK: - Connection

    func testTheBandOfLastTimeIsConnectedWithOneTapAndAnAbsentOneDoesNotBlockTheApp() async throws {
        let authKey = try AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init)))
        func make(_ central: SilentCentral, limit: Duration) -> AppModel {
            let session = BandSession(central: central, authenticator: BandAuthenticator(cipher: PickerCipher()),
                cipher: PickerCipher(), trustedRPKStore: PickerTrustStore())
            return makeModel(central: PickerCentral(), authMode: .valid(authKey), session: session,
                remembered: RememberedBand(id: candidate.id, name: "Band 9", lastConnectedAt: Date()),
                activation: BandActivationTiming(linkLimit: limit))
        }
        let absent = SilentCentral(), model = make(absent, limit: .milliseconds(50))
        await model.connectToRememberedBand()
        XCTAssertEqual(model.sessionState, .idle)
        XCTAssertEqual(model.errorMessage?.contains("không phản hồi"), true)
        let asked = await absent.asked
        XCTAssertEqual(asked, [candidate.id])
        model.dismissError()
        XCTAssertNil(model.errorMessage)

        let slow = SilentCentral(), other = make(slow, limit: .seconds(30))
        let connecting = Task { await other.connectToRememberedBand() }
        await waitUntil { await slow.asked.count == 1 }
        XCTAssertEqual(other.sessionState, .connecting)
        await other.disconnect()
        await connecting.value
        XCTAssertEqual(other.sessionState, .idle)
        XCTAssertNil(other.errorMessage, "the owner ended it")
        let withdrawn = await slow.withdrawn
        XCTAssertEqual(withdrawn, 1, "a request that stays open would refuse the next one")
    }

    func testALostLinkIsNamedAndConnectedAgainWithOneTap() async throws {
        let link = LaunchBandScript(installed: [band9Identity])
        let model = try makeActivationModel(link)
        await model.connect(to: candidate)
        await waitUntil { model.rpkState == .ready }
        XCTAssertFalse(model.isLinkLost)
        XCTAssertNotNil(model.proofReadAt)
        model.consume(.disconnected)
        XCTAssertTrue(model.isLinkLost)
        XCTAssertNotEqual(model.sessionState, .idle, "nothing else tells it apart from a live link")
        await model.reconnect()
        await waitUntil { model.rpkState == .ready }
        XCTAssertFalse(model.isLinkLost)
        let identities = await link.identities
        XCTAssertEqual(identities, [.iOS, .iOS])
        await model.disconnect()
        XCTAssertFalse(model.isLinkLost, "ended by the owner")
    }

    func testForgettingTheFingerprintClearsItsMessageButNotDuringARide() async throws {
        let ride = try makeRide()
        ride.model.consume(.trustRejected)
        XCTAssertEqual(ride.model.errorMessage?.contains("Fingerprint RPK"), true)
        await ride.model.resetTrustedRPK()
        XCTAssertNil(ride.model.errorMessage)
        await ride.start(page: "p-1")
        await ride.model.resetTrustedRPK()
        XCTAssertEqual(ride.model.rpkState, .ready, "the stop could no longer reach the Band")
        ride.model.stopNavigation()
    }

    func object(_ value: JSONValue?) -> [String: JSONValue]? {
        if case let .object(value)? = value { return value }
        return nil
    }

    struct Ride {
        let model: AppModel
        let manager: TestLocationManager
        let location: ForegroundLocationClient
        let sender: RideSender

        @MainActor func start(page: String?, introduces: Bool = true, destination: (String, String)? = ("0.002", "0.001")) async {
            await sender.setReceiver { [weak model] envelope in model?.consume(.received(envelope)) }
            if let destination { model.destinationLatitudeInput = destination.0; model.destinationLongitudeInput = destination.1 }
            model.consume(.connected)
            if introduces { introduce(page) }
            model.startNavigation()
            let deadline = ContinuousClock.now + .seconds(2)
            while !manager.updating, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
            XCTAssertTrue(manager.updating)
        }

        /// Opens the map, picks a destination and waits for the routes.
        @MainActor func offer(expectsRoutes: Bool = true) async {
            model.destinationLatitudeInput = "0.002"; model.destinationLongitudeInput = "0.001"
            model.saveDestination()
            model.navigationScreenActive(true)
            let deadline = ContinuousClock.now + .seconds(2)
            while !manager.updating, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
            move(0, speed: 0)
            model.findRoutes()
            while model.isFindingRoutes, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(5)) }
            XCTAssertEqual(model.routeOffer != nil, expectsRoutes)
        }

        @MainActor func introduce(_ page: String?, hidden: Bool = false) {
            model.consume(.received(RideSender.hello(page, hidden: hidden)))
        }

        @MainActor func move(_ latitude: Double, _ longitude: Double = 0, speed: Double, course: Double = 0) {
            location.locationManager(manager, didUpdateLocations: [CLLocation(coordinate: .init(latitude: latitude, longitude: longitude),
                altitude: 0, horizontalAccuracy: 5, verticalAccuracy: 5, course: course, speed: speed, timestamp: Date())])
        }
    }

    func makeRide(
        session: WindowedRouteCardSession = WindowedRouteCardSession(),
        routeTransport: any MapHTTPTransport = ReplayRouteTransport(),
        placeTransport: (any MapHTTPTransport)? = nil,
        defaults: UserDefaults? = nil,
        uptime: @escaping @MainActor () -> Double = { ProcessInfo.processInfo.systemUptime },
        heartbeat: Duration = .seconds(1),
        freePauses: (stop: Duration, arrival: Duration) = (.seconds(5), .seconds(30)),
        routeFixLimit: Duration = .seconds(2),
        remembered: RememberedBand? = nil,
        tileMapKey: String = "test-provider-key",
        mapStyle: @escaping @MainActor (String) -> URL? = { _ in nil },
        render: (@MainActor (VietmapSnapshotRequest) async throws -> VietmapSnapshotOutput)? = nil
    ) throws -> Ride {
        let manager = TestLocationManager(), sender = RideSender(renderer: session)
        let location = ForegroundLocationClient(manager: manager, makeBackgroundActivity: { nil }, servicesEnabled: { true })
        let ownDefaults = try defaults ?? XCTUnwrap(UserDefaults(suiteName: "ride-" + UUID().uuidString))
        let model = makeModel(central: PickerCentral(), authMode: .missing, location: location, navigationConfigured: true,
            routeTransport: routeTransport, placeTransport: placeTransport, defaults: ownDefaults, sender: sender, render: render ?? { try Self.picture(of: $0) },
            cellRender: { _, _, cell in Data((cell.key + " ").utf8) + Data(repeating: 7, count: 64) }, remembered: remembered,
            uptime: uptime, heartbeat: heartbeat, freePauses: freePauses, routeFixLimit: routeFixLimit,
            tileMapKey: tileMapKey, mapStyle: mapStyle)
        return Ride(model: model, manager: manager, location: location, sender: sender)
    }

    private static func picture(of request: VietmapSnapshotRequest) throws -> VietmapSnapshotOutput {
        let context = CGContext(data: nil, width: 384, height: 980, bitsPerComponent: 8,
            bytesPerRow: 384 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let configuration = try VietmapSnapshotConfiguration.make(request)
        return VietmapSnapshotOutput(image: context.makeImage()!, retainedFillLayers: 0, retainedLineLayers: 0,
            retainedSymbolLayers: 0, zoom: configuration.zoom, styleLoadMilliseconds: 0, snapshotMilliseconds: 0,
            cacheState: "fixture", configuration: configuration)
    }

    private func finishAndAwait(
        _ task: Task<Void, Never>,
        central: PickerCentral,
        scanIndex: Int
    ) async {
        await central.finishScan(at: scanIndex)
        await task.value
    }

    /// Trace export syncs a file on the simulator's host, which has taken longer than 10 s on a loaded
    /// CI runner. No test measures that; the limit only ends the wait for an export that never comes.
    private static let exportTimeout: Duration = .seconds(60)

    func waitUntil(
        _ condition: @escaping @MainActor () async -> Bool,
        timeout: Duration = .seconds(2),
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Condition was not met", file: file, line: line)
    }
}

private actor BlockedMeasurementProbeSender: RouteCardSessionSending {
    private(set) var count = 0
    private var pending: [CheckedContinuation<String, Never>] = []
    func sendAwaitingAcknowledgement(topic: String, body: [String: JSONValue]) async throws -> String {
        guard topic == "diagnostics.get" else { return "ack" }
        count += 1
        return await withCheckedContinuation { pending.append($0) }
    }
    func releaseFirstPair() {
        let pair = Array(pending.prefix(2)); pending.removeFirst(min(2, pending.count))
        for continuation in pair { continuation.resume(returning: "ack") }
    }
    func releaseAll() {
        let all = pending; pending.removeAll()
        for continuation in all { continuation.resume(returning: "ack") }
    }
}

private actor MeasurementProbeSender: RouteCardSessionSending {
    private(set) var requests: [[String: JSONValue]] = []
    private(set) var navigationUpdates: [[String: JSONValue]] = []
    private let renderer = WindowedRouteCardSession()
    private var holdNavigation = false
    private var rejectedNavigationStatus: String?
    private var navigationWaiter: CheckedContinuation<Void, Never>?
    func holdFirstNavigation() { holdNavigation = true }
    func rejectNavigation(status: String) { rejectedNavigationStatus = status }
    func releaseNavigation() { holdNavigation = false; navigationWaiter?.resume(); navigationWaiter = nil }
    func setReceiver(_ receiver: @escaping @MainActor @Sendable (ApplicationEnvelope) -> Void) async {
        await renderer.setReceiver(receiver)
    }
    func finalScene() async -> JSONValue? { await renderer.prepareValue("sceneId") }
    func sendAwaitingAcknowledgement(topic: String, body: [String: JSONValue]) async throws -> String {
        if topic == "diagnostics.get" { requests.append(body); return "probe-ack" }
        if topic == "nav.update" {
            navigationUpdates.append(body)
            if let rejectedNavigationStatus, body["status"] == .string(rejectedNavigationStatus) {
                throw URLError(.networkConnectionLost)
            }
            if holdNavigation { await withCheckedContinuation { navigationWaiter = $0 } }
            return "nav-ack"
        }
        return try await renderer.sendAwaitingAcknowledgement(topic: topic, body: body)
    }
}

private extension JSONValue {
    /// Maps are called "scene-…", a ride without one "nav-…".
    var isMapScene: Bool { if case let .string(name) = self { name.hasPrefix("scene-") } else { false } }
}

/// Records what the Band would get; pictures go to the scripted page.
actor RideSender: RouteCardSessionSending {
    let renderer: WindowedRouteCardSession
    private var messages: [(topic: String, body: [String: JSONValue])] = []
    var updates: [[String: JSONValue]] { bodies("nav.update") }

    init(renderer: WindowedRouteCardSession = WindowedRouteCardSession()) { self.renderer = renderer }
    func setReceiver(_ receiver: @escaping @MainActor @Sendable (ApplicationEnvelope) -> Void) async { await renderer.setReceiver(receiver) }
    func bodies(_ topic: String) -> [[String: JSONValue]] { messages.filter { $0.topic == topic }.map(\.body) }
    func count(_ topic: String) -> Int { bodies(topic).count }

    private var heldTopic: String?
    private var held: [CheckedContinuation<Void, Never>] = []
    private var failures = 0
    func hold(_ topic: String) { heldTopic = topic }
    func release() {
        heldTopic = nil
        for continuation in held { continuation.resume() }
        held = []
    }
    /// The Band does not answer the next guidance messages.
    func missUpdates(_ count: Int) { failures = count }
    private var refusedTopic: String?
    func refuse(_ topic: String?) { refusedTopic = topic }

    func sendAwaitingAcknowledgement(topic: String, body: [String: JSONValue]) async throws -> String {
        messages.append((topic, body))
        if topic == heldTopic { await withCheckedContinuation { held.append($0) } }
        if topic == "nav.update", failures > 0 { failures -= 1; throw URLError(.timedOut) }
        if topic == refusedTopic { throw URLError(.timedOut) }
        return try await renderer.sendAwaitingAcknowledgement(topic: topic, body: body)
    }

    nonisolated static func hello(_ page: String?, hidden: Bool = false) -> ApplicationEnvelope {
        var body: [String: JSONValue] = [:]
        if let page { body = ["hud": .number(1), "build": .number(47), "page": .string(page)] }
        if hidden { body["hidden"] = .bool(true) }
        return .message(id: "hello-" + UUID().uuidString.prefix(8), source: .band, topic: "system.hello", body: body)
    }
}

private actor AutomaticRenderGate {
    private var waiter: CheckedContinuation<Void, Never>?
    func pause() async { await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}

private actor CellRenderProbe {
    private(set) var count = 0
    private(set) var blockedCell: CorridorCell?
    private var paused = false
    private var waiter: CheckedContinuation<Void, Never>?
    func pause() { paused = true }
    func resume() { paused = false; waiter?.resume(); waiter = nil; blockedCell = nil }
    func render(_ cell: CorridorCell) async throws -> Data {
        count += 1
        if paused {
            blockedCell = cell
            await withCheckedContinuation { waiter = $0 }
        }
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
            bytesPerRow: 128 * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 128, height: 128))
        context.setFillColor(CGColor(red: 0, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 24, y: 16, width: 8, height: 48))
        return try SnapshotPNGEncoder.encode(XCTUnwrap(context.makeImage()), profiles: [.colors16Labels], blockSizes: [1]).data
    }
}

struct PickerAuthKeyStore: AuthKeyStoreProtocol, Sendable {
    enum Mode: Sendable { case missing, invalid, valid(AuthKey) }
    enum StoreError: Swift.Error { case invalidStoredValue }

    let mode: Mode

    func load() throws -> AuthKey? {
        switch mode {
        case .missing: return nil
        case .invalid: throw StoreError.invalidStoredValue
        case let .valid(key): return key
        }
    }

    func save(_ key: AuthKey) throws {}
    func delete() throws {}
}

private struct PickerVietmapKeyStore: VietmapKeyStoreProtocol, Sendable {
    var configured = false
    var tileMapKey = "test-provider-key"
    func load(_ kind: VietmapKeyKind) throws -> String? { configured ? (kind == .tileMap ? tileMapKey : "test-provider-key") : nil }
    func save(_ value: String, kind: VietmapKeyKind) throws {}
    func delete(_ kind: VietmapKeyKind) throws {}
}

private final class PickerRememberedBandStore: RememberedBandStoreProtocol, @unchecked Sendable {
    private let band: RememberedBand?
    init(band: RememberedBand? = nil) { self.band = band }
    func load() -> RememberedBand? { band }
    func save(_ band: RememberedBand) {}
    func forget() {}
}

private actor PickerTrustStore: TrustedRPKStore {
    func trustedRPKFingerprint() async throws -> Data? { nil }
    func saveTrustedRPKFingerprint(_ fingerprint: Data) async throws {}
    func resetTrustedRPKFingerprint() async throws {}
}

private struct PickerCipher: AESBlockCipher {
    func encrypt(block: Data, key: Data) throws -> Data { block }
}

actor PickerCentral: BandCentralProtocol {
    private var continuations: [AsyncThrowingStream<[BandCandidate], Swift.Error>.Continuation] = []
    private var stops = 0

    func scan() async -> AsyncThrowingStream<[BandCandidate], Swift.Error> {
        var continuation: AsyncThrowingStream<[BandCandidate], Swift.Error>.Continuation!
        let stream = AsyncThrowingStream<[BandCandidate], Swift.Error> { continuation = $0 }
        continuations.append(continuation)
        return stream
    }

    func stopScan() async { stops += 1 }

    func connect(id: UUID) async throws -> any BandLink {
        throw PickerCentralError.unexpectedConnect
    }

    func finishScan(at index: Int) {
        continuations[index].finish()
    }

    func scanCount() -> Int { continuations.count }
    func stopCount() -> Int { stops }
}

private enum PickerCentralError: Swift.Error {
    case unexpectedConnect
}

/// Hand-written Autocomplete v4 / Place v4 replies in the documented shape; not a provider capture.
private actor PlaceSearchTransport: MapHTTPTransport {
    private let status: Int
    private var paths: [String] = []

    init(status: Int = 200) { self.status = status }

    func count(path: String) -> Int { paths.filter { $0 == path }.count }

    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        paths.append(request.url.path)
        let body = status != 200 ? "Your request is limited"
            : request.url.path == "/api/place/v4"
            ? #"{"display":"Chợ Bến Thành,Phường Bến Thành","name":"Chợ Bến Thành","lat":10.7725,"lng":106.698}"#
            : #"[{"ref_id":"auto:AAA","name":"Chợ Bến Thành","address":"Phường Bến Thành","display":"Chợ Bến Thành,Phường Bến Thành"}]"#
        return MapHTTPResponse(statusCode: status, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }
}

private struct ReplayRouteTransport: MapHTTPTransport {
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(#"{"code":"OK","paths":[{"distance":270,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":111,"heading":0,"sign":0,"interval":[0,1],"street_name":"Đường A"},{"distance":157,"heading":45,"sign":2,"interval":[1,2],"street_name":"Đường B"},{"distance":0,"heading":0,"sign":4,"interval":[2,2],"street_name":""}]}]}"#.utf8))
    }
}

/// 111 m on A, straight on for 111 m where the road is called B, then right into C.
private struct NameChangeRouteTransport: MapHTTPTransport {
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(#"{"code":"OK","paths":[{"distance":379,"points_encoded":true,"points":"??gE?gE?gEgE","instructions":[{"distance":111,"heading":0,"sign":0,"interval":[0,1],"street_name":"Đường A"},{"distance":111,"heading":0,"sign":0,"interval":[1,2],"street_name":"Đường B"},{"distance":157,"heading":45,"sign":2,"interval":[2,3],"street_name":"Đường C"},{"distance":0,"heading":0,"sign":4,"interval":[3,3],"street_name":""}]}]}"#.utf8))
    }
}

private actor CountedRouteTransport: MapHTTPTransport {
    private(set) var count = 0
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        count += 1
        return try await ReplayRouteTransport().execute(request)
    }
}

/// Three roads from 0,0 to 0.002,0.001: the shortest over the first corner, one further west and one further east.
actor ChoiceRouteTransport: MapHTTPTransport {
    private(set) var queries: [[String: String]] = []
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        let items = URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        queries.append(Dictionary(items.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first }))
        func path(_ first: Int, _ second: Int, _ points: String, _ street: String) -> String {
            #"{"distance":\#(first + second),"points_encoded":true,"points":"\#(points)","instructions":[{"distance":\#(first),"heading":0,"sign":0,"interval":[0,1],"street_name":"Đường A"},{"distance":\#(second),"heading":45,"sign":2,"interval":[1,2],"street_name":"\#(street)"},{"distance":0,"heading":0,"sign":4,"interval":[2,2],"street_name":""}]}"#
        }
        let paths = [path(111, 157, "??gE?gEgE", "Đường B"), path(111, 314, "???fEoKoK", "Đường C"), path(222, 248, "???oKoKfE", "Đường D")]
        let offered = items.contains { $0.name == "alternative" } ? paths : Array(paths.prefix(1))
        return MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"],
            body: Data((#"{"code":"OK","paths":["# + offered.joined(separator: ",") + "]}").utf8))
    }
}

private struct StatusRouteTransport: MapHTTPTransport {
    let status: Int
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        MapHTTPResponse(statusCode: status, headers: ["Content-Type": "application/json"], body: Data())
    }
}

/// A Band out of reach: the request stays open until it is withdrawn.
private actor SilentCentral: BandCentralProtocol {
    private(set) var asked: [UUID] = []
    private(set) var withdrawn = 0
    func scan() async -> AsyncThrowingStream<[BandCandidate], Swift.Error> { AsyncThrowingStream { $0.finish() } }
    func stopScan() async {}
    func connect(id: UUID) async throws -> any BandLink {
        asked.append(id)
        do { try await Task.sleep(for: .seconds(60)) } catch { withdrawn += 1; throw error }
        throw URLError(.timedOut)
    }
}

private struct FailingAutomaticRouteTransport: MapHTTPTransport {
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        throw URLError(.notConnectedToInternet)
    }
}

private struct SuspendedAutomaticRouteTransport: MapHTTPTransport {
    let gate: AutomaticRenderGate
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        await gate.pause()
        return try await ReplayRouteTransport().execute(request)
    }
}

private struct ShortAutomaticRouteTransport: MapHTTPTransport {
    var longer = false
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        let short = #"{"code":"OK","paths":[{"distance":6,"points_encoded":true,"points":"aau`Aaa_jSI?","instructions":[{"distance":6,"heading":0,"sign":0,"interval":[0,1],"street_name":"Fixture"}]}]}"#
        let body = longer ? short.replacingOccurrences(of: "aau`Aaa_jSI?", with: "q~t`Aaa_jSyA?") : short
        return MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }
}

private actor ReplacementRouteTransport: MapHTTPTransport {
    private var calls = 0
    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        calls += 1
        let response = try await ReplayRouteTransport().execute(request)
        if calls == 1 { return response }
        let body = String(decoding: response.body, as: UTF8.self).replacingOccurrences(of: "Đường A", with: "Replacement")
        return MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: Data(body.utf8))
    }
}

private actor LaunchBandCentral: BandCentralProtocol {
    func scan() async -> AsyncThrowingStream<[BandCandidate], Swift.Error> { AsyncThrowingStream { $0.finish() } }
    func stopScan() async {}
    func connect(id: UUID) async throws -> any BandLink { LaunchBandLink() }
}

private final class LaunchBandLink: BandLink, @unchecked Sendable {
    let maximumWriteLength = 512
    func write(_ data: Data) async throws {}
    func notifications() async -> AsyncThrowingStream<Data, Swift.Error> { AsyncThrowingStream { $0.finish() } }
    func close() async {}
}

private actor LaunchBandTransport: BandTransportProtocol {
    private let keys: SessionKeys
    private let phoneNonce: Data
    private let watchNonce: Data
    private let installed: [ThirdPartyAppIdentity]
    private let stream: AsyncThrowingStream<BandTransportMessage, Swift.Error>
    private let continuation: AsyncThrowingStream<BandTransportMessage, Swift.Error>.Continuation
    private(set) var listRequestCount = 0
    private(set) var launchCommands: [BandCommand] = []

    init(
        keys: SessionKeys,
        phoneNonce: Data,
        watchNonce: Data,
        installed: [ThirdPartyAppIdentity]
    ) {
        self.keys = keys
        self.phoneNonce = phoneNonce
        self.watchNonce = watchNonce
        self.installed = installed
        var made: AsyncThrowingStream<BandTransportMessage, Swift.Error>.Continuation!
        stream = AsyncThrowingStream { made = $0 }
        continuation = made
    }

    func configure() async throws {}

    func send(channel: UInt8, opcode: UInt8, body: Data) async throws {
        guard channel == 1 else { return }
        let plaintext: Data
        switch opcode {
        case 1: plaintext = body
        case 2: plaintext = try SessionCrypto.cryptCTR(body, key: keys.encryptKey, cipher: PickerCipher())
        default: return
        }
        guard let command = try? BandCommand.decode(plaintext) else { return }
        switch (command.type, command.subtype) {
        case (1, 26):
            let hmac = SessionCrypto.hmacSHA256(message: watchNonce + phoneNonce, key: keys.decryptKey)
            let authBody = Data([0xFA, 0x01, 0x34, 0x0A, 0x10]) + watchNonce + Data([0x12, 0x20]) + hmac
            continuation.yield(BandTransportMessage(
                channel: 1, opcode: 1,
                body: BandCommand(type: 1, subtype: 26, bodyField: 3, body: authBody).encode()
            ))
        case (1, 27):
            continuation.yield(BandTransportMessage(channel: 1, opcode: 1, body: Data([0x08, 0x01, 0x10, 0x1B])))
        case (2, 2):
            continuation.yield(BandTransportMessage(channel: 1, opcode: 1, body: Data([
                0x08, 0x02, 0x10, 0x02, 0x22, 0x12, 0x1A, 0x10,
                0x0A, 0x02, 0x53, 0x4E, 0x12, 0x03, 0x31, 0x2E, 0x30,
                0x18, 0x63, 0x22, 0x03, 0x4D, 0x39, 0x20
            ])))
        case (2, 1):
            continuation.yield(BandTransportMessage(channel: 1, opcode: 1, body: Data([
                0x08, 0x02, 0x10, 0x01, 0x22, 0x08,
                0x12, 0x06, 0x0A, 0x04, 0x08, 0x57, 0x10, 0x02
            ])))
        case (20, 0):
            listRequestCount += 1
            continuation.yield(BandTransportMessage(
                channel: 1, opcode: 1,
                body: Self.encodeAppList(installed).encode()
            ))
        case (20, 4):
            launchCommands.append(command)
            if launchCommands.count == 1,
               let app = installed.first(where: { $0.packageName == "dev.lordierclaw.bluebandmap.band" }) {
                continuation.yield(BandTransportMessage(
                    channel: 1, opcode: 1,
                    body: Self.encodeStatusRequest(app).encode()
                ))
            }
        default:
            break
        }
    }

    func incoming() async -> AsyncThrowingStream<BandTransportMessage, Swift.Error> { stream }
    func close() async { continuation.finish() }

    private static func protoVarint(_ value: Int) -> Data {
        var remaining = UInt64(value)
        var out = Data()
        repeat {
            var byte = UInt8(remaining & 0x7F)
            remaining >>= 7
            if remaining != 0 { byte |= 0x80 }
            out.append(byte)
        } while remaining != 0
        return out
    }

    private static func protoBytes(field: UInt8, _ payload: Data) -> Data {
        Data([(field << 3) | 2]) + protoVarint(payload.count) + payload
    }

    static func encodeAppList(_ identities: [ThirdPartyAppIdentity]) -> BandCommand {
        var list = Data()
        for identity in identities {
            let entry = protoBytes(field: 1, Data(identity.packageName.utf8))
                + protoBytes(field: 2, identity.fingerprint)
                + protoBytes(field: 5, Data(identity.packageName.utf8))
            list.append(protoBytes(field: 1, entry))
        }
        return BandCommand(type: 20, subtype: 0, bodyField: 22, body: protoBytes(field: 1, list))
    }

    static func encodeStatusRequest(_ identity: ThirdPartyAppIdentity) -> BandCommand {
        let basicInfo = protoBytes(field: 1, Data(identity.packageName.utf8))
            + protoBytes(field: 2, identity.fingerprint)
        return BandCommand(type: 20, subtype: 6, bodyField: 22, body: protoBytes(field: 5, basicInfo))
    }
}

/// One Band across several connections: every sign-in is recorded with the identity it carried.
actor LaunchBandScript {
    enum ListAnswer { case apps, refusal, nothing }

    static let phoneNonce = Data((0x20..<0x30).map(UInt8.init))
    static let watchNonce = Data((0x30..<0x40).map(UInt8.init))
    static let device = AuthDeviceDescriptor(apiLevel: 17, phoneName: "BlueBandMap iPhone", region: "VN")

    private(set) var identities: [CompanionPlatform] = []
    private(set) var launchCount = 0
    private(set) var stalledWrites = 0
    private let installed: [ThirdPartyAppIdentity]
    /// Numbers, from 1, of the sign-ins that the Band answers with an error status.
    private let refusedSignIns: Set<Int>
    /// Numbers, from 1, of the sign-ins that the Band never answers.
    private let silentSignIns: Set<Int>
    /// Number of the sign-in after which the Band no longer answers any write.
    private let stalledConnection: Int?
    private let listAnswer: ListAnswer
    private let appAnswers: Bool
    /// The app asks for the phone's status at the end of every device proof.
    private let isOpenAtConnect: Bool
    /// The command, and which one of its kind, after which the Band ends the link.
    private let hangsUpAfter: (command: String, number: Int)?
    /// Writes, numbered within their kind like "20/4#2", that the Band confirms only at `release`.
    private let held: Set<String>
    private var waiting: [String: CheckedContinuation<Void, Swift.Error>] = [:]
    private var commandCounts: [String: Int] = [:]
    private let keys: SessionKeys

    init(
        installed: [ThirdPartyAppIdentity],
        refusedSignIns: Set<Int> = [],
        silentSignIns: Set<Int> = [],
        stalledConnection: Int? = nil,
        listAnswer: ListAnswer = .apps,
        appAnswers: Bool = true,
        isOpenAtConnect: Bool = false,
        hangsUpAfter: (command: String, number: Int)? = nil,
        held: Set<String> = []
    ) {
        self.installed = installed
        self.refusedSignIns = refusedSignIns
        self.silentSignIns = silentSignIns
        self.stalledConnection = stalledConnection
        self.listAnswer = listAnswer
        self.appAnswers = appAnswers
        self.isOpenAtConnect = isOpenAtConnect
        self.hangsUpAfter = hangsUpAfter
        self.held = held
        keys = try! SessionCrypto.derive(
            authKey: try! AuthKey(bytes: Data((0x00..<0x10).map(UInt8.init))),
            phoneNonce: Self.phoneNonce, watchNonce: Self.watchNonce
        )
    }

    func stallsWrite() -> Bool {
        guard identities.count == stalledConnection else { return false }
        stalledWrites += 1
        return true
    }

    func isHolding(_ write: String) -> Bool { waiting[write] != nil }

    func release(_ write: String, failure: Swift.Error? = nil) {
        let continuation = waiting.removeValue(forKey: write)
        if let failure { continuation?.resume(throwing: failure) } else { continuation?.resume() }
    }

    func answer(opcode: UInt8, body: Data) async throws -> (replies: [Data], hangsUp: Bool) {
        let plaintext = opcode == 1 ? body
            : try SessionCrypto.cryptCTR(body, key: keys.encryptKey, cipher: PickerCipher())
        let command = try BandCommand.decode(plaintext), name = "\(command.type)/\(command.subtype)"
        let number = commandCounts[name, default: 0] + 1
        commandCounts[name] = number
        let write = "\(name)#\(number)"
        if held.contains(write) { try await withCheckedThrowingContinuation { waiting[write] = $0 } }
        let hangsUp = hangsUpAfter.map { $0.command == name && $0.number == number } ?? false
        return (try replies(to: command, plaintext: plaintext), hangsUp)
    }

    private func replies(to command: BandCommand, plaintext: Data) throws -> [Data] {
        switch (command.type, command.subtype) {
        case (1, 26):
            let hmac = SessionCrypto.hmacSHA256(message: Self.watchNonce + Self.phoneNonce, key: keys.decryptKey)
            let authBody = Data([0xFA, 0x01, 0x34, 0x0A, 0x10]) + Self.watchNonce + Data([0x12, 0x20]) + hmac
            return [BandCommand(type: 1, subtype: 26, bodyField: 3, body: authBody).encode()]
        case (1, 27):
            guard let platform = try [CompanionPlatform.iOS, .android].first(where: { try signIn(as: $0) == plaintext }) else {
                return [BandCommand(type: 1, subtype: 27, status: 9).encode()]
            }
            identities.append(platform)
            if silentSignIns.contains(identities.count) { return [] }
            return [BandCommand(type: 1, subtype: 27, status: refusedSignIns.contains(identities.count) ? 3 : nil).encode()]
        case (2, 2):
            return [Data([0x08, 0x02, 0x10, 0x02, 0x22, 0x02, 0x1A, 0x00])]
        case (2, 1):
            return [Data([0x08, 0x02, 0x10, 0x01, 0x22, 0x08, 0x12, 0x06, 0x0A, 0x04, 0x08, 0x57, 0x10, 0x02])]
                + (isOpenAtConnect ? installed.map { LaunchBandTransport.encodeStatusRequest($0).encode() } : [])
        case (20, 0):
            // Firmware 2.3.98 leaves this unanswered for a phone that signed in as Android.
            guard identities.last != .android else { return [] }
            switch listAnswer {
            case .apps: return [LaunchBandTransport.encodeAppList(installed).encode()]
            case .refusal: return [BandCommand(type: 20, subtype: 0, status: 1).encode()]
            case .nothing: return []
            }
        case (20, 4):
            launchCount += 1
            return appAnswers ? installed.map { LaunchBandTransport.encodeStatusRequest($0).encode() } : []
        default:
            return []
        }
    }

    private func signIn(as platform: CompanionPlatform) throws -> Data {
        BandCommands.authStep3(
            encryptedNonces: SessionCrypto.hmacSHA256(message: Self.phoneNonce + Self.watchNonce, key: keys.encryptKey),
            encryptedDeviceInfo: try SessionCrypto.encryptCCM(
                BandCommands.authDeviceInfo(
                    apiLevel: Self.device.apiLevel, phoneName: Self.device.phoneName,
                    region: Self.device.region, platform: platform
                ),
                key: keys.encryptKey, nonce: keys.encryptNonce + Data(repeating: 0, count: 8),
                tagLength: 4, cipher: PickerCipher()
            )
        ).encode()
    }
}

/// One connection to `LaunchBandScript`; closing it ends its stream like a real link.
private actor ScriptedBandTransport: BandTransportProtocol {
    private let script: LaunchBandScript
    private let stream: AsyncThrowingStream<BandTransportMessage, Swift.Error>
    private let continuation: AsyncThrowingStream<BandTransportMessage, Swift.Error>.Continuation
    private var stalled: [CheckedContinuation<Void, Swift.Error>] = []
    private var isClosed = false

    init(script: LaunchBandScript) {
        self.script = script
        var made: AsyncThrowingStream<BandTransportMessage, Swift.Error>.Continuation!
        stream = AsyncThrowingStream { made = $0 }
        continuation = made
    }

    func configure() async throws {}
    func send(channel: UInt8, opcode: UInt8, body: Data) async throws {
        if await script.stallsWrite() {
            guard !isClosed else { throw BandBLEError.closed }
            try await withCheckedThrowingContinuation { stalled.append($0) }
        }
        let answer = try await script.answer(opcode: opcode, body: body)
        for reply in answer.replies {
            continuation.yield(BandTransportMessage(channel: 1, opcode: 1, body: reply))
        }
        guard answer.hangsUp else { return }
        continuation.finish()
        // Lets the screen hear of it before the phone has finished this write.
        for _ in 0..<50 { await Task.yield() }
    }
    func incoming() async -> AsyncThrowingStream<BandTransportMessage, Swift.Error> { stream }
    func close() async {
        isClosed = true
        continuation.finish()
        stalled.forEach { $0.resume(throwing: BandBLEError.closed) }
        stalled.removeAll()
    }
}
