import SwiftUI
import UIKit
import BlueBandMapCore

/// The screen of the Band as its page draws it: 192 × 490, in any width. The places are those of
/// apps/band/src/pages/index/index.ux; a change there belongs here too.
struct BandFaceView: View {
    enum Ground {
        /// A made-up piece of a town.
        case sample
        case picture(UIImage)
        case tiles(CorridorViewport, [CorridorCell: UIImage])
        /// The Band waits for its first map.
        case waiting
    }

    /// The sign for the destination.
    enum Destination: Equatable {
        case pin(x: Int, y: Int)
        /// It lies outside the picture.
        case edge(x: Int, y: Int)
    }

    static let size = CGSize(width: 192, height: 490)

    let face: BandFace
    var ground = Ground.sample
    var isLight = true
    var destination: Destination?
    var width: CGFloat = 122

    private var unit: CGFloat { width / Self.size.width }

    var body: some View {
        screen
            .frame(width: width, height: Self.size.height * unit, alignment: .topLeading)
            .background(face.isTextView ? Color.black : Self.night)
            .clipShape(Capsule())
            .padding(width * 0.035)
            .background(Theme.frame, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 1))
            .environment(\.colorScheme, .dark)
            .dynamicTypeSize(.large)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spokenText)
    }

    private static let night = Color(red: 5 / 255, green: 14 / 255, blue: 22 / 255)
    private static let panel = Color(red: 32 / 255, green: 36 / 255, blue: 43 / 255)
    private static let credit = Color(red: 138 / 255, green: 148 / 255, blue: 163 / 255)
    private static let rest = Color(red: 185 / 255, green: 195 / 255, blue: 209 / 255)
    private static let status = Color(red: 1, green: 209 / 255, blue: 102 / 255)
    private static let chip = Color(red: 58 / 255, green: 63 / 255, blue: 71 / 255)

    private var screen: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if face.isTextView {
                textView
            } else {
                map
                if let destination { sign(of: destination) }
                at(75, 332, 42, 42) { MarkerDisc() }
                panelView
            }
            ForEach(Array(face.signs.enumerated()), id: \.offset) { _, sign in
                at(sign.left, sign.top, sign.size, sign.size) { RoadSign(sign: sign, unit: unit) }
            }
            at(46, 0, 100, 40) { clock }
        }
    }

    // MARK: - The map

    @ViewBuilder
    private var map: some View {
        switch ground {
        case .sample:
            SampleTown(isLight: isLight).frame(width: width, height: Self.size.height * unit)
        case let .picture(image):
            Image(uiImage: image).resizable().interpolation(.high)
                .frame(width: width, height: Self.size.height * unit)
        case let .tiles(viewport, images):
            CorridorPreviewView(viewport: viewport, images: images, isLight: isLight)
                .scaleEffect(unit, anchor: .topLeading)
                .frame(width: width, height: Self.size.height * unit, alignment: .topLeading)
        case .waiting:
            at(12, 262, 168, 40) {
                Text("ĐANG TẢI BẢN ĐỒ…").font(.system(size: 15 * unit, weight: .bold))
                    .foregroundStyle(Color(red: 93 / 255, green: 1, blue: 176 / 255))
            }
        }
    }

    @ViewBuilder
    private func sign(of destination: Destination) -> some View {
        switch destination {
        case let .pin(x, y):
            at(x - 14, y - 17, 28, 34) {
                Image(.place).resizable().scaledToFit().foregroundStyle(.white, Theme.stop)
            }
        case let .edge(x, y):
            at(x - 12, y - 12, 24, 24) {
                Image(.navigate).resizable().scaledToFit().foregroundStyle(Self.status)
                    .rotationEffect(.radians(atan2(Double(x - 96), Double(353 - y))))
            }
        }
    }

    // MARK: - The words

    private var panelView: some View {
        ZStack(alignment: .topLeading) {
            at(0, 376, 192, 114) { RoundedRectangle(cornerRadius: 24 * unit).fill(Self.panel) }
            if let maneuver = face.maneuver {
                at(17, 377, 44, 46) { ManeuverSign(maneuver: maneuver).foregroundStyle(.white) }
            }
            words(face.distance, 62, 377, 116, 41, weight: .bold)
            words(face.street, 19, 415, 154, 29, weight: .semibold)
            words(face.line, 35, 443, 122, 18, color: face.isStatus ? Self.status : Self.rest)
            at(65, 461, 62, 12) { Text("© Vietmap").font(.system(size: 9 * unit)).foregroundStyle(Self.credit) }
        }
    }

    private var textView: some View {
        ZStack(alignment: .topLeading) {
            if let maneuver = face.maneuver {
                at(57, 176, 77, 98) { ManeuverSign(maneuver: maneuver).foregroundStyle(.white) }
            }
            words(face.distance, 0, 268, 192, 56, weight: .bold)
            words(face.street, 10, 328, 172, 62, weight: .semibold, lines: 2)
            words(face.line, 10, 394, 172, 26, color: Self.status)
        }
    }

    private var clock: some View {
        TimelineView(.everyMinute) { context in
            Text(context.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute())
                .font(.system(size: 20 * unit, weight: .bold))
                .foregroundStyle(.white)
                .padding(.top, 5 * unit)
                .frame(width: 100 * unit, height: 40 * unit)
                .background(Self.chip, in: RoundedRectangle(cornerRadius: 18 * unit))
        }
    }

    private func words(
        _ label: BandFace.Label, _ left: Int, _ top: Int, _ width: Int, _ height: Int,
        weight: Font.Weight = .regular, color: Color = .white, lines: Int = 1
    ) -> some View {
        at(left, top, width, height) {
            Text(label.text)
                .font(.system(size: CGFloat(label.size) * unit, weight: weight))
                .foregroundStyle(color)
                .multilineTextAlignment(.center)
                .lineLimit(lines)
                .minimumScaleFactor(0.6)
        }
    }

    /// Something at a place that is given in pixels of the Band.
    private func at<Content: View>(
        _ left: Int, _ top: Int, _ width: Int, _ height: Int, @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .frame(width: CGFloat(width) * unit, height: CGFloat(height) * unit)
            .offset(x: CGFloat(left) * unit, y: CGFloat(top) * unit)
    }

    private var spokenText: String {
        var parts = [face.isTextView ? "Màn hình vòng, kiểu chữ" : "Màn hình vòng, kiểu bản đồ"]
        if let maneuver = face.maneuver, !face.distance.text.isEmpty {
            parts.append("\(face.distance.text), \(GuidanceText.action(maneuver))")
        }
        if !face.street.text.isEmpty { parts.append(face.street.text) }
        if !face.line.text.isEmpty { parts.append(face.line.text) }
        for sign in face.signs {
            switch sign.kind {
            case .roadLimit, .limit: parts.append("Giới hạn \(sign.text)")
            case .speed, .speeding: parts.append("Tốc độ \(sign.text) km/h")
            }
        }
        return parts.joined(separator: ", ")
    }
}

