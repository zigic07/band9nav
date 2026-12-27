import Foundation

public struct GeoPoint: Equatable, Codable, Sendable {
    public let latitude: Double
    public let longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// "10.7725, 106.698" as map apps copy it. With decimal commas a space or a semicolon parts the two numbers.
    public init?(text: String) {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: "() \t\r\n"))
        var parts = text.split(separator: ";").map(String.init)
        if parts.count == 1 { parts = text.split(whereSeparator: \.isWhitespace).map(String.init) }
        if parts.count == 1 { parts = text.split(separator: ",").map(String.init) }
        let numbers = parts.compactMap { part in
            Double(part.trimmingCharacters(in: CharacterSet(charactersIn: ", ")).replacingOccurrences(of: ",", with: "."))
        }
        guard parts.count == 2, numbers.count == 2 else { return nil }
        self.init(latitude: numbers[0], longitude: numbers[1])
        guard isValid else { return nil }
    }

    var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

public enum NavigationManeuver: String, Codable, Sendable {
    case straight, left, right, uTurn, roundabout, arrive
}

public enum NavigationStatus: String, Codable, Sendable {
    case navigating, gpsLow, limitedMap, rerouting, arrived
}

public struct RouteInstruction: Equatable, Sendable {
    public let distanceMeters: Double
    public let headingDegrees: Int
    public let sign: Int
    public let interval: ClosedRange<Int>
    public let streetName: String
    public let roundaboutExit: Int?
    public internal(set) var roundaboutDirection: NavigationManeuver?

    public init(
        distanceMeters: Double,
        headingDegrees: Int,
        sign: Int,
        interval: ClosedRange<Int>,
        streetName: String,
        roundaboutExit: Int? = nil
    ) {
        self.distanceMeters = distanceMeters
        self.headingDegrees = headingDegrees
        self.sign = sign
        self.interval = interval
        self.streetName = streetName.trimmingCharacters(in: .whitespacesAndNewlines)
        self.roundaboutExit = sign == 6 ? roundaboutExit.flatMap { (1...12).contains($0) ? $0 : nil } : nil
        self.roundaboutDirection = nil
    }

    public var maneuver: NavigationManeuver {
        switch sign {
        case -8, 8: .uTurn
        case -7, -3, -2, -1: .left
        case 1, 2, 3, 7: .right
        case 4: .arrive
        case 6: .roundabout
        default: .straight
        }
    }
}

public struct RoutePlan: Equatable, Sendable {
    public let points: [GeoPoint]
    public let instructions: [RouteInstruction]
    public let distanceMeters: Double
    public let alternativePathCount: Int
    /// The provider's travel time, nil when it gave none that makes sense.
    public let durationSeconds: Double?

    public init(
        points: [GeoPoint],
        instructions: [RouteInstruction],
        distanceMeters: Double,
        alternativePathCount: Int = 1,
        durationSeconds: Double? = nil
    ) {
        self.points = points
        self.instructions = instructions.map { instruction in
            var result = instruction
            if instruction.sign == 6 {
                result.roundaboutDirection = RoundaboutGeometry.direction(points: points, interval: instruction.interval)
            }
            return result
        }
        self.distanceMeters = distanceMeters
        self.alternativePathCount = alternativePathCount
        self.durationSeconds = durationSeconds
    }
}

public enum GooglePolyline5 {
    public enum Error: Swift.Error, Equatable, Sendable { case invalidEncoding, invalidCoordinate }

    public static func decode(_ value: String) throws -> [GeoPoint] {
        let bytes = Array(value.utf8)
        var index = 0, latitude = 0, longitude = 0
        var result = [GeoPoint]()
        while index < bytes.count {
            latitude += try component(bytes, index: &index)
            longitude += try component(bytes, index: &index)
            let point = GeoPoint(latitude: Double(latitude) / 100_000, longitude: Double(longitude) / 100_000)
            guard point.isValid else { throw Error.invalidCoordinate }
            result.append(point)
        }
        guard result.count >= 2 else { throw Error.invalidEncoding }
        return result
    }

