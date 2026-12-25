import XCTest
@testable import BlueBandMapCore

final class RideAlertsTests: XCTestCase {
    private let settings = RideAlerts.Settings(speedLimit: 50, speedTolerance: 5, speedVibrates: true, turnDistanceMeters: 200)

    // MARK: Speed

    func testTheSpeedTurnsRedAtTheLimitPlusTheToleranceAndNotBefore() {
        var alerts = RideAlerts()
        _ = alerts.update(speed: 54, turn: nil, settings: settings, now: 0)
        XCTAssertFalse(alerts.isOverLimit)
        _ = alerts.update(speed: 55, turn: nil, settings: settings, now: 1)
        XCTAssertTrue(alerts.isOverLimit)
    }

    func testARedSpeedDoesNotFlickerAroundTheThreshold() {
        var alerts = RideAlerts()
        _ = alerts.update(speed: 55, turn: nil, settings: settings, now: 0)
        _ = alerts.update(speed: 53, turn: nil, settings: settings, now: 1)
        XCTAssertTrue(alerts.isOverLimit)
        _ = alerts.update(speed: 52, turn: nil, settings: settings, now: 2)
        XCTAssertFalse(alerts.isOverLimit)
        _ = alerts.update(speed: 54, turn: nil, settings: settings, now: 3)
        XCTAssertFalse(alerts.isOverLimit)
    }

    func testTheBandVibratesOnceAfterThreeSecondsOverTheLimit() {
        var alerts = RideAlerts()
        XCTAssertEqual(run(&alerts, speeds: Array(repeating: 60, count: 60)), [3: .speed])
    }

    func testAShortPeakDoesNotVibrate() {
        var alerts = RideAlerts()
        XCTAssertEqual(run(&alerts, speeds: [60, 60, 60, 40, 40, 60, 60, 60, 40]), [:])
    }

    func testANewExcessVibratesAgainButNotWithinThirtySeconds() {
        var alerts = RideAlerts()
        // Over from 0 (vibrates at 3), slower at 10, over again from 15: 3 s are up at 18, 30 s only at 33.
        let speeds = Array(repeating: 60, count: 10) + Array(repeating: 40, count: 5) + Array(repeating: 60, count: 40)
        XCTAssertEqual(run(&alerts, speeds: speeds), [3: .speed, 33: .speed])
    }

    func testAnUnknownSpeedIsNeverOverTheLimit() {
        var alerts = RideAlerts()
        _ = alerts.update(speed: 60, turn: nil, settings: settings, now: 0)
        _ = alerts.update(speed: nil, turn: nil, settings: settings, now: 1)
        XCTAssertFalse(alerts.isOverLimit)
        XCTAssertNil(alerts.update(speed: 60, turn: nil, settings: settings, now: 3), "the three seconds start again")
    }

    func testSpeedWarningAndVibrationCanBeSwitchedOff() {
        var silent = RideAlerts(), off = RideAlerts()
        var settings = self.settings
        settings.speedVibrates = false
        XCTAssertEqual(run(&silent, speeds: Array(repeating: 90, count: 40), settings: settings), [:])
        XCTAssertTrue(silent.isOverLimit, "without vibration the speed still turns red")
        settings.speedLimit = nil
        XCTAssertEqual(run(&off, speeds: Array(repeating: 90, count: 40), settings: settings), [:])
        XCTAssertFalse(off.isOverLimit)
    }

    func testALowerLimitAppliesAtOnce() {
        var alerts = RideAlerts(), settings = self.settings
        _ = alerts.update(speed: 48, turn: nil, settings: settings, now: 0)
        settings.speedLimit = 40
        _ = alerts.update(speed: 48, turn: nil, settings: settings, now: 1)
        XCTAssertTrue(alerts.isOverLimit)
    }

    // MARK: Turns

    func testTheBandVibratesOncePerTurnAtTheSetDistance() {
        var alerts = RideAlerts(), fired: [Double: RideAlerts.Alert] = [:]
        for step in 0...30 {
            let distance = 300 - Double(step) * 10
            if let alert = alerts.update(speed: 30, turn: turn(distance), settings: settings, now: Double(step)) { fired[distance] = alert }
        }
        XCTAssertEqual(fired, [200: .turn])
    }

