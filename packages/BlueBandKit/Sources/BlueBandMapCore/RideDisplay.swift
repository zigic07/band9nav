import Foundation

/// The rider's side of the Band display, kept current fix by fix: speed, warnings and the rest of the trip.
public struct RideDisplay: Sendable {
    /// Without a fix for this long the speed is no longer known.
    static let freshSeconds = 5.0
    /// A vibration that the Band gets later than this no longer belongs to what happens on the road.
    static let buzzSeconds = 10.0

    private var alerts = RideAlerts()
    private var numbers = BandBuzzNumbers()
    private var speed: Int?
    private var fixAt = -Double.infinity
    private var trip = ""
    private var buzz: (BandBuzz, until: Double)?
    private var route: RoutePlan?

    public init() {}

    /// - Parameter now: Seconds of a clock that never goes back.
    public mutating func follow(
        route: RoutePlan,
        progress: RouteProgress,
        selection: GuidanceSelection?,
        metersPerSecond: Double,
        settings: BandDisplaySettings,
        now: Double,
        secondsSince1970: Double
    ) {
        if now - fixAt > Self.freshSeconds { _ = alerts.update(speed: nil, turn: nil, settings: settings.alerts, now: now) }
        if self.route != route { alerts.routeChanged() }
        self.route = route
        speed = RideSpeed.kilometersPerHour(metersPerSecond: metersPerSecond, correction: settings.speedCorrection)
        fixAt = now
        let rest = GuidancePresentationPolicy.remaining(route: route, progress: progress)
        trip = RideTrip.text(remainingMeters: rest.meters, remainingSeconds: rest.seconds)

        var turn: RideAlerts.Turn?
        if progress.status == .navigating, !progress.shouldReroute,
           let next = selection.map({ GuidancePresentationPolicy.turn(route: route, from: $0) }),
           route.points.indices.contains(next.maneuverPointIndex) {
            turn = RideAlerts.Turn(maneuver: next.instruction.maneuver, point: route.points[next.maneuverPointIndex],
                                   pointIndex: next.maneuverPointIndex, distanceMeters: next.distanceMeters)
        }
        let isWaiting = buzz.map { now <= $0.until } ?? false
        guard let alert = alerts.update(speed: speed, turn: turn, settings: settings.alerts, now: now, isWaiting: isWaiting) else { return }
        buzz = (BandBuzz(id: numbers.next(secondsSince1970: secondsSince1970), pattern: alert == .turn ? .turn : .speed),
                until: now + Self.buzzSeconds)
    }

    /// The Band has this one; it would play it only once anyway.
    public mutating func delivered(_ delivered: BandBuzz, now: Double) {
        guard buzz?.0 == delivered else { return }
        buzz = nil
        alerts.vibrated(now: now)
    }

    /// A vibration that the owner asked for. It counts on with the others, or the page could take it for an old one.
    public mutating func trial(_ pattern: BandBuzz.Pattern, secondsSince1970: Double) -> BandBuzz {
        BandBuzz(id: numbers.next(secondsSince1970: secondsSince1970), pattern: pattern)
    }

    public func hud(settings: BandDisplaySettings, status: NavigationStatus, now: Double) -> BandHUD {
        let known = now - fixAt <= Self.freshSeconds ? speed : nil
        return BandHUD(
            view: settings.view,
            keepsScreenOn: settings.keepsScreenOn,
            signSize: settings.signSize.pixels,
            speed: !settings.showsSpeed ? .hidden : known.map { .kilometersPerHour($0) } ?? .unknown,
            limit: settings.showsLimit ? settings.speedLimit : nil,
            isOverLimit: known != nil && alerts.isOverLimit,
            trip: settings.showsTrip && status != .arrived ? trip : "",
            buzz: buzz.flatMap { now <= $0.until ? $0.0 : nil }
        )
    }
}
