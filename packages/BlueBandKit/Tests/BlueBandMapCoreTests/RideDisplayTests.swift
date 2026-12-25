import XCTest
@testable import BlueBandMapCore

final class RideDisplayTests: XCTestCase {
    private let settings = BandDisplaySettings()
    /// 1,100 m north, then right; 300 s for the whole route.
    private let route = RoutePlan(
        points: (0...10).map { GeoPoint(latitude: 10 + Double($0) * 0.001, longitude: 106) } + [GeoPoint(latitude: 10.01, longitude: 106.005)],
        instructions: [
            RouteInstruction(distanceMeters: 1_111, headingDegrees: 0, sign: 0, interval: 0...10, streetName: "Đường A"),
            RouteInstruction(distanceMeters: 548, headingDegrees: 90, sign: 2, interval: 10...11, streetName: "Đường B"),
            RouteInstruction(distanceMeters: 0, headingDegrees: 90, sign: 4, interval: 11...11, streetName: ""),
        ], distanceMeters: 1_659, durationSeconds: 300)

    func testTheBandGetsSpeedLimitAndTheRestOfTheTrip() {
        var ride = RideDisplay()
        follow(&ride, latitude: 10, metersPerSecond: 10, now: 0)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 0),
            BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(36), limit: 50, trip: "5 phút · 1,7 km"))
    }

    func testAnExcessTurnsRedAndCarriesOneVibrationUntilTheBandHasIt() throws {
        var ride = RideDisplay()
        for second in 0...3 { follow(&ride, latitude: 10 + Double(second) * 0.0001, metersPerSecond: 16, now: Double(second)) }
        let hud = ride.hud(settings: settings, status: .navigating, now: 3)
        XCTAssertTrue(hud.isOverLimit)
        let buzz = try XCTUnwrap(hud.buzz)
        XCTAssertEqual(buzz.pattern, .speed)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 4).buzz, buzz, "it is repeated until the Band has it")
        ride.delivered(BandBuzz(id: buzz.id - 1, pattern: .speed), now: 4)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 4).buzz, buzz, "an older one does not count")
        ride.delivered(buzz, now: 4)
        XCTAssertNil(ride.hud(settings: settings, status: .navigating, now: 4).buzz)
    }

    func testAVibrationThatComesTooLateIsDropped() {
        var ride = RideDisplay()
        for second in 0...3 { follow(&ride, latitude: 10, metersPerSecond: 16, now: Double(second)) }
        XCTAssertNotNil(ride.hud(settings: settings, status: .navigating, now: 12).buzz)
        XCTAssertNil(ride.hud(settings: settings, status: .navigating, now: 13.1).buzz, "ten seconds later it would only confuse")
    }

    func testTheBandVibratesBeforeTheTurn() {
        var ride = RideDisplay()
        follow(&ride, latitude: 10.0078, metersPerSecond: 8, now: 0)
        XCTAssertNil(ride.hud(settings: settings, status: .navigating, now: 0).buzz, "about 245 m before the turn")
        follow(&ride, latitude: 10.0083, metersPerSecond: 8, now: 7)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 7).buzz?.pattern, .turn, "about 190 m before it")
    }

    func testATurnBehindAChangeOfTheRoadNameIsWarnedInTime() {
        let route = RoutePlan(points: [0, 0.008, 0.0085].map { GeoPoint(latitude: 10 + $0, longitude: 106) } + [GeoPoint(latitude: 10.0085, longitude: 106.005)],
            instructions: [
                RouteInstruction(distanceMeters: 889, headingDegrees: 0, sign: 0, interval: 0...1, streetName: "A"),
                RouteInstruction(distanceMeters: 56, headingDegrees: 0, sign: 0, interval: 1...2, streetName: "B"),
                RouteInstruction(distanceMeters: 548, headingDegrees: 90, sign: 2, interval: 2...3, streetName: "C"),
                RouteInstruction(distanceMeters: 0, headingDegrees: 90, sign: 4, interval: 3...3, streetName: ""),
            ], distanceMeters: 1_493, durationSeconds: 200)
        var ride = RideDisplay(), tracker = RouteProgressTracker(), warnedAt: [Double] = []
        for step in 0...85 {
            let latitude = 10 + Double(step) * 0.0001, now = Double(step)
            let progress = tracker.update(route: route, location: GeoPoint(latitude: latitude, longitude: 106), horizontalAccuracyMeters: 5)
            ride.follow(route: route, progress: progress,
                selection: GuidancePresentationPolicy.select(route: route, progress: progress, horizontalAccuracyMeters: 5),
                metersPerSecond: 11, settings: settings, now: now, secondsSince1970: 1_766_700_000 + now)
            guard let buzz = ride.hud(settings: settings, status: .navigating, now: now).buzz else { continue }
            XCTAssertEqual(buzz.pattern, .turn)
            warnedAt.append((10.0085 - latitude) * 111_132)
            ride.delivered(buzz, now: now)
        }
        XCTAssertEqual(warnedAt.count, 1, "\(warnedAt)")
        XCTAssertEqual(warnedAt.first ?? 0, 194, accuracy: 7, "a fix comes every 11 m")
    }

    func testASpeedWarningWaitsForATurnWarningThatIsStillOnItsWay() throws {
        var ride = RideDisplay()
        // Too fast from the start, and the turn is less than 200 m away.
        for second in 0...12 {
            follow(&ride, latitude: 10.0083 + Double(second) * 0.00001, metersPerSecond: 16, now: Double(second))
            let waiting = try XCTUnwrap(ride.hud(settings: settings, status: .navigating, now: Double(second)).buzz)
            XCTAssertEqual(waiting.pattern, second <= 10 ? .turn : .speed, "\(second) s: the Band has not confirmed the first one")
        }

        var delivered = RideDisplay(), patterns: [Int: BandBuzz.Pattern] = [:]
        for second in 0...12 {
            follow(&delivered, latitude: 10.0083 + Double(second) * 0.00001, metersPerSecond: 16, now: Double(second))
            guard let buzz = delivered.hud(settings: settings, status: .navigating, now: Double(second)).buzz, second >= 6 else { continue }
            patterns[second] = buzz.pattern
            delivered.delivered(buzz, now: Double(second))
        }
        XCTAssertEqual(patterns, [6: .turn, 10: .speed], "it comes four seconds after the other one was felt")
    }

    func testATurnWarningReplacesASpeedWarningThatIsStillOnItsWay() {
        var ride = RideDisplay()
        for second in 0...3 { follow(&ride, latitude: 10.0078, metersPerSecond: 16, now: Double(second)) }
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 3).buzz?.pattern, .speed)
        for second in 4...7 { follow(&ride, latitude: 10.0083, metersPerSecond: 16, now: Double(second)) }
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 7).buzz?.pattern, .turn)
    }

    func testAnUncertainPositionWarnsOfNoTurn() {
        for (accuracy, reroutes) in [(80.0, false), (5.0, true)] {
            var ride = RideDisplay()
            follow(&ride, latitude: 10.0095, metersPerSecond: 8, now: 0, accuracy: accuracy, reroutes: reroutes)
            XCTAssertNil(ride.hud(settings: settings, status: .navigating, now: 0).buzz)
        }
    }

    func testTheSpeedIsUnknownWithoutAFreshFix() {
        var ride = RideDisplay()
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 0).speed, .unknown)
        follow(&ride, latitude: 10, metersPerSecond: 20, now: 0)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 5).speed, .kilometersPerHour(72))
        let stale = ride.hud(settings: settings, status: .gpsLow, now: 5.1)
        XCTAssertEqual(stale.speed, .unknown)
        XCTAssertFalse(stale.isOverLimit)
        follow(&ride, latitude: 10, metersPerSecond: -1, now: 6)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 6).speed, .unknown)
    }

    func testAGapInTheFixesDoesNotCountAsAnExcess() {
        var ride = RideDisplay()
        follow(&ride, latitude: 10, metersPerSecond: 16, now: 0)
        follow(&ride, latitude: 10, metersPerSecond: 16, now: 20)
        XCTAssertNil(ride.hud(settings: settings, status: .navigating, now: 20).buzz)
    }

    func testSwitchedOffPartsAreNotSent() {
        var ride = RideDisplay(), settings = self.settings
        settings.showsSpeed = false; settings.showsLimit = false; settings.showsTrip = false; settings.keepsScreenOn = false
        settings.view = .text; settings.signSize = .medium
        follow(&ride, latitude: 10, metersPerSecond: 10, now: 0, settings: settings)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 0),
            BandHUD(view: .text, keepsScreenOn: false, signSize: 64, speed: .hidden))
    }

    func testTheCorrectionCountsForTheDisplayAndTheWarning() {
        var ride = RideDisplay(), settings = self.settings
        settings.speedCorrection = 4
        follow(&ride, latitude: 10, metersPerSecond: 14.4, now: 0, settings: settings)
        let hud = ride.hud(settings: settings, status: .navigating, now: 0)
        XCTAssertEqual(hud.speed, .kilometersPerHour(56))
        XCTAssertTrue(hud.isOverLimit)
    }

    func testAnArrivedRiderNeedsNoRestOfTheTrip() {
        var ride = RideDisplay()
        follow(&ride, latitude: 10.01, metersPerSecond: 2, now: 0)
        XCTAssertEqual(ride.hud(settings: settings, status: .arrived, now: 0).trip, "")
    }

    func testATrialVibrationIsNeverTakenForOneThatTheBandHasPlayed() throws {
        var ride = RideDisplay()
        let first = ride.trial(.speed, secondsSince1970: 1_766_700_003)
        XCTAssertEqual(first.pattern, .speed)
        XCTAssertGreaterThan(ride.trial(.turn, secondsSince1970: 1_766_700_003).id, first.id)
        for second in 0...3 { follow(&ride, latitude: 10, metersPerSecond: 16, now: Double(second)) }
        let warning = try XCTUnwrap(ride.hud(settings: settings, status: .navigating, now: 3).buzz)
        XCTAssertGreaterThan(warning.id, first.id + 1)
        XCTAssertEqual(warning.jsonValue, .object(["id": .number(Double(warning.id)), "pattern": .string("lll")]))
    }

    private func follow(_ ride: inout RideDisplay, latitude: Double, metersPerSecond: Double, now: Double,
                        accuracy: Double = 5, reroutes: Bool = false, settings: BandDisplaySettings? = nil) {
        var tracker = RouteProgressTracker()
        let point = GeoPoint(latitude: latitude, longitude: reroutes ? 106.002 : 106)
        for _ in 0..<(reroutes ? 2 : 0) { _ = tracker.update(route: route, location: point, horizontalAccuracyMeters: accuracy) }
        let progress = tracker.update(route: route, location: point, horizontalAccuracyMeters: accuracy)
        XCTAssertEqual(progress.shouldReroute, reroutes)
        ride.follow(route: route, progress: progress,
            selection: GuidancePresentationPolicy.select(route: route, progress: progress, horizontalAccuracyMeters: accuracy),
            metersPerSecond: metersPerSecond, settings: settings ?? self.settings, now: now, secondsSince1970: 1_766_700_000 + now)
    }
}
