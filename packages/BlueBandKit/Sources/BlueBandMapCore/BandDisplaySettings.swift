import BlueBandCore
import Foundation

/// What the owner chose for the Band under "Giao diện vòng". Unknown or missing values keep their
/// defaults, so settings survive an update in either direction.
public struct BandDisplaySettings: Codable, Equatable, Sendable {
    public enum MapTheme: String, Codable, CaseIterable, Sendable {
        case dark, light, automatic

        /// Vietnam lies near the equator: the day is about the same all year.
        public func isLight(hour: Int) -> Bool {
            switch self {
            case .dark: false
            case .light: true
            case .automatic: (6..<18).contains(hour)
            }
        }
    }

    public enum SignSize: String, Codable, CaseIterable, Sendable {
        case medium, large
        public var pixels: Int { self == .large ? 80 : 64 }
    }

    public static let speedLimits = 5...120
    public static let speedTolerances = 0...20
    public static let speedCorrections = -10...10
    public static let turnDistances = 50...500
    /// Settings from before the design with the map (1) get the light map once; a later choice stays.
    private static let currentRevision = 2
    private var revision = BandDisplaySettings.currentRevision

    // Speed
    public var showsLimit = true
    /// A red ring around the limit, as on a road sign.
    public var showsRoadSign = true
    public var showsSpeed = true
    public var warnsOverLimit = true
    /// The rider's own limit in km/h; the app does not know the limit of the road.
    public var speedLimit = 50
    public var speedTolerance = 5
    public var speedCorrection = 0

    // Display
    public var view = BandHUD.View.map
    public var mapTheme = MapTheme.light
    public var signSize = SignSize.large
    public var keepsScreenOn = true
    public var vibratesBeforeTurns = true
    public var turnDistanceMeters = 200
    public var vibratesOverLimit = true
    public var showsTrip = true
    public var reopensApplication = true
    /// Map, speed and limit also while no ride is guided.
    public var showsWithoutRoute = false

    public init() {}

    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<Value: Decodable>(_ key: CodingKeys, into value: inout Value) {
            if let saved = try? values.decode(Value.self, forKey: key) { value = saved }
        }
        func read(_ key: CodingKeys, into value: inout Int, within range: ClosedRange<Int>) {
            read(key, into: &value)
            value = min(max(value, range.lowerBound), range.upperBound)
        }
        read(.showsLimit, into: &showsLimit)
        read(.showsSpeed, into: &showsSpeed)
        read(.warnsOverLimit, into: &warnsOverLimit)
        read(.speedLimit, into: &speedLimit, within: Self.speedLimits)
        read(.speedTolerance, into: &speedTolerance, within: Self.speedTolerances)
        read(.speedCorrection, into: &speedCorrection, within: Self.speedCorrections)
        read(.view, into: &view)
        read(.mapTheme, into: &mapTheme)
        read(.signSize, into: &signSize)
        read(.keepsScreenOn, into: &keepsScreenOn)
        read(.vibratesBeforeTurns, into: &vibratesBeforeTurns)
        read(.turnDistanceMeters, into: &turnDistanceMeters, within: Self.turnDistances)
        read(.vibratesOverLimit, into: &vibratesOverLimit)
        read(.showsTrip, into: &showsTrip)
        read(.reopensApplication, into: &reopensApplication)
        read(.showsRoadSign, into: &showsRoadSign)
        read(.showsWithoutRoute, into: &showsWithoutRoute)
        if ((try? values.decode(Int.self, forKey: .revision)) ?? 1) < 2 {
            view = .map
            if mapTheme == .dark { mapTheme = .light }
        }
    }

    /// For the exported log.
    public var summary: String {
        [
            "view=\(view.rawValue)", "theme=\(mapTheme.rawValue)", "sign=\(signSize.pixels)",
            "screen=\(keepsScreenOn ? "on" : "auto")",
            showsLimit ? "limit=\(speedLimit)+\(speedTolerance) ring=\(showsRoadSign)" : "limit=hidden",
            showsSpeed ? "" : "speed=hidden",
            warnsOverLimit ? "" : "warning=off",
            "correction=\(speedCorrection)",
            "turn=\(vibratesBeforeTurns ? String(turnDistanceMeters) : "off")",
            "buzzSpeed=\(vibratesOverLimit)", "trip=\(showsTrip)", "reopen=\(reopensApplication)",
            "free=\(showsWithoutRoute)",
        ].filter { !$0.isEmpty }.joined(separator: " ")
    }

    public var alerts: RideAlerts.Settings {
        RideAlerts.Settings(speedLimit: warnsOverLimit ? speedLimit : nil, speedTolerance: speedTolerance,
            speedVibrates: vibratesOverLimit, turnDistanceMeters: vibratesBeforeTurns ? turnDistanceMeters : nil)
    }
}

/// The page that runs on the Band, as its `system.hello` describes it. Pages up to version 46 say nothing.
public struct BandPage: Equatable, Sendable {
    /// Whether the page draws a `BandHUD` and understands `nav.stop`.
    public let showsRide: Bool
    public let build: Int?
    /// Another one means that the app on the Band started again and has no picture.
    public let id: String?
    public let isHidden: Bool

    public init(hello body: [String: JSONValue]) {
        func integer(_ key: String) -> Int? {
            guard case let .number(value)? = body[key], (0...1_000_000).contains(value) else { return nil }
            return Int(value)
        }
        showsRide = (integer("hud") ?? 0) >= 1
        build = integer("build")
        id = if case let .string(value)? = body["page"], RenderProtocol.isValidIdentifier(value) { value } else { nil }
        isHidden = body["hidden"] == .bool(true)
    }
}
