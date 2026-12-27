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
            BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(36), limit: 50, isRoadSign: true, trip: "5 phút · 1,7 km"))
        var plain = settings
        plain.showsRoadSign = false
        XCTAssertFalse(ride.hud(settings: plain, status: .navigating, now: 0).isRoadSign)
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

    func testAFixWithoutASpeedDoesNotBlankTheSpeedAtOnce() {
        // As in the first ride log of 26 December 2026: every few seconds one fix has the speed -1.
        var ride = RideDisplay()
        follow(&ride, latitude: 10, metersPerSecond: 10, now: 0)
        for second in 1...5 {
            follow(&ride, latitude: 10 + Double(second) * 0.0001, metersPerSecond: -1, now: Double(second))
            XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: Double(second)).speed, .kilometersPerHour(36))
        }
        follow(&ride, latitude: 10.0006, metersPerSecond: -1, now: 6)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 6).speed, .unknown, "after five seconds it is no longer true")
        follow(&ride, latitude: 10.0006, metersPerSecond: 0, now: 7)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 7).speed, .kilometersPerHour(0))
    }

    /// Rides of 25 and 26 December 2026: iOS gave almost no speed while the bike stood, and the Band showed "--" for minutes.
    func testABikeThatStandsShowsZeroAlsoWhenIOSGivesNoSpeed() {
        var ride = RideDisplay()
        func speed(_ now: Double) -> BandHUD.Speed { ride.hud(settings: settings, status: .navigating, now: now).speed }
        for second in 0...4 { follow(&ride, latitude: 10, metersPerSecond: -1, now: Double(second)) }
        XCTAssertEqual(speed(4), .unknown, "Not known yet")
        follow(&ride, latitude: 10.00005, metersPerSecond: -1, now: 5)
        XCTAssertEqual(speed(5), .kilometersPerHour(0), "Five metres in five seconds are drift")
        XCTAssertEqual(speed(30), .kilometersPerHour(0), "iOS reports only now and then from a bike that stands")
        XCTAssertEqual(speed(36), .unknown)

        follow(&ride, latitude: 10.00005, metersPerSecond: 9, now: 37)
        XCTAssertEqual(speed(37), .kilometersPerHour(32))
        follow(&ride, latitude: 10.00005, metersPerSecond: -1, now: 38)
        XCTAssertEqual(speed(38), .kilometersPerHour(0), "A single wrong speed is gone with the next fix")
    }

    func testARoughPlaceDoesNotProveThatTheBikeStands() {
        // Without satellites iOS repeats the place of a mobile mast, also while the bike moves on.
        var ride = RideDisplay()
        for second in 0...20 {
            follow(&ride, latitude: 10, metersPerSecond: -1, now: Double(second), accuracy: 80)
            XCTAssertEqual(ride.hud(settings: settings, status: .gpsLow, now: Double(second)).speed, .unknown)
        }
        for second in 21...25 { follow(&ride, latitude: 10, metersPerSecond: -1, now: Double(second)) }
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 25).speed, .unknown)
        follow(&ride, latitude: 10, metersPerSecond: -1, now: 26)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 26).speed, .kilometersPerHour(0))
    }

    func testABikeThatMovesWithoutASpeedIsNotSaidToStand() {
        var ride = RideDisplay()
        for second in 0...20 {
            follow(&ride, latitude: 10 + Double(second) * 0.00005, metersPerSecond: -1, now: Double(second))
            XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: Double(second)).speed, .unknown, "\(second) s")
        }
    }

    func testWithoutARouteTheBandGetsSpeedAndLimitButNoTurnAndNoTrip() {
        var ride = RideDisplay()
        ride.roam(at: route.points[0], metersPerSecond: 10, settings: settings, now: 0, secondsSince1970: 1_000)
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 0),
            BandHUD(view: .map, keepsScreenOn: true, signSize: 80, speed: .kilometersPerHour(36), limit: 50, isRoadSign: true, isFree: true))
        XCTAssertEqual(ride.hud(settings: settings, status: .navigating, now: 6).speed, .unknown)
    }

    func testTooFastWithoutARouteVibratesToo() {
        var ride = RideDisplay()
        for second in 0...3 {
            ride.roam(at: route.points[0], metersPerSecond: 16, settings: settings, now: Double(second), secondsSince1970: 1_000)
        }
        let hud = ride.hud(settings: settings, status: .navigating, now: 3)
        XCTAssertTrue(hud.isOverLimit)
        XCTAssertEqual(hud.buzz?.pattern, .speed)
    }

    func testARideAfterDrivingWithoutARouteHasTurnAndTripAgain() {
        var ride = RideDisplay()
        ride.roam(at: route.points[0], metersPerSecond: 8, settings: settings, now: 0, secondsSince1970: 1_000)
        follow(&ride, latitude: 10.0083, metersPerSecond: 8, now: 7)
        var hud = ride.hud(settings: settings, status: .navigating, now: 7)
        XCTAssertFalse(hud.isFree)
        XCTAssertFalse(hud.trip.isEmpty)
        XCTAssertEqual(hud.buzz?.pattern, .turn)

        ride.roam(at: route.points[0], metersPerSecond: 8, settings: settings, now: 8, secondsSince1970: 1_000)
        hud = ride.hud(settings: settings, status: .navigating, now: 8)
        XCTAssertTrue(hud.isFree)
        XCTAssertEqual(hud.trip, "", "The rest of a trip that is over says nothing")
        XCTAssertNil(hud.buzz, "The warning of a turn does not survive its route")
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
                location: GeoPoint(latitude: latitude, longitude: 106), metersPerSecond: 11, settings: settings, now: now,
                secondsSince1970: 1_766_700_000 + now)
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
        follow(&ride, latitude: 10.001, metersPerSecond: -1, now: 6)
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

    /// As in the ride log of 26 December 2026: four turns in a row have distances, but all the same place on the line.
    func testEveryTurnIsWarnedOfWhenTheProviderGivesSeveralStepsTheSamePlace() {
        XCTAssertEqual(warnings(on: crowded, from: 0, to: 1_000), ["left 500", "right 560", "left 690", "right 755"])
    }

    func testANewRouteToTheSameTurnDoesNotWarnAgainButItsNeighbourDoes() {
        // The rider is told of the left turn at 500 m, then gets a new route from 330 m on.
        let shorter = route(steps: [(0, 170), (-2, 60), (2, 130), (-2, 65), (2, 1_245), (4, 0)], from: 330)
        XCTAssertEqual(warnings(on: crowded, from: 0, to: 330, then: shorter, to: 1_000), ["left 500", "right 560", "left 690", "right 755"])
    }

    private var crowded: RoutePlan { route(steps: [(0, 500), (-2, 60), (2, 130), (-2, 65), (2, 1_245), (4, 0)], from: 0) }

    /// A line to the north. As the provider does, all short steps get the place where the first of them begins.
    private func route(steps: [(sign: Int, meters: Double)], from start: Double) -> RoutePlan {
        let total = steps.reduce(0) { $0 + $1.meters }
        let places = [0, steps[0].meters, total].map { GeoPoint(latitude: 10 + (start + $0) / 111_195, longitude: 106) }
        return RoutePlan(points: places, instructions: steps.enumerated().map { index, step in
            RouteInstruction(distanceMeters: step.meters, headingDegrees: 0, sign: step.sign,
                interval: index == 0 ? 0...1 : step.meters > 1_000 ? 1...2 : step.sign == 4 ? 2...2 : 1...1, streetName: "\(index)")
        }, distanceMeters: total, durationSeconds: 300)
    }

    /// Rides at 8 m/s and names each warning by the turn ahead, with its distance from the start.
    private func warnings(on first: RoutePlan, from start: Double, to change: Double,
                          then second: RoutePlan? = nil, to end: Double? = nil) -> [String] {
        var ride = RideDisplay(), tracker = RouteProgressTracker(), result: [String] = [], now = 0.0
        for (plan, range) in [(first, stride(from: start, to: change, by: 8))] + (second.map { [($0, stride(from: change, to: end ?? change, by: 8))] } ?? []) {
            tracker = RouteProgressTracker()
            for meters in range {
                now += 1
                let place = GeoPoint(latitude: 10 + meters / 111_195, longitude: 106)
                let progress = tracker.update(route: plan, location: place, horizontalAccuracyMeters: 5)
                let selection = GuidancePresentationPolicy.select(route: plan, progress: progress, horizontalAccuracyMeters: 5)
                ride.follow(route: plan, progress: progress, selection: selection, location: place, metersPerSecond: 8, settings: settings, now: now, secondsSince1970: 1_766_700_000 + now)
                guard let buzz = ride.hud(settings: settings, status: .navigating, now: now).buzz, let selection else { continue }
                let next = GuidancePresentationPolicy.turn(route: plan, from: selection)
                result.append("\(next.instruction.maneuver.rawValue) \(Int((meters + next.distanceMeters).rounded()))")
                ride.delivered(buzz, now: now)
            }
        }
        return result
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
            location: accuracy <= 25 ? point : nil, metersPerSecond: metersPerSecond, settings: settings ?? self.settings, now: now, secondsSince1970: 1_766_700_000 + now)
    }
}
