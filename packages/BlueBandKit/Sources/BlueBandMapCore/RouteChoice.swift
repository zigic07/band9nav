import Foundation

/// What the rider drives. The provider has no routes for walking or cycling.
public enum RouteVehicle: String, Codable, CaseIterable, Sendable { case motorcycle, car }

public enum RouteChoice {
    static let listedRoutes = 3
    static let sameRoadMeters = 30.0
    static let sampleMeters = 25.0
    static let maximumSamples = 120
    /// The picked road is kept as long as at least half of its rest is offered...
    static let keptShare = 0.5
    /// ...and it is not longer than the shortest one by more than a quarter, or by more than this on a short way.
    static let extraShare = 0.25
    static let extraMeters = 1_000.0

    /// What the rider can choose from: each road once, and none without steps while another has them.
    static func listed(_ routes: [RoutePlan]) -> [RoutePlan] {
        let usable = routes.contains { !$0.instructions.isEmpty } ? routes.filter { !$0.instructions.isEmpty } : routes
        var result: [RoutePlan] = []
        for route in usable where !result.contains(where: { $0.points == route.points }) && result.count < listedRoutes {
            result.append(route)
        }
        return result
    }

    static func shortest(_ routes: [RoutePlan]) -> Int? {
        routes.indices.min { routes[$0].distanceMeters < routes[$1].distanceMeters }
    }

    /// The way on after a missed turn. The shortest one could lead back to a road that the rider did not want.
    public static func replacement(for picked: RoutePlan, after progress: RouteProgress?, among routes: [RoutePlan]) -> RoutePlan? {
        guard let shortest = shortest(routes).map({ routes[$0] }) else { return nil }
        let rest = samples(of: picked, after: progress)
        let limit = shortest.distanceMeters + max(extraMeters, shortest.distanceMeters * extraShare)
        let best = routes.filter { $0.distanceMeters <= limit }
            .map { (route: $0, share: share(of: rest, on: $0)) }
            .max { $0.share < $1.share }
        guard let best, best.share >= keptShare else { return shortest }
        return best.route
    }

    /// For each route the place where it is the furthest from all others, neither near the start nor near the end.
    static func labelPlaces(_ routes: [RoutePlan]) -> [GeoPoint] {
        let ways = routes.map { samples(of: $0, after: nil) }
        return routes.indices.compactMap { index in
            let way = ways[index], middle = way.count / 2
            guard way.indices.contains(middle) else { return routes[index].points.first }
            let others = ways.indices.filter { $0 != index }.flatMap { ways[$0] }
            let inner = way.indices.filter { abs($0 - middle) * 20 <= way.count * 7 }.sorted { abs($0 - middle) < abs($1 - middle) }
            var best = middle, room = 0.0
            for candidate in inner {
                let distance = others.map { GuidancePresentationPolicy.meters(way[candidate], $0) }.min() ?? 0
                // The one nearer to the middle wins, unless the other is clearly better.
                if distance > room + 1 { best = candidate; room = distance }
            }
            return way[best]
        }
    }

    private static func share(of places: [GeoPoint], on route: RoutePlan) -> Double {
        guard !places.isEmpty else { return 0 }
        let near = places.filter { place in
            zip(route.points, route.points.dropFirst()).contains {
                RouteProgressTracker.distanceToSegment(place, $0, $1, from: 0).distance <= sameRoadMeters
            }
        }
        return Double(near.count) / Double(places.count)
    }

    /// Places at equal distances along the rest of the route.
    private static func samples(of route: RoutePlan, after progress: RouteProgress?) -> [GeoPoint] {
        guard route.points.count >= 2 else { return [] }
        let segment = min(progress?.matchedSegmentIndex ?? 0, route.points.count - 2)
        let rest = [progress?.matchedLocation ?? route.points[segment]] + route.points[(segment + 1)...]
        let lengths = zip(rest, rest.dropFirst()).map { GuidancePresentationPolicy.meters($0, $1) }
        let step = max(sampleMeters, lengths.reduce(0, +) / Double(maximumSamples))
        var result: [GeoPoint] = [], next = 0.0, passed = 0.0
        for (index, length) in lengths.enumerated() {
            while next <= passed + length {
                let share = length > 0 ? (next - passed) / length : 0, from = rest[index], to = rest[index + 1]
                result.append(GeoPoint(latitude: from.latitude + (to.latitude - from.latitude) * share,
                                       longitude: from.longitude + (to.longitude - from.longitude) * share))
                next += step
            }
            passed += length
        }
        return result
    }
}

/// The routes that the rider sees before a ride, and the one that they picked.
public struct RouteOffer: Equatable, Sendable {
    public enum Refusal: String, Sendable { case destination, vehicle, age, place, direction }

    static let freshSeconds = 300.0
    /// From further away the provider could give another first road.
    static let originMeters = 40.0

    public let routes: [RoutePlan]
    public let origin: GeoPoint
    public let destination: GeoPoint
    public let vehicle: RouteVehicle
    /// Where the map writes the travel time of each route.
    public let labelPlaces: [GeoPoint]
    public private(set) var pickedIndex: Int
    private let loadedAt: Double

    public var picked: RoutePlan { routes[pickedIndex] }

    /// - Parameter loadedAt: Seconds of a clock that never goes back.
    public init?(routes: [RoutePlan], origin: GeoPoint, destination: GeoPoint, vehicle: RouteVehicle, loadedAt: Double) {
        guard let shortest = RouteChoice.shortest(routes) else { return nil }
        self.routes = routes
        self.origin = origin
        self.destination = destination
        self.vehicle = vehicle
        self.loadedAt = loadedAt
        labelPlaces = RouteChoice.labelPlaces(routes)
        pickedIndex = shortest
    }

    public mutating func pick(_ index: Int) {
        if routes.indices.contains(index) { pickedIndex = index }
    }

    /// Why a ride that starts here and now needs a new request, nil when the picked route still fits.
    public func refusal(destination: GeoPoint, vehicle: RouteVehicle, location: GeoPoint,
                        metersPerSecond: Double, courseDegrees: Double, now: Double) -> Refusal? {
        guard destination == self.destination else { return .destination }
        guard vehicle == self.vehicle else { return .vehicle }
        guard (0...Self.freshSeconds).contains(now - loadedAt) else { return .age }
        guard GuidancePresentationPolicy.meters(origin, location) <= Self.originMeters else { return .place }
        if metersPerSecond >= RouteProgressTracker.standingMetersPerSecond, (0...360).contains(courseDegrees) {
            let start = GuidancePresentationPolicy.routeBearing(route: picked, progress: .free(at: picked.points[0]))
            let angle = abs(start - courseDegrees).truncatingRemainder(dividingBy: 360)
            guard min(angle, 360 - angle) <= 90 else { return .direction }
        }
        return nil
    }
}
