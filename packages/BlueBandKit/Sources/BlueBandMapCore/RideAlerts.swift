import Foundation

/// Decides when the speed on the Band turns red and when the Band vibrates.
public struct RideAlerts: Sendable {
    public enum Alert: Equatable, Sendable { case speed, turn }

    public struct Settings: Equatable, Sendable {
        /// In km/h; nil without a speed warning.
        public var speedLimit: Int?
        public var speedTolerance: Int
        public var speedVibrates: Bool
        /// nil without a vibration before turns.
        public var turnDistanceMeters: Int?

        public init(speedLimit: Int?, speedTolerance: Int, speedVibrates: Bool, turnDistanceMeters: Int?) {
            self.speedLimit = speedLimit
            self.speedTolerance = speedTolerance
            self.speedVibrates = speedVibrates
            self.turnDistanceMeters = turnDistanceMeters
        }
    }

    public struct Turn: Equatable, Sendable {
        public let maneuver: NavigationManeuver
        public let point: GeoPoint
        public let distanceMeters: Double

        public init(maneuver: NavigationManeuver, point: GeoPoint, distanceMeters: Double) {
            self.maneuver = maneuver
            self.point = point
            self.distanceMeters = distanceMeters
        }
    }

    /// Two vibrations closer than this feel like one.
    static let gap = 4.0
    static let excessBeforeVibration = 3.0
    static let gapBetweenSpeedVibrations = 30.0
    /// A new route to the same turn is the same turn for the rider.
    static let sameTurnMeters = 30.0
    static let sameTurnSeconds = 120.0

    public private(set) var isOverLimit = false
    private var overSince: Double?
    private var excessWasReported = false
    private var lastSpeedAlert = -Double.infinity
    private var lastAlert = -Double.infinity
    private var reportedTurn: (turn: Turn, seen: Double)?

    public init() {}

    /// - Parameters:
    ///   - speed: km/h as the Band shows it, nil while it is unknown.
    ///   - turn: The next turn, nil while the position on the route is uncertain.
    ///   - now: Seconds of a clock that never goes back.
    public mutating func update(speed: Int?, turn: Turn?, settings: Settings, now: Double) -> Alert? {
        followSpeed(speed, settings: settings, now: now)
        let dueTurn = turn.flatMap { isDue($0, settings: settings, now: now) ? $0 : nil }
        guard now - lastAlert >= Self.gap else { return nil }
        if let dueTurn {
            reportedTurn = (dueTurn, now)
            lastAlert = now
            return .turn
        }
        if settings.speedVibrates, let overSince, !excessWasReported,
           now - overSince >= Self.excessBeforeVibration, now - lastSpeedAlert >= Self.gapBetweenSpeedVibrations {
            excessWasReported = true
            lastSpeedAlert = now
            lastAlert = now
            return .speed
        }
        return nil
    }

    private mutating func followSpeed(_ speed: Int?, settings: Settings, now: Double) {
        if let speed, let limit = settings.speedLimit {
            // Two km/h less to end it, or the number would flicker around the threshold.
            isOverLimit = speed >= limit + settings.speedTolerance - (isOverLimit ? 2 : 0)
        } else {
            isOverLimit = false
        }
        guard isOverLimit else {
            overSince = nil
            excessWasReported = false
            return
        }
        overSince = overSince ?? now
    }

    private mutating func isDue(_ turn: Turn, settings: Settings, now: Double) -> Bool {
        if let reported = reportedTurn, reported.turn.maneuver == turn.maneuver, now - reported.seen < Self.sameTurnSeconds,
           GuidancePresentationPolicy.meters(reported.turn.point, turn.point) < Self.sameTurnMeters {
            reportedTurn?.seen = now
            return false
        }
        guard let distance = settings.turnDistanceMeters, turn.maneuver != .straight else { return false }
        return turn.distanceMeters <= Double(distance)
    }
}

public enum RideSpeed {
    /// The speed in km/h, or nil while the iPhone does not know it. The rider's correction applies only while moving.
    public static func kilometersPerHour(metersPerSecond: Double, correction: Int) -> Int? {
        guard metersPerSecond.isFinite, metersPerSecond >= 0 else { return nil }
        guard metersPerSecond >= 0.5 else { return 0 }
        return min(299, max(0, Int(min(299, metersPerSecond * 3.6).rounded()) + correction))
    }
}

public enum RideTrip {
    /// The rest of the trip in a few characters, such as "7 phút · 2,4 km" or "1 g 05 · 32 km".
    public static func text(remainingMeters: Double, remainingSeconds: Double?) -> String {
        [remainingSeconds.flatMap(time), distance(remainingMeters)].compactMap { $0 }.joined(separator: " · ")
    }

    private static func time(_ seconds: Double) -> String? {
        guard seconds.isFinite, (0..<360_000).contains(seconds) else { return nil }
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        guard minutes >= 60 else { return "\(minutes) phút" }
        return "\(minutes / 60) g \(minutes % 60 < 10 ? "0" : "")\(minutes % 60)"
    }

    private static func distance(_ meters: Double) -> String? {
        guard meters.isFinite, (0..<100_000_000).contains(meters) else { return nil }
        let tens = Int((meters / 10).rounded())
        guard tens >= 100 else { return "\(tens * 10) m" }
        let hundreds = Int((meters / 100).rounded())
        guard hundreds >= 100 else { return "\(hundreds / 10),\(hundreds % 10) km" }
        return "\(Int((meters / 1_000).rounded())) km"
    }
}
