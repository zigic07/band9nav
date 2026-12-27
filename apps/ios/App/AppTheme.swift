import SwiftUI
import UIKit

/// The colours of the app, each for the light and for the dark appearance of the iPhone.
enum Theme {
    static let ground = color(0xEEF1F6, 0x0F1217)
    static let card = color(0xFFFFFF, 0x1B2028)
    static let ink = color(0x12161D, 0xF2F4F8)
    static let sub = color(0x566070, 0xA6B0BF)
    static let line = color(0xE3E7EE, 0x2C323C)
    static let accent = color(0x1465D8, 0x5C9DFF)
    static let tint = color(0xE2ECFC, 0x1B2C47)
    static let red = color(0xC81E25, 0xFF6B70)
    static let redTint = color(0xFCE8E8, 0x3A1D20)
    static let green = color(0x14632F, 0x57CC83)
    static let greenTint = color(0xDFF3E5, 0x17301F)
    static let amber = color(0x8A4B00, 0xFFB95C)
    static let amberTint = color(0xFDF0DA, 0x33270F)
    /// Behind white text.
    static let fill = color(0x1465D8, 0x1F6FE0)
    static let stop = color(0xC81E25, 0xC92A31)
    /// The banner over the map and the frame of the Band are dark in both.
    static let banner = color(0x20242B, 0x20242B)
    static let frame = color(0x0C0E12, 0x000000)

    static let blueTile = color(0x1465D8, 0x1F6FE0)
    static let greenTile = color(0x1C8A43, 0x1C8A43)
    static let orangeTile = color(0xC2570C, 0xC2570C)
    static let violetTile = color(0x6D4FC4, 0x7A5CD0)
    static let roseTile = color(0xB4235A, 0xBF2F66)
    static let redTile = color(0xC81E25, 0xC92A31)
    static let slateTile = color(0x4B5768, 0x566274)

    static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ value: UInt32) -> UIColor {
        UIColor(red: CGFloat(value >> 16 & 255) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }
}

/// Every sign of the system that the app uses, so that a test can ask iOS for all of them.
enum Symbol: String, CaseIterable {
    case watch = "applewatch", navigate = "location.north.fill", settings = "gearshape.fill"
    case battery = "battery.100", sliders = "slider.horizontal.3", app = "checkmark.square", info = "info.circle"
    case vibration = "iphone.radiowaves.left.and.right", help = "questionmark.circle", log = "doc.text"
    case map, limit = "minus.circle", speed = "speedometer", turn = "arrow.turn.up.right", arrive = "mappin.and.ellipse"
    case key, lock, place = "mappin.circle.fill", car = "car.fill", text = "textformat"
    case more = "ellipsis", search = "magnifyingglass", close = "xmark", next = "chevron.right", up = "chevron.up"
    case whole = "arrow.up.left.and.arrow.down.right", here = "location.fill", awake = "sun.max", trash
    case warning = "exclamationmark.triangle.fill", done = "checkmark.circle.fill", export = "square.and.arrow.up"
    case retry = "arrow.clockwise", list = "list.bullet", link = "antenna.radiowaves.left.and.right"
}

extension Image {
    init(_ symbol: Symbol) { self.init(systemName: symbol.rawValue) }
}

// MARK: - Blocks

/// A white block with round corners.
struct Card<Content: View>: View {
    var padding: CGFloat = 14
    var color = Theme.card
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// Rows below each other on one block, with a `RowLine` between them.
struct RowGroup<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct RowLine: View {
    var indent: CGFloat = 58
    var body: some View { Theme.line.frame(height: 1).padding(.leading, indent) }
}

/// The white sign on a coloured square at the beginning of a row.
struct Tile: View {
    let symbol: Symbol
    let color: Color

