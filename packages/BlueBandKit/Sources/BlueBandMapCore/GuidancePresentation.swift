import Foundation

public struct GuidanceSelection: Equatable, Sendable {
    public let instructionIndex: Int
    public let instruction: RouteInstruction
    public let maneuverPointIndex: Int
    public let distanceMeters: Double
}

public struct RouteOverlayGeometry: Equatable, Sendable {
    public let subdued: [GeoPoint]
    public let traveled: [GeoPoint]
    public let active: [GeoPoint]
    public let context: [GeoPoint]

    public init(subdued: [GeoPoint], traveled: [GeoPoint], active: [GeoPoint], context: [GeoPoint]) {
        self.subdued = subdued
        self.traveled = traveled
        self.active = active
        self.context = context
    }

    public static func make(
        route: RoutePlan,
        progress: RouteProgress,
        selection: GuidanceSelection
    ) -> Self {
        let segment = min(progress.matchedSegmentIndex, route.points.count - 2)
        let matched = progress.matchedLocation ?? route.points[segment]
        let traveled = Array(route.points.prefix(segment + 1)) + [matched]
        let active = [matched] + Array(route.points.dropFirst(segment + 1))
        return Self(subdued: route.points, traveled: traveled, active: active, context: [])
    }

    private static func meters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let latitude = (a.latitude + b.latitude) / 2 * .pi / 180
        return hypot((b.longitude - a.longitude) * 111_320 * cos(latitude), (b.latitude - a.latitude) * 111_132)
    }
}

public enum GuidancePresentationPolicy {
    public static func markerLocation(progress: RouteProgress, rawLocation: GeoPoint) -> GeoPoint {
        progress.shouldReroute ? rawLocation : (progress.matchedLocation ?? rawLocation)
    }

    public static func select(
        route: RoutePlan,
        progress: RouteProgress,
        horizontalAccuracyMeters _: Double
    ) -> GuidanceSelection? {
        guard !route.instructions.isEmpty, route.points.count >= 2 else { return nil }
        if let selection = distanceSelection(route: route, progress: progress) { return selection }
        let index = route.instructions.firstIndex {
            $0.interval.upperBound > progress.matchedSegmentIndex
        } ?? route.instructions.count - 1
        let maneuverPointIndex = min(route.instructions[index].interval.upperBound, route.points.count - 1)
        let actionIndex = min(index + 1, route.instructions.count - 1)
        return GuidanceSelection(
            instructionIndex: actionIndex,
            instruction: route.instructions[actionIndex],
            maneuverPointIndex: maneuverPointIndex,
            distanceMeters: distance(to: maneuverPointIndex, route: route, progress: progress)
        )
    }

    /// The turn to show and to warn of. Going straight on, for example where the road only changes its name,
    /// needs neither; the turn behind it does, and may follow a few metres later.
    public static func turn(route: RoutePlan, from selection: GuidanceSelection) -> GuidanceSelection {
        let ahead = route.instructions[selection.instructionIndex...]
        guard let target = ahead.firstIndex(where: { $0.maneuver != .straight }), target > selection.instructionIndex else { return selection }
        return GuidanceSelection(
            instructionIndex: target,
            instruction: route.instructions[target],
            maneuverPointIndex: min(route.instructions[target - 1].interval.upperBound, route.points.count - 1),
            distanceMeters: route.instructions[selection.instructionIndex..<target].reduce(selection.distanceMeters) { $0 + $1.distanceMeters }
        )
    }

    /// Where a step begins, by its distance along the route. The provider's own place can be the same for several steps.
    public static func place(ofStep index: Int, on route: RoutePlan) -> GeoPoint? {
        let total = route.instructions.reduce(0.0) { $0 + $1.distanceMeters }
        let lengths = zip(route.points, route.points.dropFirst()).map { meters($0, $1) }
        guard route.instructions.indices.contains(index), total > 0, let first = route.points.first else { return nil }
        var rest = route.instructions[..<index].reduce(0.0) { $0 + $1.distanceMeters } / total * lengths.reduce(0, +)
        for (segment, length) in lengths.enumerated() {
            if rest <= length, length > 0 {
                let from = route.points[segment], to = route.points[segment + 1], share = rest / length
                return GeoPoint(latitude: from.latitude + (to.latitude - from.latitude) * share,
                                longitude: from.longitude + (to.longitude - from.longitude) * share)
            }
            rest -= length
        }
        return route.points.last ?? first
    }

    private static func distanceSelection(route: RoutePlan, progress: RouteProgress) -> GuidanceSelection? {
        let instructionTotal = route.instructions.reduce(0.0) { $0 + $1.distanceMeters }
        guard let share = traveledShare(route: route, progress: progress), instructionTotal > 0 else { return nil }
        let instructionTraveled = min(instructionTotal, share * instructionTotal)

        var boundary = 0.0
        var currentIndex = route.instructions.count - 1
        var remaining = 0.0
        for (index, instruction) in route.instructions.enumerated() {
            boundary += instruction.distanceMeters
            if instructionTraveled < boundary - 0.5 || index == route.instructions.count - 1 {
                currentIndex = index
                remaining = max(0, boundary - instructionTraveled)
                break
            }
        }
        let actionIndex = min(currentIndex + 1, route.instructions.count - 1)
        return GuidanceSelection(
            instructionIndex: actionIndex,
            instruction: route.instructions[actionIndex],
            maneuverPointIndex: min(route.instructions[currentIndex].interval.upperBound, route.points.count - 1),
            distanceMeters: remaining
        )
    }

    /// What is left of the route in the provider's own distance and time.
    public static func remaining(route: RoutePlan, progress: RouteProgress) -> (meters: Double, seconds: Double?) {
        let share = max(0, 1 - (traveledShare(route: route, progress: progress) ?? 0))
        return (route.distanceMeters * share, route.durationSeconds.map { $0 * share })
    }

