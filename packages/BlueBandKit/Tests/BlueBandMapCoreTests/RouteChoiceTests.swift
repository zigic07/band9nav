import XCTest
@testable import BlueBandMapCore

final class RouteChoiceTests: XCTestCase {
    /// Metres to the east and to the north of a made-up place.
    private func place(_ east: Double, _ north: Double) -> GeoPoint {
        GeoPoint(latitude: 10 + north / 111_132, longitude: 106 + east / (111_320 * cos(10 * .pi / 180)))
    }

    private func route(_ places: [(Double, Double)], meters: Double? = nil, hasSteps: Bool = true) -> RoutePlan {
        let points = places.map { place($0.0, $0.1) }
        let length = zip(places, places.dropFirst()).reduce(0.0) { $0 + hypot($1.1.0 - $1.0.0, $1.1.1 - $1.0.1) }
        return RoutePlan(points: points, instructions: hasSteps ? [
            RouteInstruction(distanceMeters: length, headingDegrees: 0, sign: 0, interval: 0...(points.count - 1), streetName: "Phố"),
        ] : [], distanceMeters: meters ?? length)
    }

    private func distance(from place: GeoPoint, to route: RoutePlan) -> Double {
        zip(route.points, route.points.dropFirst())
            .map { RouteProgressTracker.distanceToSegment(place, $0, $1, from: 0).distance }.min() ?? .infinity
    }

    /// Straight on along the avenue, or one block to the east.
    private var avenue: RoutePlan { route([(0, 0), (0, 2_000)]) }
    private var detour: RoutePlan { route([(0, 0), (400, 0), (400, 2_000), (0, 2_000)]) }

    // MARK: - Coordinates as text

    func testCoordinatesAreReadAsMapAppsCopyThem() {
        for text in ["10.5, 106.25", "10.5,106.25", " (10.5, 106.25)\n", "10.5 106.25", "10,5; 106,25", "10,5 106,25", "10,5, 106,25"] {
            XCTAssertEqual(GeoPoint(text: text), GeoPoint(latitude: 10.5, longitude: 106.25), text)
        }
        for text in ["", "10.5", "91, 106", "10, 181", "Chợ Bến Thành, Quận 1", "10.5, 106.25, 7", "nan, 106", "10,5"] {
            if text == "10,5" { XCTAssertEqual(GeoPoint(text: text), GeoPoint(latitude: 10, longitude: 5)) } else { XCTAssertNil(GeoPoint(text: text), text) }
        }
    }

    // MARK: - The list

    func testTheListHasEachRoadOnceAndAtMostThree() {
        let routes = RouteChoice.listed([detour, avenue, detour, route([(0, 0), (-300, 0), (0, 2_000)]), route([(0, 0), (900, 900), (0, 2_000)])])
        XCTAssertEqual(routes.count, 3)
        XCTAssertEqual(routes[0], detour, "The order of the provider stays")
        XCTAssertEqual(routes[1], avenue)
    }

    func testARouteWithoutStepsIsLeftOutUnlessThereIsNoOther() {
        let bare = route([(0, 0), (0, 2_000)], hasSteps: false)
        XCTAssertEqual(RouteChoice.listed([bare, detour]), [detour])
        XCTAssertEqual(RouteChoice.listed([bare]), [bare])
        XCTAssertEqual(RouteChoice.listed([]), [])
    }

    // MARK: - The offer

    private func offer(picked: Int = 1, at loaded: Double = 100) throws -> RouteOffer {
        var offer = try XCTUnwrap(RouteOffer(routes: [detour, avenue], origin: place(0, 0), destination: place(0, 2_000),
                                             vehicle: .motorcycle, loadedAt: loaded))
        XCTAssertEqual(offer.pickedIndex, 1, "The shortest one, as without a choice")
        offer.pick(picked)
        return offer
    }

    func testARideTakesThePickedRouteOfAFreshOffer() throws {
        let offer = try offer(picked: 0)
        XCTAssertEqual(offer.picked, detour)
        XCTAssertNil(offer.refusal(destination: place(0, 2_000), vehicle: .motorcycle, location: place(0, 39), metersPerSecond: 0, courseDegrees: -1, now: 399))
    }

    /// Where the time of a route is written on the map.
    func testTheTimeIsWrittenWhereARouteIsAloneOnItsRoad() throws {
        let first = route([(0, 0), (0, 500), (0, 2_000), (0, 3_000)]), second = route([(0, 0), (0, 500), (600, 500), (600, 2_500), (0, 2_500), (0, 3_000)])
        let offer = try XCTUnwrap(RouteOffer(routes: [first, second], origin: place(0, 0), destination: place(0, 3_000),
                                             vehicle: .motorcycle, loadedAt: 0))
        XCTAssertEqual(offer.labelPlaces.count, 2)
        for (index, label) in offer.labelPlaces.enumerated() {
            let own = distance(from: label, to: offer.routes[index]), other = distance(from: label, to: offer.routes[1 - index])
            XCTAssertLessThan(own, 2, "on its own road")
            XCTAssertGreaterThan(other, 500, "and far from the other one")
        }
    }