    var body: some View {
        Image(symbol)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 32, height: 32)
            .background(color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// A title, and smaller below it what it means.
struct RowText: View {
    let title: String
    var detail = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.callout.weight(.medium)).foregroundStyle(Theme.ink)
            if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(Theme.sub) }
        }
        .multilineTextAlignment(.leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// The inside of a row that opens a page.
struct RowLabel: View {
    let symbol: Symbol
    let color: Color
    let title: String
    var detail = ""
    var value = ""

    var body: some View {
        HStack(spacing: 12) {
            Tile(symbol: symbol, color: color)
            RowText(title: title, detail: detail)
            Spacer(minLength: 8)
            if !value.isEmpty { Text(value).font(.subheadline).foregroundStyle(Theme.sub).multilineTextAlignment(.trailing) }
            Image(.next).font(.footnote.weight(.semibold)).foregroundStyle(Theme.sub).accessibilityHidden(true)
        }
        .padding(.vertical, 9)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .frame(minHeight: 52)
        .contentShape(Rectangle())
    }
}

struct SwitchRow: View {
    let title: String
    var detail = ""
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { RowText(title: title, detail: detail) }
            .tint(Theme.fill)
            .padding(.vertical, 9)
            .padding(.horizontal, 14)
            .frame(minHeight: 58)
    }
}

/// The round buttons. One screen has at most one filled one besides "Dừng".
struct PillStyle: ButtonStyle {
    enum Kind { case main, stop, quiet }

    var kind = Kind.main
    var height: CGFloat = 44
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(height > 50 ? .headline : .subheadline.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .frame(minHeight: height)
            .foregroundStyle(kind == .quiet ? Theme.accent : .white)
            .background(ground, in: Capsule())
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.45)
            .contentShape(Capsule())
    }

    private var ground: Color {
        switch kind {
        case .main: Theme.fill
        case .stop: Theme.stop
        case .quiet: Theme.card
        }
    }
}

/// A round button that lies on the map.
struct MapButton: View {
    let symbol: Symbol
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink)
                .frame(width: 46, height: 46)
                .background(Theme.card, in: Circle())
                .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
        }
        .accessibilityLabel(label)
    }
}

/// The inside of a page of "Đồng hồ" or "Cài đặt". It scrolls, and its end stays above the bar with the tabs.
struct PageScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 20)
        }
        .aboveTabBar()
        .background(Theme.ground)
        .scrollDismissesKeyboard(.interactively)
    }
}

extension View {
    /// Room for the bar with the tabs, which lies over every page.
    func aboveTabBar() -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: AppTabBar.room) }
    }

    /// A page of system rows in the colours of the app.
    func formPage(_ title: String) -> some View {
        scrollContentBackground(.hidden)
            .background(Theme.ground)
            .aboveTabBar()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - The bar with the tabs

struct AppTabBar: View {
    static let height: CGFloat = 64
    /// Its height with the free space around it.
    static let room: CGFloat = 80

    let selection: AppRouter.Tab
    let choose: (AppRouter.Tab) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppRouter.Tab.allCases, id: \.self) { tab in
                Button { choose(tab) } label: { item(tab) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selection == tab ? [.isSelected] : [])
                    .accessibilityIdentifier("tab.\(tab.rawValue)")
            }
        }
        .padding(5)
        .frame(maxWidth: 340)
        .frame(height: Self.height)
        .background(Theme.card, in: Capsule())
        .shadow(color: .black.opacity(0.18), radius: 11, y: 4)
        .padding(.horizontal, 24)
        .padding(.bottom, 6)
    }

    private func item(_ tab: AppRouter.Tab) -> some View {
        VStack(spacing: 3) {
            Image(tab.symbol).font(.system(size: 19, weight: .medium)).frame(height: 23)
            Text(tab.title).font(.system(size: 11, weight: .semibold))
        }
        .foregroundStyle(selection == tab ? Theme.accent : Theme.ink)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(selection == tab ? Theme.tint : .clear, in: Capsule())
        .contentShape(Capsule())
    }
}
