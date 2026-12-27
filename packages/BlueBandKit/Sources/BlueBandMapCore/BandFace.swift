import Foundation

/// What the page on the Band writes for one update and where, so that the iPhone can draw the same picture.
/// In pixels of the Band's screen (192 × 490). The rules are those of `layoutTexts`, `layoutSigns` and
/// `formatDistance` in apps/band/src/pages/index/index.ux; a change there belongs here too.
public struct BandFace: Equatable, Sendable {
    public struct Label: Equatable, Sendable {
        public let text: String
        public let size: Int

        init(_ text: String, size: Int) {
            self.text = text
            self.size = size
        }
    }

    public struct Sign: Equatable, Sendable {
        /// `roadLimit` has a red ring, `speeding` a red face.
        public enum Kind: Sendable { case roadLimit, limit, speed, speeding }

        public let kind: Kind
        public let text: String
        public let left: Int
        public let top: Int
        public let size: Int
        public let rim: Int
        public let textSize: Int
        /// Only a speed has "km/h" below its number.
        public let unitSize: Int?

        init(kind: Kind, text: String, left: Int, top: Int, size: Int, rim: Int, textSize: Int, unitSize: Int? = nil) {
            self.kind = kind
            self.text = text
            self.left = left
            self.top = top
            self.size = size
            self.rim = rim
            self.textSize = textSize
            self.unitSize = unitSize
        }
    }

    public let isTextView: Bool
    /// Nil without a route.
    public let maneuver: NavigationManeuver?
    public let distance: Label
    public let street: Label
    /// The rest of the trip, or a status in its place.
    public let line: Label
    public let isStatus: Bool
    public let signs: [Sign]

    public init(_ update: NavigationUpdate) {
        let hud = update.hud, isTextView = hud?.view == .text, isFree = hud?.isFree == true
        self.isTextView = isTextView
        maneuver = isFree ? nil : update.maneuver
        let distance = isFree ? "" : update.status == .arrived ? "Đã đến" : Self.distance(update.distanceMeters)
        self.distance = Label(distance, size: isTextView ? 46 : Self.fit(distance, width: 116, largest: 35, smallest: 24))
        if isTextView {
            let street = Self.short(update.street, room: 16, most: 28)
            self.street = Label(street, size: street.utf16.count > 18 ? 18 : 24)
        } else {
            let street = Self.short(update.street, room: 10, most: 20)
            self.street = Label(street, size: Self.fit(street, width: 149, largest: 23, smallest: 13))
        }
        let status = Self.label(update.status), line = status ?? hud?.trip ?? ""
        self.line = Label(line, size: isTextView ? 18 : Self.fit(line, width: 122, largest: 14, smallest: 11))
        isStatus = status != nil
        signs = hud.map(Self.signs) ?? []
    }

    /// For the settings, and as long as the Band shows nothing.
    public static func sample(_ settings: BandDisplaySettings) -> BandFace {
        let hud = BandHUD(
            view: settings.view, keepsScreenOn: false, signSize: settings.signSize.pixels,
            speed: settings.showsSpeed ? .kilometersPerHour(min(34, settings.speedLimit)) : .hidden,
            limit: settings.showsLimit ? settings.speedLimit : nil, isRoadSign: settings.showsRoadSign,
            trip: settings.showsTrip ? "2 phút · 560 m" : ""
        )
        // Fixed values inside every limit of the initializer.
        return BandFace(try! NavigationUpdate(scene: "sample", seq: 0, x: 96, y: 353, maneuver: .right, distanceMeters: 150,
                                              street: "Lê Lợi", status: .navigating, hud: hud))
    }

    private static func label(_ status: NavigationStatus) -> String? {
        switch status {
        case .navigating: nil
        case .gpsLow: "GPS yếu"
        case .limitedMap: "Thiếu bản đồ"
        case .rerouting: "Đang tìm lại đường"
        case .arrived: "Đã đến nơi"
        }
    }

    static func distance(_ meters: Int) -> String {
        let shown = meters < 100 ? meters : Int((Double(meters) / 10).rounded()) * 10
        guard shown >= 1_000 else { return "\(shown) m" }
        let tenths = Int((Double(meters) / 100).rounded())
        return tenths % 10 == 0 ? "\(tenths / 10) km" : "\(tenths / 10),\(tenths % 10) km"
    }

    private static func fit(_ text: String, width: Double, largest: Int, smallest: Int) -> Int {
        max(smallest, min(largest, Int(width / (0.6 * Double(max(1, text.utf16.count))))))
    }

    private static func short(_ street: String, room: Int, most: Int) -> String {
        var name = street, length = name.utf16.count
        if name.hasPrefix("Đường ") || name.hasPrefix("đường ") {
            let next = name.dropFirst(6).prefix(1)
            if length > most || (length > room && String(next) != next.lowercased()) {
                name.removeFirst(6)
                length = name.utf16.count
            }
        }
        guard length > most else { return name }
        let head = name.prefix(most)
        let end = head.lastIndex(of: " ").flatMap { $0 > name.startIndex ? $0 : nil } ?? name.index(name.startIndex, offsetBy: most - 1)
        var result = String(name[..<end])
        while let last = result.last, " ,.-".contains(last) { result.removeLast() }
        return result + "…"
    }

    private static func signs(_ hud: BandHUD) -> [Sign] {
        let speed: String? = switch hud.speed {
        case .hidden: nil
        case .unknown: "--"
        case let .kilometersPerHour(value): String(value)
        }
        let isText = hud.view == .text, isPair = hud.limit != nil && speed != nil
        let size = !isText ? hud.signSize : isPair ? 84 : 100
        var left = !isText ? min(10, 90 - size) : isPair ? 8 : 46, top = 56
        func number(_ text: String, of size: Int) -> Int { Int(Double(size) * (text.count > 2 ? 0.4 : 0.55)) }
        var result: [Sign] = []
        if let limit = hud.limit.map(String.init) {
            result.append(Sign(kind: hud.isRoadSign ? .roadLimit : .limit, text: limit, left: left, top: top, size: size,
                               rim: size / 10, textSize: number(limit, of: size)))
            if isText { left += size + 8 } else { top += size + 4 }
        }
        if let speed {
            result.append(Sign(kind: hud.isOverLimit && hud.speed != .unknown ? .speeding : .speed, text: speed, left: left, top: top,
                               size: size, rim: 4, textSize: number(speed, of: size - 4), unitSize: Int(Double(size) * 0.16)))
        }
        return result
    }
}