    private static func component(_ bytes: [UInt8], index: inout Int) throws -> Int {
        var shift = 0, result = 0
        while true {
            guard index < bytes.count, bytes[index] >= 63, shift <= 30 else { throw Error.invalidEncoding }
            let byte = Int(bytes[index] - 63)
            index += 1
            result |= (byte & 0x1F) << shift
            shift += 5
            if byte < 0x20 { break }
        }
        return (result & 1) == 0 ? result >> 1 : ~(result >> 1)
    }
}

public struct VietmapRouteClient: Sendable {
    public enum Error: Swift.Error, Equatable, Sendable {
        case invalidRequest, httpStatus(Int), wrongContentType, invalidResponse, provider(String)
    }

    /// Several routes come in one answer, and each one can be long.
    private static let maximumBytes = 1_024 * 1_024
    private let transport: any MapHTTPTransport

    public init(transport: any MapHTTPTransport) { self.transport = transport }

    public func route(
        origin: GeoPoint,
        destination: GeoPoint,
        serviceKey: String,
        headingDegrees: Int? = nil,
        vehicle: RouteVehicle = .motorcycle
    ) async throws -> RoutePlan {
        try Self.parse(try await answer(to: Self.request(origin: origin, destination: destination, serviceKey: serviceKey,
                                                         headingDegrees: headingDegrees, vehicle: vehicle)))
    }

    /// The routes to choose from, in the order of the provider.
    public func routes(
        origin: GeoPoint,
        destination: GeoPoint,
        serviceKey: String,
        headingDegrees: Int? = nil,
        vehicle: RouteVehicle
    ) async throws -> [RoutePlan] {
        let body = try await answer(to: Self.request(origin: origin, destination: destination, serviceKey: serviceKey,
                                                     headingDegrees: headingDegrees, vehicle: vehicle, alternatives: true))
        return RouteChoice.listed(try Self.routes(in: body))
    }

    private func answer(to request: MapHTTPRequest) async throws -> Data {
        let response = try await transport.execute(request)
        guard response.statusCode == 200 else { throw Error.httpStatus(response.statusCode) }
        if let contentType = response.header(named: "Content-Type") {
            guard contentType.lowercased().hasPrefix("application/json") else { throw Error.wrongContentType }
        }
        return response.body
    }

    public static func request(
        origin: GeoPoint,
        destination: GeoPoint,
        serviceKey: String,
        headingDegrees: Int?,
        vehicle: RouteVehicle = .motorcycle,
        alternatives: Bool = false
    ) throws -> MapHTTPRequest {
        let key = serviceKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard origin.isValid, destination.isValid, !key.isEmpty, key.utf8.count <= 512,
              headingDegrees.map({ (0...360).contains($0) }) ?? true else { throw Error.invalidRequest }
        var components = URLComponents(string: "https://maps.vietmap.vn/api/route/v4")!
        components.queryItems = [
            URLQueryItem(name: "apikey", value: key),
            URLQueryItem(name: "point", value: decimal(origin.latitude) + "," + decimal(origin.longitude)),
            URLQueryItem(name: "point", value: decimal(destination.latitude) + "," + decimal(destination.longitude)),
            URLQueryItem(name: "points_encoded", value: "true"),
            URLQueryItem(name: "vehicle", value: vehicle.rawValue),
        ]
        if alternatives { components.queryItems?.append(URLQueryItem(name: "alternative", value: "true")) }
        if let headingDegrees { components.queryItems?.append(URLQueryItem(name: "heading", value: String(headingDegrees))) }
        guard let url = components.url else { throw Error.invalidRequest }
        return MapHTTPRequest(
            method: "GET",
            url: url,
            headers: ["Accept": "application/json"],
            body: Data(),
            maximumResponseBytes: alternatives ? maximumBytes : 256 * 1_024
        )
    }

    /// The shortest path, for a ride that starts without a choice and for a new route on the way.
    public static func parse(_ data: Data) throws -> RoutePlan {
        guard let route = try routes(in: data).min(by: { $0.distanceMeters < $1.distanceMeters }) else { throw Error.invalidResponse }
        return route
    }

