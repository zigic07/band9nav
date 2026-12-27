import Foundation

/// The rider's side of the Band display, kept current fix by fix: speed, warnings and the rest of the trip.
public struct RideDisplay: Sendable {
    /// Without a fix for this long the speed is no longer known.
    static let freshSeconds = 5.0
    /// iOS gives a bike that stands mostly no speed at all, and only now and then a fix.
    static let standingMeters = 8.0
    static let standingFreshSeconds = 30.0
    /// A vibration that the Band gets later than this no longer belongs to what happens on the road.
    static let buzzSeconds = 10.0

    private var alerts = RideAlerts()
    private var numbers = BandBuzzNumbers()
    private var speed: Int?
    private var speedAt = -Double.infinity
    private var fixAt = -Double.infinity
    private var place: (point: GeoPoint, since: Double)?
    private var isFree = false
    private var trip = ""
    private var buzz: (BandBuzz, until: Double)?
    private var route: RoutePlan?

    public init() {}

    /// - Parameters:
    ///   - location: nil while the place is only roughly known.
    ///   - now: Seconds of a clock that never goes back.
    public mutating func follow(
        route: RoutePlan,
        progress: RouteProgress,
        selection: GuidanceSelection?,
        location: GeoPoint?,
        metersPerSecond: Double,
        settings: BandDisplaySettings,
        now: Double,
        secondsSince1970: Double
    ) {
        measure(metersPerSecond, at: location, settings: settings, now: now)
        if self.route != route { alerts.routeChanged() }
        self.route = route
        isFree = false
        let rest = GuidancePresentationPolicy.remaining(route: route, progress: progress)
        trip = RideTrip.text(remainingMeters: rest.meters, remainingSeconds: rest.seconds)

        var turn: RideAlerts.Turn?
        if progress.status == .navigating, !progress.shouldReroute,
           let next = selection.map({ GuidancePresentationPolicy.turn(route: route, from: $0) }),
           let place = GuidancePresentationPolicy.place(ofStep: next.instructionIndex, on: route) {
            turn = RideAlerts.Turn(maneuver: next.instruction.maneuver, point: place,
                                   step: next.instructionIndex, distanceMeters: next.distanceMeters)
        }
        warn(of: turn, settings: settings, now: now, secondsSince1970: secondsSince1970)
    }

    /// The same without a route: speed and limit only.
    public mutating func roam(at location: GeoPoint?, metersPerSecond: Double, settings: BandDisplaySettings, now: Double, secondsSince1970: Double) {
        measure(metersPerSecond, at: location, settings: settings, now: now)
        if route != nil { alerts.routeChanged() }
        route = nil
        isFree = true
        trip = ""
        if buzz?.0.pattern == .turn { buzz = nil }
        warn(of: nil, settings: settings, now: now, secondsSince1970: secondsSince1970)
    }

    private mutating func measure(_ metersPerSecond: Double, at location: GeoPoint?, settings: BandDisplaySettings, now: Double) {
        if now - fixAt > Self.freshSeconds { _ = alerts.update(speed: nil, turn: nil, settings: settings.alerts, now: now) }
        if let location, let place, GuidancePresentationPolicy.meters(place.point, location) <= Self.standingMeters {
            // Still there.
        } else {
            place = location.map { ($0, now) }
        }
        if let known = RideSpeed.kilometersPerHour(metersPerSecond: metersPerSecond, correction: settings.speedCorrection) {
            speed = known
            speedAt = now
        } else if let place, now - place.since >= Self.freshSeconds {
            speed = 0
            speedAt = now
        } else if now - speedAt > Self.freshSeconds {
            // Not at once: a single fix without a speed must not make the number flicker.
            speed = nil
        }
        fixAt = now
    }

    private mutating func warn(of turn: RideAlerts.Turn?, settings: BandDisplaySettings, now: Double, secondsSince1970: Double) {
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
        let known = now - fixAt <= (speed == 0 ? Self.standingFreshSeconds : Self.freshSeconds) ? speed : nil
        return BandHUD(
            view: settings.view,
            keepsScreenOn: settings.keepsScreenOn,
            signSize: settings.signSize.pixels,
            speed: !settings.showsSpeed ? .hidden : known.map { .kilometersPerHour($0) } ?? .unknown,
            limit: settings.showsLimit ? settings.speedLimit : nil,
            isOverLimit: known != nil && alerts.isOverLimit,
            isRoadSign: settings.showsRoadSign,
            isFree: isFree,
            trip: settings.showsTrip && status != .arrived ? trip : "",
            buzz: buzz.flatMap { now <= $0.until ? $0.0 : nil }
        )
    }
}
