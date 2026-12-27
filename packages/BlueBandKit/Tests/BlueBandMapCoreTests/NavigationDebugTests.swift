import XCTest
import BlueBandCore
@testable import BlueBandMapCore

final class NavigationDebugTests: XCTestCase {
    func testRuntimeHealthSurvivesAnEmptyEventRing() {
        let output = NavigationDebugFormatter.export(
            state: "navigating", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: [], build: "0.test (26)",
            runtime: ["location": "auth=whenInUse raw=200 accepted=198 event=locationUnknown",
                      "mapLatency": "fixToDisplayMs=5400 violations=1", "app": "background\nforged"]
        )
        XCTAssertTrue(output.contains("build=0.test (26)"))
        XCTAssertTrue(output.contains("accepted=198 event=locationUnknown"))
        XCTAssertTrue(output.contains("fixToDisplayMs=5400 violations=1"))
        XCTAssertTrue(output.contains("app=background forged"))
        XCTAssertTrue(output.contains("events=none"))
    }
    func testExportIncludesRouteStepsAndRedactsExactCoordinates() throws {
        let output = NavigationDebugFormatter.export(
            state: "navigating",
            start: GeoPoint(latitude: 10.123456, longitude: 106.987654),
            destination: GeoPoint(latitude: 10.223456, longitude: 106.887654),
            routeDistanceMeters: 2_428.3,
            alternativePathCount: 2,
            instructions: [
                RouteInstruction(distanceMeters: 120, headingDegrees: 0, sign: 0, interval: 0...2, streetName: "Đường A"),
                RouteInstruction(distanceMeters: 40, headingDegrees: 90, sign: 2, interval: 2...3, streetName: "Đường B"),
            ],
            entries: [
                NavigationDebugEntry(sequence: 1, elapsedMilliseconds: 12, stage: "route.request", detail: "heading=90"),
            ]
        )

        XCTAssertTrue(output.contains("state=navigating"))
        XCTAssertTrue(output.contains("build=unknown"), "Exports must identify missing build metadata, not silently omit it")
        XCTAssertTrue(output.contains("start=10.123,106.988"))
        XCTAssertTrue(output.contains("destination=10.223,106.888"))
        XCTAssertTrue(output.contains("routeDistanceM=2428"))
        XCTAssertTrue(output.contains("alternativePaths=2"))
        XCTAssertTrue(output.contains("step[1] maneuver=straight distanceM=120"))
        XCTAssertTrue(output.contains("step[2] maneuver=right distanceM=40"))
        XCTAssertTrue(output.contains("street=Đường A"))
        XCTAssertTrue(output.contains("street=Đường B"))
        XCTAssertTrue(output.contains("[12ms] #1 route.request heading=90"))
        XCTAssertLessThan(
            try XCTUnwrap(output.range(of: "events:")?.lowerBound),
            try XCTUnwrap(output.range(of: "step[1]")?.lowerBound)
        )
        XCTAssertFalse(output.contains("10.123456"))
        XCTAssertFalse(output.contains("106.987654"))
    }