    /// Every usable path in the order of the provider.
    public static func routes(in data: Data) throws -> [RoutePlan] {
        // An extra for the display: whatever stands here must not cost the route.
        struct Milliseconds: Decodable {
            let value: Double?
            init(from decoder: any Decoder) throws { value = try? decoder.singleValueContainer().decode(Double.self) }
        }
        struct Response: Decodable {
            struct Path: Decodable {
                struct Instruction: Decodable {
                    let distance: Double
                    let heading: Int
                    let sign: Int
                    let interval: [Int]
                    let streetName: String
                    let text: String?
                    enum CodingKeys: String, CodingKey {
                        case distance, heading, sign, interval, text
                        case streetName = "street_name"
                    }
                }
                let distance: Double
                let time: Milliseconds?
                let pointsEncoded: Bool
                let points: String
                let instructions: [Instruction]
                enum CodingKeys: String, CodingKey {
                    case distance, time, points, instructions
                    case pointsEncoded = "points_encoded"
                }
            }
            let code: String
            let paths: [Path]?
        }
        guard data.count <= maximumBytes,
              let response = try? JSONDecoder().decode(Response.self, from: data) else { throw Error.invalidResponse }
        guard response.code == "OK" else { throw Error.provider(response.code) }
        guard let paths = response.paths, !paths.isEmpty else { throw Error.invalidResponse }
        let validRoutes = paths.compactMap { path -> RoutePlan? in
            guard path.pointsEncoded, path.distance.isFinite, path.distance >= 0,
                  let points = try? GooglePolyline5.decode(path.points) else { return nil }
            guard let instructions = try? path.instructions.map({ instruction -> RouteInstruction in
                guard instruction.distance.isFinite, instruction.distance >= 0,
                      (0...360).contains(instruction.heading), instruction.interval.count == 2,
                      instruction.interval[0] >= 0, instruction.interval[0] <= instruction.interval[1],
                      instruction.interval[1] < points.count else { throw Error.invalidResponse }
                return RouteInstruction(
                    distanceMeters: instruction.distance,
                    headingDegrees: instruction.heading,
                    sign: instruction.sign,
                    interval: instruction.interval[0]...instruction.interval[1],
                    streetName: instruction.streetName,
                    roundaboutExit: instruction.sign == 6 ? Self.roundaboutExit(in: instruction.text ?? "") : nil
                )
            }) else { return nil }
            return RoutePlan(
                points: points,
                instructions: instructions,
                distanceMeters: path.distance,
                alternativePathCount: paths.count,
                durationSeconds: Self.plausibleSeconds(milliseconds: path.time?.value, distance: path.distance)
            )
        }
        guard !validRoutes.isEmpty else { throw Error.invalidResponse }
        return validRoutes
    }

    private static func plausibleSeconds(milliseconds: Double?, distance: Double) -> Double? {
        guard let milliseconds, milliseconds.isFinite, milliseconds > 0 else { return nil }
        let seconds = milliseconds / 1_000
        return (5...130).contains(distance / seconds * 3.6) ? seconds : nil
    }

    private static func decimal(_ value: Double) -> String {
        var result = String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), value)
        while result.last == "0" { result.removeLast() }
        if result.last == "." { result.removeLast() }
        return result
    }

    private static func roundaboutExit(in text: String) -> Int? {
        // Route v4 currently returns the exit only in this localized instruction.
        // Do not infer a turn direction from the exit number or heading=0.
        let pattern = #"(?i)^Tại vòng xoay, rẽ lối rẽ ([1-9][0-9]?)(?:\s|$)"#
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text),
              let exit = Int(text[range]), (1...12).contains(exit) else { return nil }
        return exit
    }
}

public struct RouteProgress: Equatable, Sendable {
    public let pointIndex: Int
    public let matchedSegmentIndex: Int
    public let matchedFraction: Double
    public let distanceFromRouteMeters: Double
    public let matchedLocation: GeoPoint?
    public let shouldReroute: Bool
    public let status: NavigationStatus

