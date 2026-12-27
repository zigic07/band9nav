import XCTest
@testable import BlueBandMapCore

final class VietmapRouteTests: XCTestCase {
    func testFrozenPlaybackShapeSurvivesParserThroughPreviewAndLiveUpdate() throws {
        // Same E5 deltas translated to (0,0): a literal, non-secret independent replay vector.
        let body = Data(#"{"code":"OK","paths":[{"distance":465,"points_encoded":true,"points":"??kGrAcKzBEIIEICK@KBIJCL@NqBnAsFfE","instructions":[{"distance":465,"heading":0,"sign":6,"interval":[0,11],"street_name":"Circle","text":"Tại vòng xoay, rẽ lối rẽ 2 vào đường Circle"}]}]}"#.utf8)
        let route = try VietmapRouteClient.parse(body), instruction = try XCTUnwrap(route.instructions.first)
        XCTAssertEqual(instruction.roundaboutDirection, .straight)
        XCTAssertEqual(instruction.roundaboutExit, 2)
        let preview = try RenderNavigationPreview(maneuver: .roundabout, distanceMeters: 80, street: "Circle",
            x: 96, y: 353, headingBucket: 0, destinationMode: .hidden, destinationX: 0, destinationY: 0,
            roundaboutExit: instruction.roundaboutExit, roundaboutDirection: instruction.roundaboutDirection)
        let live = try NavigationUpdate(scene: "scene-1", seq: 1, x: 96, y: 353, maneuver: .roundabout,
            distanceMeters: 80, street: "Circle", status: .navigating,
            roundaboutExit: instruction.roundaboutExit, roundaboutDirection: instruction.roundaboutDirection)
        XCTAssertEqual(preview.jsonBody()["roundaboutDirection"], .string("straight"))
        XCTAssertEqual(live.jsonBody()["roundaboutDirection"], .string("straight"))
    }

    func testFrozenPlaybackRoundaboutIntervalAlreadyIncludesOutlet() {
        // Translated E5 offsets from the user's frozen playback shape; no raw capture or location.
        let offsets = [(0, 0), (134, -42), (328, -104), (331, -99), (336, -96),
                       (341, -94), (347, -95), (353, -97), (358, -103), (360, -110),
                       (359, -118), (416, -158), (538, -258)]
        let points = offsets.map { GeoPoint(latitude: 20 + Double($0.0) / 100_000,
                                            longitude: 105 + Double($0.1) / 100_000) }
        for end in [10, 11, 12] {
            let route = RoutePlan(points: points, instructions: [
                RouteInstruction(distanceMeters: 465, headingDegrees: 0, sign: 6,
                                 interval: 0...end, streetName: "Circle", roundaboutExit: 2)
            ], distanceMeters: 465)
            XCTAssertEqual(route.instructions[0].roundaboutDirection, .straight, "interval end=\(end)")
        }
    }

    func testRoundaboutGeometrySelectsRelativeExitNotLocalExitTurnOrExitNumber() {
        for (sweep, expected) in [(90, "right"), (180, "straight"), (270, "left"), (360, "uTurn")] {
            for rotation in [0.0, 73, 181, 350] {
                let route = circularRoute(sweep: sweep, rotation: rotation)
                let debug = NavigationDebugFormatter.export(state: "navigating", start: nil, destination: nil,
                    routeDistanceMeters: route.distanceMeters, alternativePathCount: 1,
                    instructions: route.instructions, entries: [])
                XCTAssertTrue(debug.contains("roundaboutDirection=\(expected)"), "sweep=\(sweep), rotation=\(rotation): \(debug)")
                XCTAssertEqual(RoundaboutGeometry.direction(points: route.points,
                    interval: 0...(route.points.count - 1))?.rawValue, expected,
                    "same circle with outlet inside instruction: sweep=\(sweep), rotation=\(rotation)")
            }
        }
    }

    func testTheTravelTimeIsReadWhenItIsPlausible() throws {
        func duration(_ time: String, distance: Int = 1_000) throws -> Double? {
            let body = #"{"code":"OK","paths":[{"distance":\#(distance)\#(time),"points_encoded":true,"points":"??kGrAcKzB","instructions":[]}]}"#
            return try VietmapRouteClient.parse(Data(body.utf8)).durationSeconds
        }
        XCTAssertEqual(try duration(#","time":120000"#), 120, "the provider counts in milliseconds")
        for time in ["", #","time":null"#, #","time":"soon""#, #","time":0"#, #","time":-5"#] {
            XCTAssertNil(try duration(time), "a route without a usable time is still a route: \(time)")
        }
        XCTAssertNil(try duration(#","time":120"#), "a kilometre in 0.12 s: another unit than expected")
        XCTAssertNil(try duration(#","time":7200000"#), "a kilometre in two hours")
    }

    private func circularRoute(sweep: Int, rotation: Double) -> RoutePlan {
        // Independent circle fixture: approach north; CCW circulation; radial outlet.
        // All cases deliberately carry exit=2 and local exit sign=2.
        var xy: [(Double, Double)] = [(0, -120), (0, -20)]
        for angle in stride(from: -75, through: -90 + sweep, by: 15) {
            let radians = Double(angle) * .pi / 180
            xy.append((20 * cos(radians), 20 * sin(radians)))
        }
        let end = Double(-90 + sweep) * .pi / 180
        xy.append((80 * cos(end), 80 * sin(end)))
        let rotation = rotation * .pi / 180
        let points = xy.map { x, y in
            GeoPoint(latitude: 20 + (y * cos(rotation) - x * sin(rotation)) / 111_195,
                     longitude: 105 + (x * cos(rotation) + y * sin(rotation)) / (111_195 * cos(20 * .pi / 180)))
        }
        return RoutePlan(points: points, instructions: [
            RouteInstruction(distanceMeters: 200, headingDegrees: 0, sign: 6,
                             interval: 0...(points.count - 2), streetName: "Circle", roundaboutExit: 2),
            RouteInstruction(distanceMeters: 60, headingDegrees: 0, sign: 2,
                             interval: (points.count - 2)...(points.count - 1), streetName: "Exit")
        ], distanceMeters: 260)
    }

    func testRoundaboutGeometryRejectsMissingOutletStraightAndClockwisePaths() {
        let circle = circularRoute(sweep: 180, rotation: 0)
        let last = circle.points.count - 1
        XCTAssertNil(RoundaboutGeometry.direction(points: Array(circle.points.dropLast()), interval: 0...(last - 1)))
        let straight = (0..<10).map { GeoPoint(latitude: 20 + Double($0) * 0.0001, longitude: 105) }
        XCTAssertNil(RoundaboutGeometry.direction(points: straight, interval: 0...8))
        let mirrored = circle.points.map { GeoPoint(latitude: $0.latitude, longitude: 210 - $0.longitude) }
        XCTAssertNil(RoundaboutGeometry.direction(points: mirrored, interval: 0...(last - 1)))
        var invalid = circle.points
        invalid[4] = GeoPoint(latitude: .nan, longitude: 105)
        XCTAssertNil(RoundaboutGeometry.direction(points: invalid, interval: 0...(last - 1)))
        var duplicated = circle.points
        duplicated.insert(circle.points[4], at: 4)
        XCTAssertEqual(RoundaboutGeometry.direction(points: duplicated, interval: 0...last), .straight)
    }

    func testNguyenKhuyenShapeUsesApproachBeforeArcAndOutletAfterArc() {
        // Independently reconstructed headings/lengths, not a raw provider capture.
        let segments: [(Double, Double)] = [(344, 31), (344, 155), (343, 225),
            (52, 6), (33, 6), (15, 6), (358, 6), (339, 7), (315, 8), (289, 8), (261, 8), (326, 76)]
        var points = [GeoPoint(latitude: 20, longitude: 105)]
        for (heading, meters) in segments {
            let previous = points.last!, angle = heading * .pi / 180
            points.append(GeoPoint(latitude: previous.latitude + meters * cos(angle) / 111_195,
                longitude: previous.longitude + meters * sin(angle) / (111_195 * cos(20 * .pi / 180))))
        }
        XCTAssertEqual(RoundaboutGeometry.direction(points: points, interval: 0...(points.count - 2)), .straight)
    }

    func testProviderRoundaboutExitSurvivesIntoDebugGuidance() throws {
        let body = Data(#"{"code":"OK","paths":[{"distance":465,"points_encoded":true,"points":"????","instructions":[{"distance":465,"heading":0,"sign":6,"interval":[0,1],"street_name":"Nguyễn Khuyến","text":"Tại vòng xoay, rẽ lối rẽ 2 vào đường Nguyễn Khuyến"}]}]}"#.utf8)
        let route = try VietmapRouteClient.parse(body)
        let debug = NavigationDebugFormatter.export(state: "navigating", start: nil, destination: nil,
            routeDistanceMeters: route.distanceMeters, alternativePathCount: 1,
            instructions: route.instructions, entries: [])
        XCTAssertTrue(debug.contains("roundaboutExit=2"), "retain the actual exit; a roundabout sign alone does not mean turn right")
        XCTAssertEqual(route.instructions[0].streetName, "Nguyễn Khuyến")
    }

    func testDecodesGooglePolylineFive() throws {
        XCTAssertEqual(try GooglePolyline5.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@"), [
            GeoPoint(latitude: 38.5, longitude: -120.2),
            GeoPoint(latitude: 40.7, longitude: -120.95),
            GeoPoint(latitude: 43.252, longitude: -126.453),
        ])
    }

    func testParsesBoundedRouteV4ResponseAndManeuvers() throws {
        let body = Data(#"{"code":"OK","paths":[{"distance":2532.6,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":120,"heading":0,"sign":0,"interval":[0,1],"street_name":"Đường A"},{"distance":40,"heading":90,"sign":2,"interval":[1,2],"street_name":"  Đường B\n"},{"distance":0,"heading":0,"sign":4,"interval":[2,2],"street_name":""}]}]}"#.utf8)

        let route = try VietmapRouteClient.parse(body)

        XCTAssertEqual(route.points.count, 3)
        XCTAssertEqual(route.instructions.map(\.maneuver), [.straight, .right, .arrive])
        XCTAssertEqual(route.instructions[1].streetName, "Đường B")
    }

    func testSelectsShortestValidPathWhenProviderReturnsAlternatives() throws {
        let body = Data(#"{"code":"OK","paths":[{"distance":20,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":20,"heading":0,"sign":0,"interval":[0,2],"street_name":"Long"}]},{"distance":10,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":10,"heading":90,"sign":2,"interval":[0,2],"street_name":"Short"}]}]}"#.utf8)

        let route = try VietmapRouteClient.parse(body)

        XCTAssertEqual(route.distanceMeters, 10)
        XCTAssertEqual(route.alternativePathCount, 2)
        XCTAssertEqual(route.instructions.first?.streetName, "Short")
        XCTAssertEqual(route.instructions.first?.maneuver, .right)
    }

    func testKeepsEveryValidPathInTheOrderOfTheProviderForTheRiderToChoose() throws {
        let body = Data(#"{"code":"OK","paths":[{"distance":20,"time":9000,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":20,"heading":0,"sign":0,"interval":[0,2],"street_name":"Long"}]},{"distance":5,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":5,"heading":0,"sign":0,"interval":[0,9],"street_name":"Broken"}]},{"distance":10,"time":4000,"points_encoded":true,"points":"??gE?gEgE","instructions":[{"distance":10,"heading":90,"sign":2,"interval":[0,2],"street_name":"Short"}]}]}"#.utf8)

        let routes = try VietmapRouteClient.routes(in: body)

        XCTAssertEqual(routes.map(\.distanceMeters), [20, 10], "a broken path does not cost the others")
        XCTAssertEqual(routes.map(\.durationSeconds), [9, 4])
        XCTAssertEqual(routes.map(\.alternativePathCount), [3, 3])
        XCTAssertEqual(try VietmapRouteClient.parse(body), routes[1], "without a choice the shortest one is taken, as before")
    }

    func testRejectsInvalidIntervalsAndSelectsShortestOfMultiplePaths() throws {
        let invalidInterval = Data(#"{"code":"OK","paths":[{"distance":1,"points_encoded":true,"points":"????","instructions":[{"distance":1,"heading":0,"sign":0,"interval":[0,9],"street_name":""}]}]}"#.utf8)
        let multiplePaths = Data(#"{"code":"OK","paths":[{"distance":1,"points_encoded":true,"points":"????","instructions":[]},{"distance":1,"points_encoded":true,"points":"????","instructions":[]}]}"#.utf8)

        XCTAssertThrowsError(try VietmapRouteClient.parse(invalidInterval))
        XCTAssertEqual(try VietmapRouteClient.parse(multiplePaths).distanceMeters, 1)
    }

    func testBuildsBoundedMotorcycleRequestWithoutAnnotations() throws {
        let request = try VietmapRouteClient.request(
            origin: GeoPoint(latitude: 10.759157, longitude: 106.675859),
            destination: GeoPoint(latitude: 10.762622, longitude: 106.660172),
            serviceKey: "secret",
            headingDegrees: 45
        )

        XCTAssertEqual(request.method, "GET")
        XCTAssertEqual(request.maximumResponseBytes, 256 * 1_024)
        let query = try XCTUnwrap(URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.filter { $0.name == "vehicle" }.first?.value, "motorcycle")
        XCTAssertEqual(query.filter { $0.name == "points_encoded" }.first?.value, "true")
        XCTAssertFalse(query.contains { $0.name == "annotations" })
        XCTAssertFalse(query.contains { $0.name == "alternative" })
    }

    func testAsksForSeveralRoutesOfACarWithRoomForALongAnswer() throws {
        let request = try VietmapRouteClient.request(
            origin: GeoPoint(latitude: 10.1, longitude: 106.1), destination: GeoPoint(latitude: 10.2, longitude: 106.2),
            serviceKey: "secret", headingDegrees: nil, vehicle: .car, alternatives: true
        )
        let query = try XCTUnwrap(URLComponents(url: request.url, resolvingAgainstBaseURL: false)?.queryItems)
        XCTAssertEqual(query.filter { $0.name == "vehicle" }.map(\.value), ["car"])
        XCTAssertEqual(query.filter { $0.name == "alternative" }.map(\.value), ["true"])
        XCTAssertEqual(request.maximumResponseBytes, 1_024 * 1_024)
    }

    func testTheClientGivesTheRoutesOfOneAnswer() async throws {
        let transport = OneAnswer(body: Data(#"{"code":"OK","paths":[{"distance":20,"points_encoded":true,"points":"??gE?gEgE","instructions":[]},{"distance":10,"points_encoded":true,"points":"??gE?","instructions":[]}]}"#.utf8))
        let routes = try await VietmapRouteClient(transport: transport).routes(
            origin: GeoPoint(latitude: 10, longitude: 106), destination: GeoPoint(latitude: 10.1, longitude: 106), serviceKey: "secret", vehicle: .car)
        XCTAssertEqual(routes.map(\.distanceMeters), [20, 10])
        let url = await transport.lastURL?.absoluteString ?? ""
        XCTAssertTrue(url.contains("alternative=true") && url.contains("vehicle=car"), "The key stays out of this message")
    }

    func testProgressIsMonotonicAndRequestsRerouteAfterThreeGoodOffRouteFixes() throws {
        let route = RoutePlan(
            points: [
                GeoPoint(latitude: 10, longitude: 106),
                GeoPoint(latitude: 10.001, longitude: 106),
                GeoPoint(latitude: 10.002, longitude: 106),
            ],
            instructions: [RouteInstruction(distanceMeters: 200, headingDegrees: 0, sign: 0, interval: 0...2, streetName: "Road")],
            distanceMeters: 222
        )
        var tracker = RouteProgressTracker()
        let onRoute = tracker.update(route: route, location: GeoPoint(latitude: 10.0015, longitude: 106), horizontalAccuracyMeters: 5)
        XCTAssertGreaterThanOrEqual(onRoute.pointIndex, 1)
        XCTAssertEqual(onRoute.matchedSegmentIndex, 1)
        XCTAssertEqual(onRoute.matchedFraction, 0.5, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(onRoute.matchedLocation).longitude, 106, accuracy: 0.000001)

        for _ in 0..<2 {
            XCTAssertFalse(tracker.update(route: route, location: GeoPoint(latitude: 10.0015, longitude: 106.001), horizontalAccuracyMeters: 5).shouldReroute)
        }
        XCTAssertTrue(tracker.update(route: route, location: GeoPoint(latitude: 10.0015, longitude: 106.001), horizontalAccuracyMeters: 5).shouldReroute)

        let older = tracker.update(route: route, location: GeoPoint(latitude: 10.0001, longitude: 106), horizontalAccuracyMeters: 5)
        XCTAssertGreaterThanOrEqual(older.pointIndex, onRoute.pointIndex)
    }

    // MARK: A route that comes back beside itself

    /// 500 m north, a U-turn, and the same road back 8 m further west.
    private let thereAndBack = RoutePlan(
        points: [meters(0, 0), meters(0, 250), meters(0, 500), meters(-8, 500), meters(-8, 250), meters(-8, -300)],
        instructions: [
            RouteInstruction(distanceMeters: 500, headingDegrees: 0, sign: 0, interval: 0...2, streetName: "Road"),
            RouteInstruction(distanceMeters: 808, headingDegrees: 180, sign: -8, interval: 2...5, streetName: "Road"),
            RouteInstruction(distanceMeters: 0, headingDegrees: 180, sign: 4, interval: 5...5, streetName: ""),
        ], distanceMeters: 1_308)

    func testTheWayBackBesideTheRoadIsNotTakenForTheWayThere() {
        var tracker = RouteProgressTracker()
        for north in stride(from: 0.0, through: 440, by: 20) {
            // The fix lies on the other side of the road, right on the way back.
            let progress = tracker.update(route: thereAndBack, location: Self.meters(-8, north), horizontalAccuracyMeters: 8)
            XCTAssertLessThanOrEqual(progress.matchedSegmentIndex, 1, "\(north) m")
            XCTAssertEqual(progress.distanceFromRouteMeters, 8, accuracy: 0.1)
        }
        for north in [495.0, 480, 450, 400, 200] {
            _ = tracker.update(route: thereAndBack, location: Self.meters(-8, north), horizontalAccuracyMeters: 8)
        }
        let back = tracker.update(route: thereAndBack, location: Self.meters(-8, 180), horizontalAccuracyMeters: 8)
        XCTAssertEqual(back.matchedSegmentIndex, 4)
        XCTAssertFalse(back.shouldReroute)
    }

    func testTheWayBackOnTheSameLineIsFoundAfterTheUTurn() {
        let sameLine = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(0, 0)],
            instructions: [], distanceMeters: 1_000)
        var tracker = RouteProgressTracker()
        for north in stride(from: 0.0, through: 500, by: 20) {
            XCTAssertEqual(tracker.update(route: sameLine, location: Self.meters(0, north), horizontalAccuracyMeters: 5).matchedSegmentIndex, 0)
        }
        for north in stride(from: 480.0, through: 440, by: -20) {
            _ = tracker.update(route: sameLine, location: Self.meters(0, north), horizontalAccuracyMeters: 5)
        }
        let back = tracker.update(route: sameLine, location: Self.meters(0, 420), horizontalAccuracyMeters: 5)
        XCTAssertEqual(back.matchedSegmentIndex, 1)
        XCTAssertEqual(back.matchedFraction, 0.16, accuracy: 0.01)
    }

    func testTheMatchNeverGoesBack() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500)], instructions: [], distanceMeters: 500)
        var tracker = RouteProgressTracker()
        _ = tracker.update(route: route, location: Self.meters(0, 200), horizontalAccuracyMeters: 5)
        let behind = tracker.update(route: route, location: Self.meters(3, 190), horizontalAccuracyMeters: 5)
        XCTAssertEqual(behind.matchedFraction, 0.4, accuracy: 0.001)
        XCTAssertFalse(behind.shouldReroute)
        for _ in 0..<2 {
            XCTAssertFalse(tracker.update(route: route, location: Self.meters(0, 150), horizontalAccuracyMeters: 5).shouldReroute)
        }
        XCTAssertTrue(tracker.update(route: route, location: Self.meters(0, 150), horizontalAccuracyMeters: 5).shouldReroute,
                      "a rider who goes back needs another route")
    }

    func testARiderWaitingAtTheLightStaysBeforeTheTurn() throws {
        // 500 m north, right, 120 m east, left. The light is 6 m before the first corner.
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(120, 500), Self.meters(120, 900)],
            instructions: [
                RouteInstruction(distanceMeters: 500, headingDegrees: 0, sign: 0, interval: 0...1, streetName: "A"),
                RouteInstruction(distanceMeters: 120, headingDegrees: 90, sign: 2, interval: 1...2, streetName: "B"),
                RouteInstruction(distanceMeters: 400, headingDegrees: 0, sign: -2, interval: 2...3, streetName: "C"),
                RouteInstruction(distanceMeters: 0, headingDegrees: 0, sign: 4, interval: 3...3, streetName: ""),
            ], distanceMeters: 1_020)
        var tracker = RouteProgressTracker()
        func shown(_ east: Double, _ north: Double, _ speed: Double) throws -> GuidanceSelection {
            let progress = tracker.update(route: route, location: Self.meters(east, north), horizontalAccuracyMeters: 8, metersPerSecond: speed)
            XCTAssertFalse(progress.shouldReroute)
            return try XCTUnwrap(GuidancePresentationPolicy.select(route: route, progress: progress, horizontalAccuracyMeters: 8))
        }
        let arrived = try shown(0, 494, 3)
        XCTAssertEqual(arrived.instructionIndex, 1)
        for drift in [(7.0, 498.0), (9, 503), (-4, 489), (2, 505), (6, 500)] {
            XCTAssertEqual(try shown(drift.0, drift.1, 0.2), arrived, "\(drift)")
        }
        XCTAssertEqual(try shown(12, 500, 4).instructionIndex, 2, "it goes on as soon as the rider does")
        XCTAssertEqual(try shown(40, 500, 0).instructionIndex, 2)
        XCTAssertEqual(try shown(40, 500, 0).distanceMeters, 80, accuracy: 1, "a place far away is no drift")
    }

    /// The rider waits at the side of a wide road, or in a yard, and never on the line of the route.
    func testARiderWaitingBesideTheRoadStaysBeforeTheTurn() {
        let light = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(120, 500), Self.meters(120, 900)],
            instructions: [], distanceMeters: 1_020)
        let yard = RoutePlan(points: [Self.meters(0, 24), Self.meters(0, 50), Self.meters(300, 50)], instructions: [], distanceMeters: 326)
        let waits: [(RoutePlan, [(Double, Double, Double)])] = [
            (light, [(8, 470, 6), (8, 485, 1), (8, 485, 0), (11, 487, 0), (15, 490, 0), (20, 497, 0.4), (8, 485, 0)]),
            (yard, [(20, 24, 0), (22, 27, 0), (25, 30, 0), (28, 36, 0), (22, 26, 0), (10, 24, 1.5), (0, 30, 4), (0, 42, 5)]),
        ]
        for (route, fixes) in waits {
            var tracker = RouteProgressTracker()
            for (east, north, speed) in fixes {
                let progress = tracker.update(route: route, location: Self.meters(east, north), horizontalAccuracyMeters: 10, metersPerSecond: speed)
                XCTAssertEqual(progress.matchedSegmentIndex, 0, "\(east), \(north)")
                XCTAssertFalse(progress.shouldReroute)
            }
        }
    }

    /// Out of a yard the rider crosses to the road at a right angle, for a moment in the direction of the road after the corner.
    func testLeavingAYardBesideTheRoadKeepsTheFirstTurn() {
        for (corner, side) in [(15.0, -1.0), (20, -1), (15, 1), (20, 1)] {
            let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, corner), Self.meters(300 * side, corner), Self.meters(300 * side, 400)],
                instructions: [], distanceMeters: 1_000)
            var tracker = RouteProgressTracker()
            func segment(_ east: Double, _ north: Double, _ speed: Double, _ course: Double) -> Int {
                tracker.update(route: route, location: Self.meters(east, north), horizontalAccuracyMeters: 10,
                    metersPerSecond: speed, courseDegrees: course).matchedSegmentIndex
            }
            let fixes = [(20.0, 0.0, 0.0, -1.0), (20, 0, 0, -1), (19, 0, 1, 270), (16.5, 0, 2.5, 270), (13.5, 0, 3, 270), (10.5, 0, 3, 270),
                (7.5, 0, 3, 270), (4.5, 0, 3, 270), (1.5, 0, 3, 280), (0, 3, 3, 350), (0, 7, 4, 0), (0, corner - 4, 4, 0)]
            for (east, north, speed, course) in fixes {
                XCTAssertEqual(segment(east, north, speed, course), 0, "\(east), \(north), turn after \(corner) m to \(side < 0 ? "the left" : "the right")")
            }
            let after = side < 0 ? 270.0 : 90
            _ = segment(4 * side, corner, 4, after)
            XCTAssertEqual(segment(10 * side, corner, 5, after), 1)
        }
    }

    /// Right, 20 m, left. The course is still that of the first road when the rider is already between the turns.
    func testTheSecondOfTwoCloseTurnsIsNotSkipped() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 300), Self.meters(20, 300), Self.meters(20, 700)],
            instructions: [], distanceMeters: 720)
        var tracker = RouteProgressTracker()
        let fixes = [(3.3, 278.1, 8.7, 359.0), (4.4, 285.6, 9, 4), (3.4, 292.2, 8, 2), (6.3, 296.3, 5.9, 2), (12.2, 296.3, 4.5, 70),
            (18.5, 297.7, 6.3, 87), (22.5, 311.8, 5.4, 360)]
        XCTAssertEqual(fixes.map { east, north, speed, course in
            tracker.update(route: route, location: Self.meters(east, north), horizontalAccuracyMeters: 8,
                metersPerSecond: speed, courseDegrees: course).matchedSegmentIndex
        }, [0, 0, 0, 0, 1, 1, 2])
    }

    /// Rounded points and joined roads leave pieces of a metre or two that lead back.
    func testAKinkInTheLineDoesNotHoldThePositionBack() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 200), Self.meters(0, 198), Self.meters(0, 300), Self.meters(300, 300)],
            instructions: [], distanceMeters: 604)
        var tracker = RouteProgressTracker()
        let segments = [180.0, 189, 198, 207, 216, 225].map { north in
            tracker.update(route: route, location: Self.meters(0, north), horizontalAccuracyMeters: 8,
                metersPerSecond: 9, courseDegrees: 0).matchedSegmentIndex
        }
        XCTAssertEqual(segments.suffix(2), [2, 2])
    }

    func testOneWrongCourseAtSpeedKeepsTheUTurn() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(-12, 500), Self.meters(-12, 0)],
            instructions: [], distanceMeters: 1_012)
        var tracker = RouteProgressTracker()
        for (north, course) in [(427.0, 0.0), (436, 0), (445, 0), (454, 0), (463, 180), (472, 0), (481, 0)] {
            XCTAssertEqual(tracker.update(route: route, location: Self.meters(-6, north), horizontalAccuracyMeters: 8,
                metersPerSecond: 9, courseDegrees: course).matchedSegmentIndex, 0, "\(north) m")
        }
    }

    func testARiderWhoStopsAfterAMissedTurnStillGetsANewRoute() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(300, 500)], instructions: [], distanceMeters: 800)
        var tracker = RouteProgressTracker()
        for (north, speed) in [(480.0, 8.0), (510, 8), (530, 8), (545, 5), (560, 2)] {
            XCTAssertFalse(tracker.update(route: route, location: Self.meters(0, north), horizontalAccuracyMeters: 5, metersPerSecond: speed).shouldReroute)
        }
        let standing = tracker.update(route: route, location: Self.meters(0, 561), horizontalAccuracyMeters: 5, metersPerSecond: 0)
        XCTAssertTrue(standing.shouldReroute)
        XCTAssertEqual(standing.distanceFromRouteMeters, 61, accuracy: 1)
        XCTAssertTrue(tracker.update(route: route, location: Self.meters(1, 561), horizontalAccuracyMeters: 5, metersPerSecond: 0).shouldReroute)
    }

    /// A divided road: 50 m before the U-turn one fix lies on the other side.
    func testTheDirectionOfTheRideKeepsTheUTurn() {
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 500), Self.meters(-15, 500), Self.meters(-15, 350), Self.meters(-300, 350)],
            instructions: [], distanceMeters: 950)
        var tracker = RouteProgressTracker()
        func segment(_ east: Double, _ north: Double, _ speed: Double, _ course: Double) -> Int {
            tracker.update(route: route, location: Self.meters(east, north), horizontalAccuracyMeters: 10,
                metersPerSecond: speed, courseDegrees: course).matchedSegmentIndex
        }
        for (east, north, course) in [(0.0, 320.0, 0.0), (-8, 430, 5), (-11, 441, 350), (-14, 452, 359), (-15, 465, 10), (-2, 473, 0), (0, 490, 0)] {
            XCTAssertEqual(segment(east, north, 11, course), 0, "\(east), \(north)")
        }
        XCTAssertLessThanOrEqual(segment(-8, 503, 2, 270), 1)
        XCTAssertEqual(segment(-15, 480, 6, 180), 2, "the way back")
        XCTAssertEqual(segment(-2, 440, 10, 185), 2, "and a fix on the other side does not matter there either")
    }

    func testAShortcutGoesOnWithTheRouteAheadAndOneBadFixDoesNot() {
        // 1,000 m north, 100 m east, 1,000 m back south. The shortcut leaves the first leg after 100 m.
        let route = RoutePlan(points: [Self.meters(0, 0), Self.meters(0, 1_000), Self.meters(100, 1_000), Self.meters(100, 0)],
            instructions: [], distanceMeters: 2_100)
        var tracker = RouteProgressTracker()
        _ = tracker.update(route: route, location: Self.meters(0, 100), horizontalAccuracyMeters: 5)
        XCTAssertEqual(tracker.update(route: route, location: Self.meters(70, 100), horizontalAccuracyMeters: 25).matchedSegmentIndex, 0)
        XCTAssertEqual(tracker.update(route: route, location: Self.meters(0, 110), horizontalAccuracyMeters: 5).matchedSegmentIndex, 0)
        var progress: RouteProgress?
        for north in [100.0, 90, 80] {
            progress = tracker.update(route: route, location: Self.meters(100, north), horizontalAccuracyMeters: 5)
        }
        XCTAssertEqual(progress?.matchedSegmentIndex, 2)
        XCTAssertEqual(progress?.shouldReroute, false)
    }

    func testAGapInTheFixesGoesOnWithTheRightPartOfTheRoute() {
        let route = RoutePlan(points: (0...20).map { Self.meters(0, Double($0) * 50) }, instructions: [], distanceMeters: 1_000)
        var tracker = RouteProgressTracker()
        _ = tracker.update(route: route, location: Self.meters(0, 20), horizontalAccuracyMeters: 5)
        let after = tracker.update(route: route, location: Self.meters(4, 820), horizontalAccuracyMeters: 5)
        XCTAssertEqual(after.matchedSegmentIndex, 16)
        XCTAssertEqual(after.distanceFromRouteMeters, 4, accuracy: 0.1)
    }

    private static func meters(_ east: Double, _ north: Double) -> GeoPoint {
        GeoPoint(latitude: 10 + north / 111_132, longitude: 106 + east / (111_320 * cos(10 * Double.pi / 180)))
    }

    func testPoorAccuracyKeepsLastProgressAndReportsGPSLow() {
        let route = RoutePlan(
            points: [GeoPoint(latitude: 10, longitude: 106), GeoPoint(latitude: 10.001, longitude: 106)],
            instructions: [],
            distanceMeters: 111
        )
        var tracker = RouteProgressTracker()
        let good = tracker.update(route: route, location: route.points[0], horizontalAccuracyMeters: 5)
        let poor = tracker.update(route: route, location: route.points[1], horizontalAccuracyMeters: 30)
        XCTAssertEqual(poor.pointIndex, good.pointIndex)
        XCTAssertEqual(poor.matchedLocation, good.matchedLocation)
        XCTAssertEqual(poor.status, .gpsLow)
    }

    func testConsecutiveFixesStayOnTheCurrentSegmentPastItsMidpoint() throws {
        let route = RoutePlan(
            points: [
                GeoPoint(latitude: 10, longitude: 106),
                GeoPoint(latitude: 10.001, longitude: 106),
                GeoPoint(latitude: 10.002, longitude: 106),
            ],
            instructions: [],
            distanceMeters: 222
        )
        var tracker = RouteProgressTracker()

        _ = tracker.update(route: route, location: GeoPoint(latitude: 10.0006, longitude: 106), horizontalAccuracyMeters: 5)
        let next = tracker.update(route: route, location: GeoPoint(latitude: 10.0007, longitude: 106), horizontalAccuracyMeters: 5)

        XCTAssertEqual(next.matchedSegmentIndex, 0)
        XCTAssertEqual(next.matchedFraction, 0.7, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(next.matchedLocation).latitude, 10.0007, accuracy: 0.000001)
    }
}

private actor OneAnswer: MapHTTPTransport {
    private let body: Data
    private(set) var lastURL: URL?

    init(body: Data) { self.body = body }

    func execute(_ request: MapHTTPRequest) async throws -> MapHTTPResponse {
        lastURL = request.url
        return MapHTTPResponse(statusCode: 200, headers: ["Content-Type": "application/json"], body: body)
    }
}
