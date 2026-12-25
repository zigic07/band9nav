import Foundation
import BlueBandCore

public struct NavigationDebugEntry: Equatable, Sendable {
    public let sequence: Int
    public let elapsedMilliseconds: Int
    public let stage: String
    public let detail: String

    public init(sequence: Int, elapsedMilliseconds: Int, stage: String, detail: String) {
        self.sequence = sequence
        self.elapsedMilliseconds = elapsedMilliseconds
        self.stage = stage
        self.detail = detail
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
            for entry in entries {
                lines.append(
                    "[\(max(0, entry.elapsedMilliseconds))ms] #\(max(0, entry.sequence)) " +
                    "\(oneLine(entry.stage)) \(oneLine(entry.detail))"
                )
            }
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
        return lines.joined(separator: "\n") + "\n"
    }

    /// Clock time, because the owner compares these lines with what the Band showed.
    public static func bandLine(_ entry: BandLogEntry) -> String {
        let time = Calendar.current.dateComponents([.hour, .minute, .second, .nanosecond], from: entry.date)
        let clock = String(
            format: "%02ld:%02ld:%02ld.%03ld",
            time.hour ?? 0, time.minute ?? 0, time.second ?? 0, (time.nanosecond ?? 0) / 1_000_000
        )
        return "[\(clock)] #\(entry.sequence) \(oneLine(entry.stage)) \(oneLine(entry.detail))"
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