    /// A place that belongs to no route. Map and marker then take the position as it is.
    public static func free(at location: GeoPoint, status: NavigationStatus = .navigating) -> RouteProgress {
        RouteProgress(pointIndex: 0, matchedSegmentIndex: 0, matchedFraction: 0, distanceFromRouteMeters: 0,
                      matchedLocation: location, shouldReroute: false, status: status)
    }
}

public struct RouteProgressTracker: Sendable {
    static let offRouteMeters = 40.0
    static let costPerMeterAhead = 0.1
    static let costAcrossTheRide = 15.0
    static let standingMetersPerSecond = 1.0
    static let ridingMetersPerSecond = 3.0
    static let driftMeters = 25.0
    static let shortPartMeters = 10.0

    private var lastPointIndex = 0
    private var lastMatchedSegmentIndex = 0
    private var lastMatchedFraction = 0.0
    private var lastMatchedLocation: GeoPoint?
    private var lastMatchedFix: GeoPoint?
    private var velocity: (east: Double, north: Double, at: GeoPoint)?
    private var consecutiveOffRouteFixes = 0

    public init() {}

    /// - Parameters:
    ///   - metersPerSecond: Negative while it is unknown.
    ///   - courseDegrees: Negative while it is unknown.
    public mutating func update(
        route: RoutePlan,
        location: GeoPoint,
        horizontalAccuracyMeters: Double,
        metersPerSecond: Double = -1,
        courseDegrees: Double = -1
    ) -> RouteProgress {
        guard horizontalAccuracyMeters.isFinite, horizontalAccuracyMeters >= 0, horizontalAccuracyMeters <= 25,
              route.points.count >= 2, location.isValid else {
            return RouteProgress(
                pointIndex: lastPointIndex,
                matchedSegmentIndex: lastMatchedSegmentIndex,
                matchedFraction: lastMatchedFraction,
                distanceFromRouteMeters: .infinity,
                matchedLocation: lastMatchedLocation,
                shouldReroute: false,
                status: .gpsLow
            )
        }
        if lastMatchedFix == nil, GuidancePresentationPolicy.meters(route.points[0], location) <= Self.offRouteMeters {
            // The route was asked for from here. A yard may lie nearer to the road after the first corner.
            lastMatchedLocation = route.points[0]
            lastMatchedFix = location
        }
        // Waiting at a light a few metres before a corner: the position drifts, the rider does not.
        // Following it would show the turn after this one. The rider may well stand beside the route, so
        // the drift counts from the last fix. Too far from the route a new one is due, also at a standstill.
        if (0..<Self.standingMetersPerSecond).contains(metersPerSecond), consecutiveOffRouteFixes == 0,
           let lastMatchedLocation, let lastMatchedFix,
           GuidancePresentationPolicy.meters(lastMatchedFix, location) < Self.driftMeters {
            return RouteProgress(
                pointIndex: lastPointIndex,
                matchedSegmentIndex: lastMatchedSegmentIndex,
                matchedFraction: lastMatchedFraction,
                distanceFromRouteMeters: GuidancePresentationPolicy.meters(lastMatchedLocation, location),
                matchedLocation: lastMatchedLocation,
                shouldReroute: false,
                status: .navigating
            )
        }
        lastMatchedFix = location
        // GPS knows the direction of a rider who moves, and one who then waits still faces it. It tells the
        // road before a corner from the one after it, and the two sides of a divided road. In a jam the mean
        // keeps one wrong direction from turning the match around. It lags, too much for two turns in a row.
        if (Self.standingMetersPerSecond..<200).contains(metersPerSecond), (0...360).contains(courseDegrees) {
            let east = metersPerSecond * sin(courseDegrees * .pi / 180), north = metersPerSecond * cos(courseDegrees * .pi / 180)
            if let known = velocity, metersPerSecond < Self.ridingMetersPerSecond {
                velocity = ((known.east + east) / 2, (known.north + north) / 2, location)
            } else {
                velocity = (east, north, location)
            }
        } else if let known = velocity, GuidancePresentationPolicy.meters(known.at, location) >= Self.driftMeters {
            velocity = nil
        }
        // The match never goes back, and a part of the route further ahead has to be that much closer.
        // Otherwise the way back after a U-turn, a few metres beside the road, would be taken for the way there.
        var match = nearest(location, on: route, costPerMeterAhead: Self.costPerMeterAhead)
        consecutiveOffRouteFixes = match.distance > Self.offRouteMeters ? consecutiveOffRouteFixes + 1 : 0
        if consecutiveOffRouteFixes >= 3 {
            // A rider who took a shortcut is back on the route, only further ahead.
            let anywhereAhead = nearest(location, on: route, costPerMeterAhead: 0)
            if anywhereAhead.distance <= Self.offRouteMeters {
                match = anywhereAhead
                consecutiveOffRouteFixes = 0
            }
        }
        lastPointIndex = max(lastPointIndex, match.segment + (match.fraction >= 0.5 ? 1 : 0))
        lastMatchedSegmentIndex = match.segment
        lastMatchedFraction = match.fraction
        let startPoint = route.points[match.segment]
        let endPoint = route.points[match.segment + 1]
        let matchedLocation = GeoPoint(
            latitude: startPoint.latitude + (endPoint.latitude - startPoint.latitude) * match.fraction,
            longitude: startPoint.longitude + (endPoint.longitude - startPoint.longitude) * match.fraction
        )
        lastMatchedLocation = matchedLocation
        return RouteProgress(
            pointIndex: lastPointIndex,
            matchedSegmentIndex: match.segment,
            matchedFraction: match.fraction,
            distanceFromRouteMeters: match.distance,
            matchedLocation: matchedLocation,
            shouldReroute: consecutiveOffRouteFixes >= 3,
            status: .navigating
        )
    }