    func testTheNextTurnWarnsAgainAlsoCloseByAndInTheOtherDirection() {
        var alerts = RideAlerts()
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(150), settings: settings, now: 0), .turn)
        let next = turn(20, .left, latitude: 10.0002)
        XCTAssertNil(alerts.update(speed: 30, turn: next, settings: settings, now: 2), "two vibrations need four seconds between them")
        XCTAssertEqual(alerts.update(speed: 30, turn: next, settings: settings, now: 4), .turn)
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(180, .left, latitude: 10.01), settings: settings, now: 9), .turn)
    }

    func testAFreshRouteToTheSameTurnDoesNotVibrateAgain() {
        var alerts = RideAlerts()
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(150), settings: settings, now: 0), .turn)
        XCTAssertNil(alerts.update(speed: 30, turn: nil, settings: settings, now: 5))
        alerts.routeChanged()
        XCTAssertNil(alerts.update(speed: 30, turn: turn(140, latitude: 10.0001), settings: settings, now: 10))
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(160, latitude: 10.0002), settings: settings, now: 15), .turn,
                       "the next one is another turn, although it is as close to the old place")
    }

    func testTwoEqualTurnsCloseTogetherAreTwoTurns() {
        // Back through the gap of a divided road: left, 20 m, left.
        var alerts = RideAlerts()
        XCTAssertEqual(alerts.update(speed: 20, turn: turn(150, .left), settings: settings, now: 0), .turn)
        XCTAssertEqual(alerts.update(speed: 20, turn: turn(20, .left, latitude: 10.00018), settings: settings, now: 20), .turn)
    }

    func testWaitingBetweenTwoTurnsWarnsOfEachOnlyOnce() {
        var alerts = RideAlerts(), fired = 0
        for second in 0..<60 {
            let turn = second / 5 % 2 == 0 ? turn(2) : turn(120, .left, latitude: 10.0011)
            if alerts.update(speed: 0, turn: turn, settings: settings, now: Double(second)) != nil { fired += 1 }
        }
        XCTAssertEqual(fired, 2)
    }

    func testASpeedWarningWaitsWhileAnotherVibrationIsOnItsWay() {
        var alerts = RideAlerts(), fired: [Int: RideAlerts.Alert] = [:]
        for second in 0..<20 {
            if let alert = alerts.update(speed: 60, turn: nil, settings: settings, now: Double(second), isWaiting: second < 8) { fired[second] = alert }
            if second == 8 { alerts.vibrated(now: 8) }
        }
        XCTAssertEqual(fired, [8: .speed])
        var later = RideAlerts()
        for second in 0..<20 {
            if second == 7 { later.vibrated(now: 7) }
            if let alert = later.update(speed: 60, turn: nil, settings: settings, now: Double(second), isWaiting: second < 7) { fired[second] = alert }
        }
        XCTAssertEqual(fired, [8: .speed, 11: .speed], "four seconds after the Band has played the other one")
    }

    func testWaitingInFrontOfATurnDoesNotVibrateAgain() {
        var alerts = RideAlerts(), fired = 0
        for second in 0..<600 where alerts.update(speed: 0, turn: turn(60), settings: settings, now: Double(second)) != nil { fired += 1 }
        XCTAssertEqual(fired, 1)
    }

    func testComingBackToATurnMuchLaterWarnsAgain() {
        var alerts = RideAlerts()
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(150), settings: settings, now: 0), .turn)
        XCTAssertNil(alerts.update(speed: 30, turn: nil, settings: settings, now: 60))
        XCTAssertEqual(alerts.update(speed: 30, turn: turn(150), settings: settings, now: 121), .turn)
    }

    func testGoingStraightOnNeedsNoWarningButTheDestinationDoes() {
        var alerts = RideAlerts()
        XCTAssertNil(alerts.update(speed: 30, turn: turn(50, .straight), settings: settings, now: 0))
        for (index, maneuver) in [NavigationManeuver.left, .right, .uTurn, .roundabout, .arrive].enumerated() {
            let turn = turn(100, maneuver, latitude: 11 + Double(index))
            XCTAssertEqual(alerts.update(speed: 30, turn: turn, settings: settings, now: Double(10 + index * 10)), .turn, maneuver.rawValue)
        }
    }

    func testTurnVibrationCanBeSwitchedOffAndItsDistanceChanged() {
        var off = RideAlerts(), near = RideAlerts(), settings = self.settings
        settings.turnDistanceMeters = nil
        XCTAssertNil(off.update(speed: 30, turn: turn(50), settings: settings, now: 0))
        settings.turnDistanceMeters = 100
        XCTAssertNil(near.update(speed: 30, turn: turn(150), settings: settings, now: 0))
        XCTAssertEqual(near.update(speed: 30, turn: turn(100), settings: settings, now: 5), .turn)
    }

    func testATurnComesBeforeASpeedWarningAndNeitherIsLost() {
        var alerts = RideAlerts(), fired: [Double: RideAlerts.Alert] = [:]
        for second in 0..<20 {
            let turn = second >= 3 ? turn(180) : nil
            if let alert = alerts.update(speed: 60, turn: turn, settings: settings, now: Double(second)) { fired[Double(second)] = alert }
        }
        XCTAssertEqual(fired, [3: .turn, 7: .speed])
    }

    // MARK: Numbers on the Band

    func testSpeedIsRoundedAndCorrectedOnlyWhileMoving() {
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 10, correction: 0), 36)
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 10, correction: 3), 39)
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 10, correction: -3), 33)
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 0, correction: 3), 0, "a parked bike must show 0")
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 0.3, correction: 3), 0, "GPS noise while standing")
        XCTAssertEqual(RideSpeed.kilometersPerHour(metersPerSecond: 1.4, correction: -9), 0)
        XCTAssertNil(RideSpeed.kilometersPerHour(metersPerSecond: -1, correction: 0), "the iPhone reports -1 when it does not know")
        XCTAssertNil(RideSpeed.kilometersPerHour(metersPerSecond: .nan, correction: 0))
        XCTAssertNil(RideSpeed.kilometersPerHour(metersPerSecond: .infinity, correction: 0))
    }

    func testTheRestOfTheTripIsWrittenShort() {
        XCTAssertEqual(RideTrip.text(remainingMeters: 2_400, remainingSeconds: 420), "7 phút · 2,4 km")
        XCTAssertEqual(RideTrip.text(remainingMeters: 32_400, remainingSeconds: 3_900), "1 g 05 · 32 km")
        XCTAssertEqual(RideTrip.text(remainingMeters: 9_960, remainingSeconds: 3_599), "1 g 00 · 10 km")
        XCTAssertEqual(RideTrip.text(remainingMeters: 996, remainingSeconds: 20), "1 phút · 1,0 km")
        XCTAssertEqual(RideTrip.text(remainingMeters: 848, remainingSeconds: 60.1), "2 phút · 850 m")
        XCTAssertEqual(RideTrip.text(remainingMeters: 4, remainingSeconds: nil), "0 m")
        XCTAssertEqual(RideTrip.text(remainingMeters: 5_040, remainingSeconds: nil), "5,0 km")
        XCTAssertEqual(RideTrip.text(remainingMeters: .nan, remainingSeconds: .infinity), "")
    }

    func testTheRestOfTheTripFollowsTheProgressOnTheRoute() throws {
        let points = (0...10).map { GeoPoint(latitude: 10 + Double($0) * 0.001, longitude: 106) }
        let route = RoutePlan(points: points, instructions: [], distanceMeters: 1_200, durationSeconds: 300)
        var tracker = RouteProgressTracker()
        let half = tracker.update(route: route, location: GeoPoint(latitude: 10.005, longitude: 106), horizontalAccuracyMeters: 5)
        let rest = GuidancePresentationPolicy.remaining(route: route, progress: half)
        XCTAssertEqual(rest.meters, 600, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(rest.seconds), 150, accuracy: 1)
        let unknown = RoutePlan(points: points, instructions: [], distanceMeters: 1_200)
        XCTAssertNil(GuidancePresentationPolicy.remaining(route: unknown, progress: half).seconds)
    }

    private func turn(_ distance: Double, _ maneuver: NavigationManeuver = .right, latitude: Double = 10) -> RideAlerts.Turn {
        RideAlerts.Turn(maneuver: maneuver, point: GeoPoint(latitude: latitude, longitude: 106),
                        pointIndex: Int((latitude * 100_000).rounded()), distanceMeters: distance)
    }

    private func run(_ alerts: inout RideAlerts, speeds: [Int], settings: RideAlerts.Settings? = nil) -> [Int: RideAlerts.Alert] {
        var fired: [Int: RideAlerts.Alert] = [:]
        for (second, speed) in speeds.enumerated() {
            if let alert = alerts.update(speed: speed, turn: nil, settings: settings ?? self.settings, now: Double(second)) { fired[second] = alert }
        }
        return fired
    }
}
