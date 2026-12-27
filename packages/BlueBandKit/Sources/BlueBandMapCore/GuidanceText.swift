import Foundation

/// The turns in words, for the iPhone. The Band draws arrows instead.
public enum GuidanceText {
    public static func action(_ maneuver: NavigationManeuver, roundaboutExit: Int? = nil) -> String {
        switch maneuver {
        case .straight: "Đi thẳng"
        case .left: "Rẽ trái"
        case .right: "Rẽ phải"
        case .uTurn: "Quay đầu"
        case .roundabout: roundaboutExit.map { "Vòng xoay, lối ra thứ \($0)" } ?? "Vào vòng xoay"
        case .arrive: "Đến nơi"
        }
    }

    /// "150 m, rẽ phải", for a single line.
    public static func summary(_ update: NavigationUpdate) -> String {
        guard update.status != .arrived else { return "Đã đến nơi" }
        let words = action(update.maneuver, roundaboutExit: update.roundaboutExit)
        return "\(distance(update)), \(words.prefix(1).lowercased())\(words.dropFirst())"
    }

    /// As the Band writes it.
    public static func distance(_ update: NavigationUpdate) -> String { BandFace.distance(update.distanceMeters) }

    /// "vào Lê Lợi", or nothing where the provider gives no street.
    public static func street(_ name: String, after maneuver: NavigationManeuver) -> String {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, maneuver != .arrive else { return "" }
        return (maneuver == .straight ? "trên " : "vào ") + name
    }
}