    func testExportListsTheBandLogWithClockTimesBeforeNavigationEvents() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026, month: 12, day: 25, hour: 8, minute: 9, second: 5, nanosecond: 500_000_000
        )))
        let output = NavigationDebugFormatter.export(
            state: "idle", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: [
                NavigationDebugEntry(sequence: 1, elapsedMilliseconds: 12, stage: "route.request", detail: ""),
            ],
            bandLog: [
                BandLogEntry(sequence: 7, date: date, stage: "tx 20/4", detail: "launchApp package=demo"),
                BandLogEntry(sequence: 8, date: date, stage: "rx 20/4", detail: "launchApp status=2\nforged=1"),
            ]
        )

        XCTAssertTrue(output.contains(
            "bandLog (newest first):\n[08:09:05.500] #8 rx 20/4 launchApp status=2 forged=1\n"
                + "[08:09:05.500] #7 tx 20/4 launchApp package=demo\n"
        ), output)
        XCTAssertLessThan(
            try XCTUnwrap(output.range(of: "bandLog")?.lowerBound),
            try XCTUnwrap(output.range(of: "events:")?.lowerBound)
        )
    }

    /// Two exported logs of earlier builds arrived cut off after 1 KiB, for an unknown reason.
    func testExportKeepsTheNewestBandLinesInItsFirstKibibyte() {
        let output = NavigationDebugFormatter.export(
            state: "limitedMap", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: [
                NavigationDebugEntry(sequence: 1, elapsedMilliseconds: 12, stage: "map.refresh.failed", detail: "code=MAP"),
            ],
            runtime: ["location": String(repeating: "x", count: 900)],
            bandLog: (1...40).map {
                BandLogEntry(sequence: $0, date: Date(), stage: "rx 20/0", detail: "app package=com.example.app shaBytes=32")
            }
        )
        let prefix = String(decoding: Data(output.utf8).prefix(1_024), as: UTF8.self)

        for sequence in 31...40 { XCTAssertTrue(prefix.contains("#\(sequence) rx 20/0"), "#\(sequence)") }
        XCTAssertTrue(prefix.contains("lastFailure=[12ms] #1 map.refresh.failed code=MAP"))
        XCTAssertTrue(output.contains("#1 rx 20/0"))
    }

    /// A log of 26 December ended after two minutes of fixes: when the Band left the app could no longer be read from it.
    func testALongRideKeepsWhatHappensRarely() throws {
        var log = NavigationDebugLog()
        log.begin()
        log.add("navigation.request", "", elapsedMilliseconds: 0, date: Date())
        for second in 1...3_000 {
            log.add("guidance.fix", "remainingM=\(second)", elapsedMilliseconds: second * 1_000, date: Date())
            if second % 100 == 0 { log.add("band.page", "hidden=true", elapsedMilliseconds: second * 1_000, date: Date()) }
        }

        XCTAssertEqual(log.entries.filter { $0.stage == "band.page" }.count, 30)
        XCTAssertEqual(log.entries.first?.stage, "navigation.request")
        XCTAssertEqual(log.entries.filter { $0.stage == "guidance.fix" }.count, NavigationDebugLog.frequentLimit)
        XCTAssertEqual(log.entries.last?.detail, "hidden=true")
        XCTAssertEqual(log.entries.map(\.sequence), log.entries.map(\.sequence).sorted(), "The order of the ride stays")
        XCTAssertEqual(log.entries.last?.sequence, 3_031)
    }

    func testTheRareEventsHaveALimitToo() {
        var log = NavigationDebugLog()
        for number in 1...1_000 { log.add("band.page", "\(number)", elapsedMilliseconds: number, date: Date()) }
        XCTAssertEqual(log.entries.count, NavigationDebugLog.rareLimit)
        XCTAssertEqual(log.entries.last?.detail, "1000")
    }

    func testTheRideBeforeThisOneStaysInTheExport() {
        var log = NavigationDebugLog()
        log.begin()
        log.add("navigation.start", "ride=1", elapsedMilliseconds: 0, date: Date())
        log.begin()
        XCTAssertTrue(log.entries.isEmpty)
        XCTAssertEqual(log.previous.map(\.detail), ["ride=1"])
        log.add("navigation.start", "ride=2", elapsedMilliseconds: 0, date: Date())
        let output = NavigationDebugFormatter.export(
            state: "navigating", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: log.entries, previous: log.previous
        )
        let parts = output.components(separatedBy: "previousRide:\n")
        XCTAssertEqual(parts.count, 2, output)
        XCTAssertTrue(parts[0].contains("navigation.start ride=2"))
        XCTAssertTrue(parts[1].contains("navigation.start ride=1"))

        log.begin()
        log.add("navigation.rejected", "reason=RPK_NOT_READY", elapsedMilliseconds: 0, date: Date())
        log.begin()
        log.begin()
        XCTAssertEqual(log.previous.map(\.detail), ["ride=2"], "A start that was refused does not push out a real ride")
    }

    func testAVeryLongRideIsStillARide() {
        var log = NavigationDebugLog()
        log.begin()
        log.add("navigation.start", "", elapsedMilliseconds: 0, date: Date())
        for number in 1...1_000 { log.add("band.page", "\(number)", elapsedMilliseconds: number, date: Date()) }
        log.begin()
        XCTAssertEqual(log.previous.last?.detail, "1000", "although its first line is long gone")
    }

    func testAnEventWithADateShowsTheClock() throws {
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(
            year: 2026, month: 12, day: 26, hour: 12, minute: 22, second: 51, nanosecond: 200_000_000
        )))
        let output = NavigationDebugFormatter.export(
            state: "navigating", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: [
                NavigationDebugEntry(sequence: 4, elapsedMilliseconds: 104_350, stage: "band.display", detail: "view=map", date: date),
            ]
        )
        XCTAssertTrue(output.contains("\n[12:22:51.200 104350ms] #4 band.display view=map\n"), output)
    }

    func testExportSaysSoWhenTheBandLogIsEmpty() {
        let output = NavigationDebugFormatter.export(
            state: "idle", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: []
        )
        XCTAssertTrue(output.contains("bandLog=none"))
    }

    func testExportFrontLoadsTheLatestEventBeforeTheFullEventRing() throws {
        let entries = (1...20).map {
            NavigationDebugEntry(
                sequence: $0,
                elapsedMilliseconds: $0 * 1_000,
                stage: $0 == 19 ? "map.refresh.failed" : "guidance.fix",
                detail: $0 == 19 ? "code=BAND_DISPLAY_FAILED terminal=TRANSFER_TIMEOUT" : String(repeating: "đ", count: 120)
            )
        }

        let output = NavigationDebugFormatter.export(
            state: "limitedMap", start: nil, destination: nil, routeDistanceMeters: nil,
            alternativePathCount: nil, instructions: [], entries: entries
        )
        let prefix = String(decoding: Data(output.utf8).prefix(1_024), as: UTF8.self)

        XCTAssertTrue(prefix.contains("lastFailure=[19000ms] #19 map.refresh.failed code=BAND_DISPLAY_FAILED terminal=TRANSFER_TIMEOUT"))
        XCTAssertTrue(prefix.contains("lastEvent=[20000ms] #20 guidance.fix"))
        XCTAssertEqual(output.components(separatedBy: "[19000ms] #19").count - 1, 2)
    }
}