    private static func traveledShare(route: RoutePlan, progress: RouteProgress) -> Double? {
        guard route.points.count >= 2 else { return nil }
        let total = zip(route.points, route.points.dropFirst()).reduce(0.0) { $0 + meters($1.0, $1.1) }
        guard total > 0 else { return nil }
        let segment = min(progress.matchedSegmentIndex, route.points.count - 2)
        var traveled = 0.0
        if segment > 0 {
            for index in 0..<segment { traveled += meters(route.points[index], route.points[index + 1]) }
        }
        traveled += meters(route.points[segment], route.points[segment + 1]) * min(1, max(0, progress.matchedFraction))
        return traveled / total
    }

    public static func routeBearing(route: RoutePlan, progress: RouteProgress) -> Double {
        stationaryBearing(route: route, progress: progress, selection: nil)
    }

    public static func forwardPoint(
        route: RoutePlan,
        progress: RouteProgress,
        selection: GuidanceSelection?
    ) -> GeoPoint? {
        guard route.points.count >= 2 else { return nil }
        let startIndex = min(progress.matchedSegmentIndex, route.points.count - 2)
        let origin = progress.matchedLocation ?? route.points[startIndex]
        if let selection {
            let maneuverIndex = min(selection.maneuverPointIndex, route.points.count - 1)
            let maneuver = route.points[maneuverIndex]
            if meters(origin, maneuver) > 0.5 { return maneuver }
        }
        return route.points[(startIndex + 1)...].first { meters(origin, $0) > 0.5 }
    }

    public static func stationaryBearing(
        route: RoutePlan,
        progress: RouteProgress,
        selection _: GuidanceSelection?
    ) -> Double {
        guard route.points.count >= 2 else { return 0 }
        let startIndex = min(progress.matchedSegmentIndex, route.points.count - 2)
        let origin = progress.matchedLocation ?? route.points[startIndex]
        guard let forward = forwardPoint(route: route, progress: progress, selection: nil) else { return 0 }
        return bearing(origin, forward)
    }

    private static func distance(to target: Int, route: RoutePlan, progress: RouteProgress) -> Double {
        let segment = min(progress.matchedSegmentIndex, route.points.count - 2)
        guard target > segment else { return 0 }
        let matched = progress.matchedLocation ?? route.points[segment]
        var result = meters(matched, route.points[segment + 1])
        if segment + 1 < target {
            for index in (segment + 1)..<target { result += meters(route.points[index], route.points[index + 1]) }
        }
        return result
    }

    private static func bearing(_ from: GeoPoint, _ to: GeoPoint) -> Double {
        let radians = Double.pi / 180
        let latitude1 = from.latitude * radians, latitude2 = to.latitude * radians
        let longitude = (to.longitude - from.longitude) * radians
        let y = sin(longitude) * cos(latitude2)
        let x = cos(latitude1) * sin(latitude2) - sin(latitude1) * cos(latitude2) * cos(longitude)
        let degrees = atan2(y, x) / radians
        return degrees < 0 ? degrees + 360 : degrees
    }

    static func meters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let latitude = (a.latitude + b.latitude) / 2 * .pi / 180
        return hypot((b.longitude - a.longitude) * 111_320 * cos(latitude), (b.latitude - a.latitude) * 111_132)
    }
}

public enum GuidanceBearingSource: String, Equatable, Sendable { case route, course }

public struct GuidanceBearingDecision: Equatable, Sendable {
    public let bearingDegrees: Double
    public let source: GuidanceBearingSource
    public let deltaDegrees: Double
    public let shouldRefresh: Bool
}

public struct GuidanceBearingPolicy: Sendable {
    private var eligibleFixes = 0
    private var ineligibleFixes = 0
    private var usesCourse = false
    private var lastCourse = 0.0

    public init() {}

    public mutating func update(
        horizontalAccuracyMeters: Double,
        speedMetersPerSecond: Double,
        courseDegrees: Double,
        routeBearingDegrees: Double,
        confirmedBearingDegrees: Double,
        secondsSinceRefresh: Double
    ) -> GuidanceBearingDecision {
        let eligible = horizontalAccuracyMeters.isFinite && horizontalAccuracyMeters >= 0 && horizontalAccuracyMeters <= 25 &&
            speedMetersPerSecond.isFinite && speedMetersPerSecond >= 1 &&
            courseDegrees.isFinite && (0...360).contains(courseDegrees)
        if eligible {
            eligibleFixes += 1
            ineligibleFixes = 0
            lastCourse = courseDegrees
            if eligibleFixes >= 2 { usesCourse = true }
        } else {
            eligibleFixes = 0
            ineligibleFixes += 1
            if ineligibleFixes >= 3 { usesCourse = false }
        }
        let preferred = usesCourse ? lastCourse : routeBearingDegrees
        return GuidanceBearingDecision(
            bearingDegrees: preferred,
            source: usesCourse ? .course : .route,
            deltaDegrees: Self.angularDifference(preferred, confirmedBearingDegrees),
            shouldRefresh: Self.shouldRefresh(
                preferred: preferred,
                confirmed: confirmedBearingDegrees,
                secondsSinceRefresh: secondsSinceRefresh
            )
        )
    }

    public static func angularDifference(_ first: Double, _ second: Double) -> Double {
        let difference = abs(first - second).truncatingRemainder(dividingBy: 360)
        return min(difference, 360 - difference)
    }

    public static func shouldRefresh(preferred: Double, confirmed: Double, secondsSinceRefresh: Double) -> Bool {
        angularDifference(preferred, confirmed) >= 30 && secondsSinceRefresh >= 1
    }
}
