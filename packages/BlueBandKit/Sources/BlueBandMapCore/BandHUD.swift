import BlueBandCore
import Foundation

/// One vibration of the Band. The page plays each number once, however often it arrives.
public struct BandBuzz: Equatable, Sendable {
    /// `l` is a long vibration and `s` a short one, played one after the other.
    public enum Pattern: String, Sendable {
        case turn = "ll", speed = "lll"
    }

    public let id: Int
    public let pattern: Pattern

    public init(id: Int, pattern: Pattern) {
        self.id = id
        self.pattern = pattern
    }

    public var jsonValue: JSONValue { .object(["id": .number(Double(id)), "pattern": .string(pattern.rawValue)]) }
}

/// Numbers for `BandBuzz`. The page may outlive the iPhone app, so they follow the clock and
/// still grow when the clock is set back.
public struct BandBuzzNumbers: Sendable {
    private var last = 0

    public init() {}

    public mutating func next(secondsSince1970: Double) -> Int {
        last = max(last + 1, Int(secondsSince1970))
        return last
    }
}

/// What the Band shows beside the guidance itself: the speed sign, the rest of the trip, a vibration (ADR 0027).
public struct BandHUD: Equatable, Sendable {
    public enum View: String, Codable, Sendable { case map, text }

    public enum Speed: Equatable, Sendable {
        case hidden, unknown, kilometersPerHour(Int)
    }

    public static let signSizes = 56...86

    public let view: View
    public let keepsScreenOn: Bool
    public let signSize: Int
    public let speed: Speed
    public let limit: Int?
    public let isOverLimit: Bool
    /// A red ring around the limit, as on a road sign.
    public let isRoadSign: Bool
    /// Without a route the page leaves out the turn and its distance.
    public let isFree: Bool
    public let trip: String
    public let buzz: BandBuzz?

    public init(
        view: View,
        keepsScreenOn: Bool,
        signSize: Int,
        speed: Speed,
        limit: Int? = nil,
        isOverLimit: Bool = false,
        isRoadSign: Bool = false,
        isFree: Bool = false,
        trip: String = "",
        buzz: BandBuzz? = nil
    ) {
        self.view = view
        self.keepsScreenOn = keepsScreenOn
        self.signSize = min(max(signSize, Self.signSizes.lowerBound), Self.signSizes.upperBound)
        self.speed = if case let .kilometersPerHour(value) = speed { .kilometersPerHour(min(max(value, 0), 299)) } else { speed }
        self.limit = limit.flatMap { $0 > 0 ? min($0, 299) : nil }
        self.isOverLimit = isOverLimit
        self.isRoadSign = isRoadSign && self.limit != nil
        self.isFree = isFree
        var trip = trip
        while trip.utf8.count > 48 { trip.removeLast() }
        self.trip = trip
        self.buzz = buzz
    }

    public func jsonBody() -> [String: JSONValue] {
        var body: [String: JSONValue] = [
            "view": .string(view.rawValue),
            "screen": .string(keepsScreenOn ? "on" : "auto"),
            "size": .number(Double(signSize)),
        ]
        switch speed {
        case .hidden: break
        case .unknown: body["speed"] = .number(-1)
        case let .kilometersPerHour(value): body["speed"] = .number(Double(value))
        }
        if let limit {
            body["limit"] = .number(Double(limit))
            if isRoadSign { body["road"] = .bool(true) }
        }
        if isFree { body["free"] = .bool(true) }
        if isOverLimit { body["over"] = .bool(true) }
        if !trip.isEmpty { body["trip"] = .string(trip) }
        if let buzz { body["buzz"] = buzz.jsonValue }
        return body
    }
}