/// A limit with a red (or grey) ring, or a speed on a blue (or red) disc.
struct RoadSign: View {
    let sign: BandFace.Sign
    let unit: CGFloat

    private static let red = Color(red: 216 / 255, green: 35 / 255, blue: 42 / 255)
    private static let blue = Color(red: 20 / 255, green: 100 / 255, blue: 210 / 255)
    private static let grey = Color(red: 107 / 255, green: 114 / 255, blue: 128 / 255)
    private static let ink = Color(red: 17 / 255, green: 17 / 255, blue: 17 / 255)

    private var isSpeed: Bool { sign.kind == .speed || sign.kind == .speeding }
    private var rim: Color { isSpeed ? .white : sign.kind == .roadLimit ? Self.red : Self.grey }
    private var ground: Color { sign.kind == .speeding ? Self.red : isSpeed ? Self.blue : .white }

    var body: some View {
        VStack(spacing: 0) {
            Text(sign.text).font(.system(size: CGFloat(sign.textSize) * unit, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
            if let size = sign.unitSize {
                Text("km/h").font(.system(size: CGFloat(size) * unit, weight: .semibold)).padding(.top, -CGFloat(size) * unit * 0.35)
            }
        }
        .foregroundStyle(isSpeed ? .white : Self.ink)
        .frame(width: CGFloat(sign.size) * unit, height: CGFloat(sign.size) * unit)
        .background(ground, in: Circle())
        .overlay(Circle().strokeBorder(rim, lineWidth: CGFloat(sign.rim) * unit))
    }
}

/// The rider: a white disc with a blue arrow.
struct MarkerDisc: View {
    var body: some View {
        GeometryReader { area in
            let side = area.size.width
            ZStack {
                Circle().fill(.white)
                Circle().strokeBorder(Color(red: 139 / 255, green: 149 / 255, blue: 165 / 255), lineWidth: side * 0.03)
                RiderArrow().fill(Color(red: 20 / 255, green: 101 / 255, blue: 216 / 255))
                    .frame(width: side * 0.5, height: side * 0.6)
            }
        }
    }
}

private struct RiderArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.78))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

