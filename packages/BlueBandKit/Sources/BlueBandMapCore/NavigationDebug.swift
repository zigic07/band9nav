import Foundation
import BlueBandCore

public struct NavigationDebugEntry: Equatable, Sendable {
    public let sequence: Int
    public let elapsedMilliseconds: Int
    public let stage: String
    public let detail: String
    public let date: Date?

    public init(sequence: Int, elapsedMilliseconds: Int, stage: String, detail: String, date: Date? = nil) {
        self.sequence = sequence
        self.elapsedMilliseconds = elapsedMilliseconds
        self.stage = stage
        self.detail = detail
        self.date = date
    }
}

/// The events of this ride and of the one before it. What every fix writes must not push out what happens rarely.
public struct NavigationDebugLog: Sendable {
    public static let frequentLimit = 120
    public static let rareLimit = 300
    private static let frequent: Set<String> = [
        "guidance.fix", "nav.update", "gps.low", "map.cell.ready", "map.stream.displayed", "map.pipeline",
    ]

    public private(set) var entries: [NavigationDebugEntry] = []
    public private(set) var previous: [NavigationDebugEntry] = []
    private var sequence = 0
    private var frequentCount = 0
    private var hasRide = false

    public init() {}

    /// A start that was refused is no ride and does not push out the one before it.
    public mutating func begin() {
        if hasRide { previous = entries }
        hasRide = false
        entries = []
        sequence = 0
        frequentCount = 0
    }

    public mutating func add(_ stage: String, _ detail: String, elapsedMilliseconds: Int, date: Date) {
        sequence += 1
        if stage == "navigation.start" { hasRide = true }
        entries.append(NavigationDebugEntry(sequence: sequence, elapsedMilliseconds: elapsedMilliseconds,
                                            stage: stage, detail: detail, date: date))
        let isFrequent = Self.frequent.contains(stage)
        if isFrequent { frequentCount += 1 }
        let excess = isFrequent ? frequentCount > Self.frequentLimit : entries.count - frequentCount > Self.rareLimit
        guard excess, let oldest = entries.firstIndex(where: { Self.frequent.contains($0.stage) == isFrequent }) else { return }
        entries.remove(at: oldest)
        if isFrequent { frequentCount -= 1 }
    }
}

public enum NavigationDebugFormatter {
    public static func export(
        state: String,
        start: GeoPoint?,
        destination: GeoPoint?,
        routeDistanceMeters: Double?,
        alternativePathCount: Int?,
        instructions: [RouteInstruction],
        entries: [NavigationDebugEntry],
        previous: [NavigationDebugEntry] = [],
        build: String = "unknown",
        runtime: [String: String] = [:],
        bandLog: [BandLogEntry] = []
    ) -> String {
        var lines = [
            "BlueBandMap navigation debug",
            "build=\(oneLine(build))",
            "state=\(oneLine(state))",
        ]
        // Two copies of earlier exports arrived cut off after 1 KiB, so what explains a failure comes first.
        if let entry = entries.last(where: { $0.stage.hasSuffix(".failed") }) {
            lines.append(
                "lastFailure=[\(max(0, entry.elapsedMilliseconds))ms] #\(max(0, entry.sequence)) " +
                "\(oneLine(entry.stage)) \(oneLine(entry.detail))"
            )
        }
        if let entry = entries.last {
            lines.append(
                "lastEvent=[\(max(0, entry.elapsedMilliseconds))ms] #\(max(0, entry.sequence)) " +
                "\(oneLine(entry.stage)) \(oneLine(entry.detail))"
            )
        }
        lines.append(bandLog.isEmpty ? "bandLog=none" : "bandLog (newest first):")
        lines += bandLog.reversed().map(bandLine)
        lines += [
            "start=\(coordinateSummary(start))",
            "destination=\(coordinateSummary(destination))",
            "routeDistanceM=\(routeDistanceMeters.map { String(Int($0.rounded())) } ?? "—")",
            "alternativePaths=\(alternativePathCount.map(String.init) ?? "—")",
            "instructionCount=\(instructions.count)",
        ]
        for key in runtime.keys.sorted() {
            lines.append("\(oneLine(key))=\(oneLine(runtime[key] ?? ""))")
        }
        if entries.isEmpty {
            lines.append("events=none")
        } else {
            lines.append("events:")
            lines += entries.map(rideLine)
        }
        for (index, instruction) in instructions.enumerated() {
            lines.append(
                "step[\(index + 1)] maneuver=\(instruction.maneuver.rawValue) " +
                "distanceM=\(Int(instruction.distanceMeters.rounded())) " +
                "interval=\(instruction.interval.lowerBound)...\(instruction.interval.upperBound) " +
                (instruction.maneuver == .roundabout ? "roundaboutExit=\(instruction.roundaboutExit.map(String.init) ?? "unknown") " : "") +
                (instruction.maneuver == .roundabout ? "roundaboutDirection=\(instruction.roundaboutDirection?.rawValue ?? "unknown") " : "") +
                "street=\(oneLine(instruction.streetName))"
            )
        }
        if !previous.isEmpty {
            lines.append("previousRide:")
            lines += previous.map(rideLine)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public static func rideLine(_ entry: NavigationDebugEntry) -> String {
        let time = entry.date.map { clock($0) + " " } ?? ""
        return "[\(time)\(max(0, entry.elapsedMilliseconds))ms] #\(max(0, entry.sequence)) " +
            "\(oneLine(entry.stage)) \(oneLine(entry.detail))"
    }

    public static func bandLine(_ entry: BandLogEntry) -> String {
        "[\(clock(entry.date))] #\(entry.sequence) \(oneLine(entry.stage)) \(oneLine(entry.detail))"
    }

    /// Clock time, because the owner compares these lines with what the Band showed.
    private static func clock(_ date: Date) -> String {
        let time = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
        return String(
            format: "%02ld:%02ld:%02ld.%03ld",
            time.hour ?? 0, time.minute ?? 0, time.second ?? 0, (time.nanosecond ?? 0) / 1_000_000
        )
    }

    public static func coordinateSummary(_ point: GeoPoint?) -> String {
        guard let point else { return "—" }
        return String(
            format: "%.3f,%.3f",
            locale: Locale(identifier: "en_US_POSIX"),
            point.latitude,
            point.longitude
        )
    }

    private static func oneLine(_ value: String) -> String {
        let sanitized = value
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
        return String(sanitized.prefix(160))
    }
}