    func testTheTimeOfASingleRouteIsWrittenInItsMiddle() throws {
        let offer = try XCTUnwrap(RouteOffer(routes: [avenue], origin: place(0, 0), destination: place(0, 2_000), vehicle: .car, loadedAt: 0))
        XCTAssertLessThan(GuidancePresentationPolicy.meters(offer.labelPlaces[0], place(0, 1_000)), 40)
    }

    func testAnOfferForAnotherRideIsNotUsed() throws {
        let offer = try offer()
        func refusal(destination: GeoPoint? = nil, vehicle: RouteVehicle = .motorcycle, at location: GeoPoint? = nil,
                     speed: Double = 0, course: Double = -1, now: Double = 110) -> RouteOffer.Refusal? {
            offer.refusal(destination: destination ?? place(0, 2_000), vehicle: vehicle, location: location ?? place(0, 0),
                          metersPerSecond: speed, courseDegrees: course, now: now)
        }
        XCTAssertNil(refusal())
        XCTAssertEqual(refusal(destination: place(0, 2_100)), .destination)
        XCTAssertEqual(refusal(vehicle: .car), .vehicle)
        XCTAssertEqual(refusal(now: 401), .age)
        XCTAssertEqual(refusal(at: place(41, 0)), .place)
        XCTAssertEqual(refusal(speed: 5, course: 180), .direction, "The bike already drives away from the first road")
        XCTAssertNil(refusal(speed: 5, course: 20))
        XCTAssertNil(refusal(speed: 0.5, course: 180), "A bike that stands has no direction")
    }

    func testOnlyAListedRouteCanBePicked() throws {
        var offer = try offer()
        offer.pick(7)
        XCTAssertEqual(offer.pickedIndex, 1)
        XCTAssertNil(RouteOffer(routes: [], origin: place(0, 0), destination: place(0, 1), vehicle: .car, loadedAt: 0))
    }

    // MARK: - A new route on the way

    func testANewRouteStaysOnTheRoadThatTheRiderPicked() {
        // The rider missed the turn into the detour by 100 m.
        let back = route([(0, 100), (400, 100), (400, 2_000), (0, 2_000)]), straight = route([(0, 100), (0, 2_000)])
        var tracker = RouteProgressTracker()
        let progress = tracker.update(route: detour, location: place(0, 0), horizontalAccuracyMeters: 5)
        XCTAssertEqual(RouteChoice.replacement(for: detour, after: progress, among: [straight, back]), back)
        XCTAssertEqual(RouteChoice.replacement(for: avenue, after: progress, among: [back, straight]), straight)
    }

    func testWithoutThePickedRoadTheShortestRouteIsTaken() {
        let straight = route([(0, 100), (0, 2_000)]), far = route([(0, 100), (-900, 1_000), (0, 2_000)])
        XCTAssertEqual(RouteChoice.replacement(for: detour, after: nil, among: [far, straight]), straight)
    }

    func testThePickedRoadIsGivenUpWhenItBecameALongWayRound() {
        let straight = route([(0, 100), (0, 2_000)])
        let round = route([(0, 100), (0, -1_200), (400, -1_200), (400, 2_000), (0, 2_000)])
        XCTAssertEqual(RouteChoice.replacement(for: detour, after: nil, among: [straight, round]), straight)
        XCTAssertNil(RouteChoice.replacement(for: detour, after: nil, among: []))
    }

    func testOnlyTheRestOfThePickedRoadCounts() {
        // Near the end the detour comes back to the avenue: the first 2,000 m no longer matter.
        let picked = route([(0, 0), (400, 0), (400, 2_000), (0, 2_000), (0, 4_000)])
        var tracker = RouteProgressTracker()
        for north in stride(from: 0.0, through: 2_000, by: 50) {
            _ = tracker.update(route: picked, location: place(400, north), horizontalAccuracyMeters: 5)
        }
        let progress = tracker.update(route: picked, location: place(0, 2_050), horizontalAccuracyMeters: 5)
        let onward = route([(0, 2_050), (0, 4_000)]), other = route([(0, 2_050), (-500, 2_050), (-500, 4_000), (0, 4_000)])
        XCTAssertEqual(RouteChoice.replacement(for: picked, after: progress, among: [other, onward]), onward)
    }

    // MARK: - No route at all

    func testAPlaceWithoutARouteCountsAsMatched() {
        let progress = RouteProgress.free(at: place(3, 4))
        XCTAssertEqual(progress.matchedLocation, place(3, 4))
        XCTAssertEqual(progress.status, .navigating)
        XCTAssertFalse(progress.shouldReroute)
        XCTAssertEqual(progress.distanceFromRouteMeters, 0)
    }
}
