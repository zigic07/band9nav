import BlueBandCore
import Foundation

public enum DestinationPresentationMode: String, Equatable, Codable, Sendable {
    case visible, edge, hidden
}

public struct NavigationUpdate: Equatable, Sendable {
    public enum Error: Swift.Error, Equatable, Sendable {
        case invalidScene, invalidSequence, invalidMarker, invalidHeading, invalidDistance, invalidDestination
    }
    public static let topic = "nav.update"

    public let scene: String
    public let seq: Int
    public let x: Int
    public let y: Int
    public let maneuver: NavigationManeuver
    public let roundaboutExit: Int?
    public let roundaboutDirection: NavigationManeuver?
    public let headingBucket: Int
    public let distanceMeters: Int
    public let street: String
    public let status: NavigationStatus
    public let destinationMode: DestinationPresentationMode
    public let destinationX: Int
    public let destinationY: Int
    /// Only for a Band app that announced the new layout (`system.hello` with `hud`).
    public let hud: BandHUD?

    public init(
        scene: String,
        seq: Int,
        x: Int,
        y: Int,
        maneuver: NavigationManeuver,
        headingBucket: Int = 0,
        distanceMeters: Int,
        street: String,
        status: NavigationStatus,
        destinationMode: DestinationPresentationMode = .hidden,
        destinationX: Int = 0,
        destinationY: Int = 0,
        roundaboutExit: Int? = nil,
        roundaboutDirection: NavigationManeuver? = nil,
        hud: BandHUD? = nil
    ) throws {
        guard RenderProtocol.isValidIdentifier(scene) else { throw Error.invalidScene }
        guard seq >= 0 else { throw Error.invalidSequence }
        guard (0..<RenderProtocol.viewportWidth).contains(x), (0..<RenderProtocol.viewportHeight).contains(y) else {
            throw Error.invalidMarker
        }
        guard (0..<8).contains(headingBucket) else { throw Error.invalidHeading }
        guard distanceMeters >= 0 else { throw Error.invalidDistance }
        if destinationMode == .hidden {
            guard destinationX == 0, destinationY == 0 else { throw Error.invalidDestination }
        } else {
            let width = destinationMode == .visible ? 28 : 24
            let height = destinationMode == .visible ? 34 : 24
            let baseMask = BandDisplaySafeMask.current
            let mask = destinationMode == .edge ? baseMask.destinationEdge : baseMask
            guard mask.contains(
                center: ScreenPoint(x: destinationX, y: destinationY),
                resourceWidth: width,
                resourceHeight: height
            ) else { throw Error.invalidDestination }
        }
        var boundedStreet = street
        while boundedStreet.utf8.count > 48 { boundedStreet.removeLast() }
        self.scene = scene
        self.seq = seq
        self.x = x
        self.y = y
        self.maneuver = maneuver
        self.roundaboutExit = maneuver == .roundabout ? roundaboutExit.flatMap { (1...12).contains($0) ? $0 : nil } : nil
        self.roundaboutDirection = maneuver == .roundabout ? roundaboutDirection.flatMap {
            [.straight, .left, .right, .uTurn].contains($0) ? $0 : nil
        } : nil
        self.headingBucket = headingBucket
        self.distanceMeters = distanceMeters
        self.street = boundedStreet
        self.status = status
        self.destinationMode = destinationMode
        self.destinationX = destinationX
        self.destinationY = destinationY
        self.hud = hud
    }

    public func jsonBody() -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "scene": .string(scene), "seq": .number(Double(seq)),
            "x": .number(Double(x)), "y": .number(Double(y)),
            "heading": .number(Double(headingBucket)),
            "maneuver": .string(maneuver.rawValue), "distanceM": .number(Double(distanceMeters)),
            "street": .string(street), "status": .string(status.rawValue),
            "destinationMode": .string(destinationMode.rawValue),
            "destinationX": .number(Double(destinationX)), "destinationY": .number(Double(destinationY)),
        ]
        if let roundaboutExit { body["roundaboutExit"] = .number(Double(roundaboutExit)) }
        if let roundaboutDirection { body["roundaboutDirection"] = .string(roundaboutDirection.rawValue) }
        if let hud { body["hud"] = .object(hud.jsonBody()) }
        return body
    }
}

public struct NavigationUpdateCoalescer: Sendable {
    private var inFlight = false
    private var pending: NavigationUpdate?
    private var latestByScene: [String: Int] = [:]

    public init() {}

    public mutating func enqueue(_ update: NavigationUpdate) -> NavigationUpdate? {
        guard update.seq > latestByScene[update.scene, default: -1] else { return nil }
        latestByScene[update.scene] = update.seq
        guard inFlight else { inFlight = true; return update }
        pending = update
        return nil
    }

    public mutating func completed() -> NavigationUpdate? {
        if let pending { self.pending = nil; return pending }
        inFlight = false
        return nil
    }

    public mutating func reset() {
        inFlight = false
        pending = nil
        latestByScene.removeAll(keepingCapacity: true)
    }
}