// MARK: - The turns

/// The arrow of a turn, drawn like the one on the Band.
struct ManeuverSign: View {
    let maneuver: NavigationManeuver
    var exit: Int?
    var direction: NavigationManeuver?

    var body: some View {
        GeometryReader { area in
            let side = min(area.size.width, area.size.height)
            ZStack {
                if maneuver == .arrive {
                    Image(.arrive).resizable().scaledToFit().frame(width: side * 0.8, height: side * 0.8)
                } else {
                    ManeuverShape(maneuver: maneuver, direction: direction)
                        .stroke(style: StrokeStyle(lineWidth: side * 0.11, lineCap: .round, lineJoin: .round))
                        .frame(width: side, height: side)
                }
                if maneuver == .roundabout, let exit {
                    Text("\(exit)").font(.system(size: side * 0.24, weight: .bold)).offset(y: side * 0.1)
                }
            }
            .frame(width: area.size.width, height: area.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Lines on a grid of 24 × 24.
private struct ManeuverShape: Shape {
    let maneuver: NavigationManeuver
    let direction: NavigationManeuver?

    func path(in rect: CGRect) -> Path {
        var path = Path()
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 24, y: rect.minY + rect.height * y / 24)
        }
        func line(_ places: [(Double, Double)]) {
            for (index, place) in places.enumerated() {
                if index == 0 { path.move(to: point(place.0, place.1)) } else { path.addLine(to: point(place.0, place.1)) }
            }
        }
        switch maneuver {
        case .straight, .arrive:
            line([(12, 21), (12, 3.5)])
            line([(6.5, 9), (12, 3.5), (17.5, 9)])
        case .left, .right:
            // Drawn for the right; the left is its mirror image.
            func x(_ value: Double) -> Double { maneuver == .right ? value : 24 - value }
            line([(x(5.5), 20.5), (x(5.5), 11)])
            path.addQuadCurve(to: point(x(8.5), 8), control: point(x(5.5), 8))
            path.addLine(to: point(x(19.5), 8))
            line([(x(15), 3.5), (x(19.5), 8), (x(15), 12.5)])
        case .uTurn:
            line([(17.5, 20.5), (17.5, 9)])
            path.addArc(center: point(12, 9), radius: rect.width * 5.5 / 24, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: true)
            path.addLine(to: point(6.5, 17))
            line([(2.5, 13), (6.5, 17), (10.5, 13)])
        case .roundabout:
            let radius = 5.0
            path.addEllipse(in: CGRect(origin: point(12 - radius, 14.5 - radius), size: CGSize(width: rect.width * radius / 12, height: rect.height * radius / 12)))
            line([(12, 19.5), (12, 22.5)])
            switch direction {
            case .left: line([(7, 14.5), (1.5, 14.5)]); line([(4, 12), (1.5, 14.5), (4, 17)])
            case .right: line([(17, 14.5), (22.5, 14.5)]); line([(20, 12), (22.5, 14.5), (20, 17)])
            default: line([(12, 9.5), (12, 2)]); line([(9, 5), (12, 2), (15, 5)])
            }
        }
        return path
    }
}

// MARK: - A town for the preview

/// Streets, a park and a route that turns right, so that the owner sees each setting without a ride.
struct SampleTown: View {
    let isLight: Bool

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 192, y: size.height / 490)
            let ground = CGRect(x: 0, y: 0, width: 192, height: 490)
            context.fill(Path(ground), with: .color(isLight ? Self.rgb(0xF2F0EA) : Self.rgb(0x0B1A22)))
            var park = Path()
            park.addRoundedRect(in: CGRect(x: -20, y: 236, width: 82, height: 92), cornerSize: CGSize(width: 10, height: 10))
            context.fill(park, with: .color(isLight ? Self.rgb(0xCDE8C6) : Self.rgb(0x123024)))
            for block in Self.blocks { context.fill(Path(block), with: .color(isLight ? Self.rgb(0xE4DFD5) : Self.rgb(0x13262F))) }
            let streets = Self.streets, edge = isLight ? Self.rgb(0xD5D0C5) : Self.rgb(0x0A151B)
            for street in streets { context.stroke(street.path, with: .color(edge), lineWidth: street.width + 3) }
            for street in streets {
                let color = street.isMain ? (isLight ? Self.rgb(0xFBDD85) : Self.rgb(0x4A5F3A)) : (isLight ? .white : Self.rgb(0x2A434F))
                context.stroke(street.path, with: .color(color), lineWidth: street.width)
            }
            let style = StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round)
            let core = StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            let gone = Self.line([(96, 353), (96, 490)]), route = Self.line([(96, 353), (96, 214), (200, 160)])
            context.stroke(gone, with: .color(isLight ? Self.rgb(0x6B7686) : Self.rgb(0x1C2B32)), style: style)
            context.stroke(gone, with: .color(isLight ? Self.rgb(0xA3ADBB) : Self.rgb(0x5A6B82)), style: core)
            context.stroke(route, with: .color(isLight ? Self.rgb(0x0B4FA8) : Self.rgb(0x071622)), style: style)
            context.stroke(route, with: .color(isLight ? Self.rgb(0x1F74EE) : Self.rgb(0x168CFF)), style: core)
        }
    }

    private static func rgb(_ value: UInt32) -> Color {
        Color(red: Double(value >> 16 & 255) / 255, green: Double(value >> 8 & 255) / 255, blue: Double(value & 255) / 255)
    }

    private static func line(_ places: [(Double, Double)]) -> Path {
        var path = Path()
        path.addLines(places.map { CGPoint(x: $0.0, y: $0.1) })
        return path
    }

    private static let blocks: [CGRect] = [
        CGRect(x: 14, y: 60, width: 56, height: 44), CGRect(x: 122, y: 54, width: 52, height: 60),
        CGRect(x: 122, y: 226, width: 50, height: 40), CGRect(x: 126, y: 292, width: 46, height: 62),
        CGRect(x: 16, y: 150, width: 48, height: 46), CGRect(x: 20, y: 366, width: 44, height: 50),
    ]

    private struct Street { let path: Path, width: CGFloat, isMain: Bool }

    private static let streets: [Street] = [
        Street(path: line([(96, -10), (96, 500)]), width: 17, isMain: false),
        Street(path: line([(-10, 270), (206, 157)]), width: 17, isMain: false),
        Street(path: line([(-10, 140), (206, 26)]), width: 22, isMain: true),
        Street(path: line([(-10, 392), (206, 279)]), width: 13, isMain: false),
        Street(path: line([(182, -10), (182, 500)]), width: 11, isMain: false),
        Street(path: line([(6, -10), (6, 500)]), width: 11, isMain: false),
    ]
}