    /// The best place on the route from the last match on.
    private func nearest(_ location: GeoPoint, on route: RoutePlan, costPerMeterAhead: Double) -> (segment: Int, fraction: Double, distance: Double) {
        let start = min(lastMatchedSegmentIndex, route.points.count - 2)
        var best = (segment: start, fraction: 0.0, distance: Double.infinity), bestCost = Double.infinity
        var ahead = 0.0, alongHere = 0.0, held = 0.0
        for index in start..<(route.points.count - 1) {
            let floor = index == start ? lastMatchedFraction : 0
            let match = Self.distanceToSegment(location, route.points[index], route.points[index + 1], from: floor)
            var cost = match.distance + costPerMeterAhead * (ahead + (match.fraction - floor) * match.length)
            if let velocity {
                // 1 in the direction of the ride, -1 against it.
                let size = match.length * max(1, hypot(velocity.east, velocity.north))
                let along = size > 0 ? (match.east * velocity.east + match.north * velocity.north) / size : 0
                if index == start { alongHere = along }
                // Only holds the position back. A rider who leaves a yard also points along the road after the corner.
                cost += Self.costAcrossTheRide * max(held, alongHere - along)
                // The way to the parts behind leads over this one, unless it is only a kink in the line.
                held = max(held, (alongHere - along) * min(1, match.length / Self.shortPartMeters))
            }
            if cost < bestCost { best = (index, match.fraction, match.distance); bestCost = cost }
            ahead += (1 - floor) * match.length
        }
        return best
    }

    static func distanceToSegment(
        _ point: GeoPoint, _ start: GeoPoint, _ end: GeoPoint, from floor: Double
    ) -> (distance: Double, fraction: Double, length: Double, east: Double, north: Double) {
        let originLatitude = point.latitude * .pi / 180
        let metersPerDegreeLatitude = 111_132.0
        let metersPerDegreeLongitude = 111_320.0 * cos(originLatitude)
        let ax = (start.longitude - point.longitude) * metersPerDegreeLongitude
        let ay = (start.latitude - point.latitude) * metersPerDegreeLatitude
        let bx = (end.longitude - point.longitude) * metersPerDegreeLongitude
        let by = (end.latitude - point.latitude) * metersPerDegreeLatitude
        let dx = bx - ax, dy = by - ay
        let denominator = dx * dx + dy * dy
        let fraction = denominator == 0 ? floor : max(floor, min(1, -(ax * dx + ay * dy) / denominator))
        return (hypot(ax + fraction * dx, ay + fraction * dy), fraction, denominator.squareRoot(), dx, dy)
    }
}
