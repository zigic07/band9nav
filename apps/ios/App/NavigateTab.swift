import SwiftUI
import UIKit
import BlueBandMapCore

/// The second tab: a map over the whole screen, the choice of a route on it, and the ride.
struct NavigateTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed
    @ObservedObject var router: AppRouter
    @State private var camera = MapCamera.follow
    @State private var overviews = 0
    @State private var topHeight: CGFloat = 0
    @State private var bottomHeight: CGFloat = 0

    private var isRiding: Bool { model.isNavigationRunning }
    private var hasArrived: Bool { !isRiding && model.navigationState == .arrived }

    var body: some View {
        GeometryReader { screen in
            ZStack {
                LargeMap(model: model, feed: feed, router: router, covered: covered(screen.safeAreaInsets), camera: $camera)
                    .ignoresSafeArea()
                VStack(spacing: 0) {
                    top
                        .padding(.horizontal, 12)
                        .padding(.top, 8)
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { topHeight = $0 })
                    middle
                    bottom
                        .onGeometryChange(for: CGFloat.self, of: { $0.size.height }, action: { bottomHeight = $0 })
                }
            }
        }
        .background(Theme.ground)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .onChange(of: model.routeOffer != nil) { _, hasRoutes in
            if hasRoutes { showWhole() } else { camera = .follow }
        }
        .onChange(of: isRiding) { _, _ in camera = .follow }
        .task(id: camera) {
            // A rider has no hand free to lead the map back.
            guard isRiding, camera != .follow else { return }
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled, isRiding { camera = .follow }
        }
    }

    private func showWhole() {
        overviews += 1
        camera = .overview(overviews)
    }

    /// The panels lie on the map; what it follows belongs into the free part between them.
    private func covered(_ safe: SwiftUI.EdgeInsets) -> UIEdgeInsets {
        UIEdgeInsets(top: safe.top + topHeight, left: 0, bottom: safe.bottom + bottomHeight, right: 0)
    }

    // MARK: - Above the map

    private var top: some View {
        VStack(spacing: 10) {
            if isRiding || hasArrived {
                TurnBanner(update: model.isTestRunning ? nil : feed.update, state: model.isTestRunning ? "Đang test tự động" : model.rideStateText,
                           isWaiting: isRiding) {
                    if !model.navigationInstructions.isEmpty { router.sheet = .steps }
                }
            } else {
                SearchField(model: model, router: router)
            }
            ErrorCard(model: model, router: router)
            if model.locationNeedsSettings, !model.isTestRunning {
                Card(color: Theme.amberTint) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("App cần quyền Vị trí và Vị trí chính xác để dẫn đường.").font(.subheadline).foregroundStyle(Theme.ink)
                        Button("Mở Cài đặt vị trí") { router.openSystemSettings() }.buttonStyle(PillStyle(kind: .quiet))
                    }
                }
            }
        }
    }

    // MARK: - On the map

    private var middle: some View {
        ZStack {
            HStack(alignment: .top) {
                if isRiding { RideSigns(feed: feed) } else if !hasArrived { SpeedBox(model: model, feed: feed) }
                Spacer()
                if isRiding { rideButtons }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack(alignment: .bottom) {
                Text("© Vietmap © OpenStreetMap")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(model.showsLightMap ? Color.black.opacity(0.72) : Color.white.opacity(0.8))
                    .padding(.leading, 26)
                    .allowsHitTesting(false)
                Spacer()
                if !isRiding { mapButtons }
            }
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private var rideButtons: some View {
        VStack(spacing: 10) {
            MapButton(symbol: .whole, label: "Xem cả tuyến") { showWhole() }
            MapButton(symbol: .here, label: "Về vị trí của tôi") { camera = .follow }
            MapButton(symbol: .watch, label: "Mở thẻ Đồng hồ") { router.tab = .watch }
        }
    }

    private var mapButtons: some View {
        VStack(spacing: 10) {
            MapButton(symbol: .map, label: model.showsLightMap ? "Đổi sang bản đồ nền tối" : "Đổi sang bản đồ nền sáng") {
                model.bandDisplay.mapTheme = model.showsLightMap ? .dark : .light
            }
            MapButton(symbol: .here, label: "Vị trí của tôi") { camera = .follow }
        }
    }

    // MARK: - Below the map

    @ViewBuilder
    private var bottom: some View {
        if model.isTestRunning {
            Panel(isAboveTabBar: false) { TestPanel(model: model) }
        } else if isRiding {
            Panel(isAboveTabBar: false) { RidePanel(model: model, feed: feed) }
        } else if hasArrived {
            Panel(isAboveTabBar: false) { ArrivedPanel(model: model) }
        } else if model.destination != nil {
            Panel(isAboveTabBar: true) { RoutePanel(model: model, router: router) }
        } else {
            Color.clear.frame(height: AppTabBar.room)
        }
    }
}

/// White, with round corners at the top, down to the edge of the screen.
private struct Panel<Content: View>: View {
    let isAboveTabBar: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 16)
            .padding(.top, 18)
            .padding(.bottom, isAboveTabBar ? AppTabBar.room + 8 : 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .top) {
                UnevenRoundedRectangle(topLeadingRadius: 28, topTrailingRadius: 28, style: .continuous)
                    .fill(Theme.card)
                    .shadow(color: .black.opacity(0.16), radius: 10, y: -3)
                    .ignoresSafeArea(edges: .bottom)
            }
    }
}

// MARK: - Search and speed

private struct SearchField: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        HStack(spacing: 0) {
            Button { router.sheet = .placeSearch } label: {
                HStack(spacing: 10) {
                    Image(.search).foregroundStyle(Theme.sub)
                    Text(model.destinationTitle?.name ?? "Tìm điểm đến")
                        .fontWeight(model.destination == nil ? .medium : .semibold)
                        .foregroundStyle(model.destination == nil ? Theme.sub : Theme.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(model.destinationTitle.map { "Đổi điểm đến, đang chọn \($0.name)" } ?? "Tìm điểm đến")
            .accessibilityIdentifier("destination.search")
            if model.destination != nil {
                Button { model.clearDestination() } label: {
                    Image(.close).font(.callout.weight(.semibold)).foregroundStyle(Theme.sub)
                        .frame(width: 48, height: 50).contentShape(Rectangle())
                }
                .accessibilityLabel("Xóa điểm đến")
            }
        }
        .buttonStyle(.plain)
        .font(.callout)
        .background(Theme.card, in: Capsule())
        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
    }
}

private struct SpeedBox: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed

    var body: some View {
        if let position = feed.position {
            // iOS gives no speed to somebody who stands still.
            let speed = RideSpeed.kilometersPerHour(metersPerSecond: position.speed, correction: model.bandDisplay.speedCorrection) ?? 0
            VStack(spacing: 0) {
                Text("\(speed)").font(.system(size: 21, weight: .heavy)).foregroundStyle(Theme.ink)
                Text("km/h").font(.system(size: 11)).foregroundStyle(Theme.sub)
            }
            .frame(width: 58, height: 58)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Tốc độ hiện tại \(speed) km/h")
        } else if model.hasTileMapKey, !model.locationNeedsSettings {
            Text("Đang tìm GPS…").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink)
                .padding(.horizontal, 12).frame(minHeight: 34)
                .background(Theme.card, in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
    }
}

/// The same signs as on the Band.
private struct RideSigns: View {
    @ObservedObject var feed: RideFeed

    var body: some View {
        VStack(spacing: 6) {
            if let update = feed.update {
                ForEach(Array(BandFace(update).signs.enumerated()), id: \.offset) { _, sign in
                    RoadSign(sign: sign, unit: 66 / CGFloat(sign.size))
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(sign.unitSize == nil ? "Giới hạn \(sign.text) km/h" : "Tốc độ \(sign.text) km/h")
                }
            }
        }
        .shadow(color: .black.opacity(0.28), radius: 4, y: 2)
    }
}

// MARK: - The next turn

private struct TurnBanner: View {
    /// Nil until there is guidance.
    let update: NavigationUpdate?
    let state: String
    let isWaiting: Bool
    let showSteps: () -> Void

    var body: some View {
        Button(action: showSteps) {
            HStack(spacing: 18) {
                if let update {
                    ManeuverSign(maneuver: update.status == .arrived ? .arrive : update.maneuver,
                                 exit: update.roundaboutExit, direction: update.roundaboutDirection)
                        .frame(width: 58, height: 58)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(update.status == .arrived ? "Đã đến nơi" : GuidanceText.distance(update))
                            .font(.system(size: update.status == .arrived ? 28 : 36, weight: .heavy))
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if update.status != .arrived {
                            Text(words(update)).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                        }
                    }
                } else {
                    if isWaiting { ProgressView().tint(.white) }
                    Text(state).font(.title3.weight(.bold)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 98, alignment: .leading)
            .background(Theme.banner, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: .black.opacity(0.32), radius: 9, y: 5)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Mở danh sách các bước")
        .accessibilityIdentifier("navigation.turn")
    }

    private func words(_ update: NavigationUpdate) -> String {
        let street = GuidanceText.street(update.street, after: update.maneuver)
        return GuidanceText.action(update.maneuver, roundaboutExit: update.roundaboutExit) + (street.isEmpty ? "" : " " + street)
    }
}

// MARK: - The choice of a route

private struct RoutePanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title = model.destinationTitle {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title.name).font(.title3.weight(.heavy)).foregroundStyle(Theme.ink).lineLimit(2)
                    if !title.address.isEmpty { Text(title.address).font(.subheadline).foregroundStyle(Theme.sub).lineLimit(1) }
                }
            }
            vehicles
            routes
            startArea
            if model.performanceMapMode == .full || model.performanceVisualMarker {
                Button("Đang bật tùy chọn đo hiệu năng, bản đồ trên vòng có thể khác thường") { router.open(.tools) }
                    .font(.footnote).foregroundStyle(Theme.amber)
            }
        }
    }

    private var vehicles: some View {
        HStack(spacing: 4) {
            ForEach(RouteVehicle.allCases, id: \.self) { vehicle in
                let isOn = model.routeVehicle == vehicle
                Button { model.routeVehicle = vehicle } label: {
                    HStack(spacing: 7) {
                        if vehicle == .car { Image(.car) } else { MotorcycleSign().frame(width: 24, height: 18) }
                        Text(vehicle.title)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(isOn ? Theme.card : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(isOn ? 0.14 : 0), radius: 2, y: 1)
                    .contentShape(Rectangle())
                }
                .accessibilityAddTraits(isOn ? [.isSelected] : [])
            }
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(Theme.ground, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
    }

    @ViewBuilder
    private var routes: some View {
        if let offer = model.routeOffer {
            HStack(spacing: 9) {
                ForEach(offer.routes.indices, id: \.self) { index in
                    RouteCard(route: offer.routes[index], isPicked: index == offer.pickedIndex) { model.pickRoute(index) }
                }
            }
        } else if model.isFindingRoutes {
            HStack(spacing: 10) {
                ProgressView()
                Text("Đang tìm tuyến…").font(.subheadline).foregroundStyle(Theme.sub)
            }
            .frame(minHeight: 44)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                if let message = model.routeMessage {
                    Text(message).font(.subheadline).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
                }
                Button { model.findRoutes() } label: {
                    Label(model.routeMessage == nil ? "Xem các tuyến" : "Tìm lại", systemImage: Symbol.retry.rawValue)
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 40)
                .accessibilityIdentifier("routes.find")
            }
        }
    }

    // MARK: - Start, or what is missing for it

    @ViewBuilder
    private var startArea: some View {
        if !model.hasServiceKey {
            missing("Chưa có Service/API key của Vietmap nên chưa tìm đường được.", "Mở khóa Vietmap") { router.open(.vietmapKeys) }
        } else {
            switch model.bandLink {
            case .on: startButton
            case .off:
                missing("Chưa kết nối với vòng.", "Kết nối vòng") {
                    if model.rememberedBand == nil { router.sheet = .bandPicker } else { Task { await model.connectToRememberedBand() } }
                }
            case .lost: missing("Vòng đã ngắt kết nối.", "Nối lại") { Task { await model.reconnect() } }
            case .scanning, .connecting, .closing:
                HStack(spacing: 10) {
                    ProgressView()
                    Text(model.bandLinkText).font(.subheadline).foregroundStyle(Theme.sub)
                }
                .frame(minHeight: 54)
            }
        }
    }

    private var startButton: some View {
        let isBusy = model.isStartingNavigation || model.bandActivationStatus != nil
        return Button { Task { await model.startNavigationOpeningBandApplication() } } label: {
            HStack(spacing: 10) {
                if isBusy { ProgressView().tint(.white) } else { Image(.watch) }
                Text(model.bandActivationStatus ?? (model.isStartingNavigation ? "Đang mở app trên vòng…" : "Bắt đầu dẫn đường"))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(PillStyle(height: 54))
        .disabled(isBusy)
        .accessibilityIdentifier("navigation.start")
    }

    private func missing(_ reason: String, _ title: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(reason).font(.subheadline).foregroundStyle(Theme.sub).fixedSize(horizontal: false, vertical: true)
            Button(action: action) { Text(title).frame(maxWidth: .infinity) }.buttonStyle(PillStyle(height: 54))
        }
    }
}

private struct RouteCard: View {
    let route: RoutePlan
    let isPicked: Bool
    let pick: () -> Void

    private var distance: String { RideTrip.distance(route.distanceMeters) ?? "" }
    private var time: String? { route.durationSeconds.flatMap(RideTrip.time) }

    var body: some View {
        Button(action: pick) {
            VStack(alignment: .leading, spacing: 3) {
                Text(time ?? distance).font(.headline.weight(.heavy)).foregroundStyle(isPicked ? Theme.accent : Theme.ink)
                if time != nil { Text(distance).font(.footnote).foregroundStyle(Theme.sub) }
            }
            .lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 68, alignment: .leading)
            .background(isPicked ? Theme.tint : Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(isPicked ? Theme.accent : Theme.line, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? [.isButton, .isSelected] : [.isButton])
    }
}

/// iOS 17 has no sign for it.
struct MotorcycleSign: View {
    var body: some View {
        MotorcycleShape().stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)).accessibilityHidden(true)
    }
}

/// Lines on a grid of 24 × 16.
private struct MotorcycleShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: Double, _ y: Double) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x / 24, y: rect.minY + rect.height * y / 16)
        }
        var path = Path()
        for center in [5.0, 19.0] {
            path.addEllipse(in: CGRect(x: point(center - 3.5, 0).x, y: point(0, 8.5).y, width: rect.width * 7 / 24, height: rect.height * 7 / 16))
        }
        path.addLines([point(5, 12), point(8.5, 6), point(15.5, 6), point(12.5, 12), point(8.5, 12)])
        path.addLines([point(12.5, 1), point(15.5, 1), point(19, 12)])
        return path
    }
}

// MARK: - The ride

private struct RidePanel: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed

    private struct Status { let text: String, color: Color }

    private var status: Status {
        if model.isLinkLost || model.bandLink != .on { return Status(text: "Mất kết nối với vòng", color: Theme.red) }
        if [.gpsLow, .limitedMap, .rerouting].contains(model.navigationState) { return Status(text: model.rideStateText, color: Theme.amber) }
        if model.bandPage?.isHidden == true { return Status(text: "Vòng đang ở mặt đồng hồ", color: Theme.amber) }
        guard feed.shown != nil else { return Status(text: "Đang gửi sang vòng…", color: Theme.amber) }
        return model.bandDisplay.view == .map ? Status(text: "Vòng đang hiện bản đồ", color: Theme.green)
            : Status(text: "Vòng đang hiện chữ, không có bản đồ", color: Theme.amber)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(time ?? distance ?? model.rideStateText).font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                    Text(details).font(.subheadline).foregroundStyle(Theme.sub)
                }
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
                Button { model.stopNavigation() } label: { Text("Dừng").frame(minWidth: 84) }
                    .buttonStyle(PillStyle(kind: .stop, height: 54))
                    .accessibilityIdentifier("navigation.stop")
            }
            HStack(spacing: 8) {
                Circle().fill(status.color).frame(width: 8, height: 8)
                Text(status.text).font(.subheadline.weight(.semibold)).foregroundStyle(status.color)
                Spacer(minLength: 0)
                if model.bandDisplay.view == .text {
                    Button("Hiện bản đồ") { model.bandDisplay.view = .map }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                }
            }
            .frame(minHeight: 30)
        }
    }

    private var time: String? { feed.rest?.seconds.flatMap(RideTrip.time) }
    private var distance: String? { feed.rest.flatMap { RideTrip.distance($0.meters) } }

    private var details: String {
        guard let time = feed.rest?.seconds, let distance, time.isFinite, time < 360_000 else { return model.destinationTitle?.name ?? "" }
        return "\(distance) · đến lúc \(Date().addingTimeInterval(time).formatted(date: .omitted, time: .shortened))"
    }
}

private struct ArrivedPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Đã đến nơi").font(.title2.weight(.heavy)).foregroundStyle(Theme.ink)
                Text(model.destinationTitle?.name ?? "").font(.subheadline).foregroundStyle(Theme.sub).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.stopNavigation() } label: { Text("Xong").frame(minWidth: 84) }
                .buttonStyle(PillStyle(height: 54))
                .accessibilityIdentifier("navigation.done")
        }
    }
}

private struct TestPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Đang test tự động").font(.headline).foregroundStyle(Theme.ink)
                Text(model.automaticTestStatus).font(.footnote).foregroundStyle(Theme.sub).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { model.stopNavigation() } label: { Text("Dừng").frame(minWidth: 84) }
                .buttonStyle(PillStyle(kind: .stop, height: 54))
                .accessibilityIdentifier("navigation.stop")
        }
    }
}

// MARK: - The map itself

/// The map library draws with OpenGL, which a later iOS may refuse and then end the app. If the app ended
/// while the map was being opened, the map is not opened again by itself, and the rest stays usable.
@MainActor
final class MapOpening: ObservableObject {
    static let key = "mapIsOpening"
    private let defaults: UserDefaults
    private var limit: Task<Void, Never>?
    @Published private(set) var isHeld: Bool

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isHeld = defaults.bool(forKey: Self.key)
    }

    func began() {
        defaults.set(true, forKey: Self.key)
        defaults.synchronize()
        limit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { self?.ended() }
        }
    }

    /// It is drawn, or something else than the map was the reason.
    func ended() {
        limit?.cancel()
        limit = nil
        // As long as the map is held it is not opened, so nothing has been learnt about it.
        if !isHeld { defaults.removeObject(forKey: Self.key) }
    }

    /// The owner wants to try it again.
    func release() {
        isHeld = false
        ended()
    }
}

private struct LargeMap: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed
    @ObservedObject var router: AppRouter
    let covered: UIEdgeInsets
    @Binding var camera: MapCamera
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var opening = MapOpening()
    @State private var hasBeenOpen = false
    @State private var failure: Int?
    @State private var attempt = 0

    /// Outside of these two it must neither be created nor changed.
    private var isActive: Bool { router.tab == .navigate && scenePhase == .active }

    var body: some View {
        ZStack {
            Theme.ground
            if let style = model.mapStyleURL {
                if opening.isHeld {
                    note("Lần trước app bị đóng khi đang mở bản đồ. Dẫn đường trên vòng vẫn dùng được khi chưa mở bản đồ này.", "Mở bản đồ") {
                        opening.release()
                    }
                } else if hasBeenOpen {
                    map(style)
                    if let failure {
                        note("Chưa tải được bản đồ (mã \(failure)). Hãy kiểm tra mạng và TileMap key.", "Tải lại") {
                            self.failure = nil
                            attempt += 1
                        }
                    }
                }
            } else {
                note("Cần TileMap key của Vietmap để hiện bản đồ.", "Mở khóa Vietmap") { router.open(.vietmapKeys) }
            }
        }
        .onChange(of: isActive, initial: true) { _, isActive in
            if isActive { hasBeenOpen = true } else { opening.ended() }
        }
        .onChange(of: model.mapStyleURL) { _, _ in failure = nil }
    }

    private func map(_ style: URL) -> some View {
        VietmapMapView(
            styleURL: style, scene: feed.scene, badges: badges, position: feed.position,
            isActive: isActive, isRiding: feed.isRiding, isLight: model.showsLightMap, covered: covered, camera: $camera,
            onOpen: { opening.began() }, onPick: { model.pickRoute($0) },
            onLoad: { code in
                opening.ended()
                failure = code
            }
        )
        .id(attempt)
        .accessibilityIdentifier("navigation.map")
    }

    private var badges: [MapBadge] {
        var result: [MapBadge] = []
        if let offer = model.routeOffer, !model.isNavigationRunning {
            for (index, place) in offer.labelPlaces.enumerated() where offer.routes.indices.contains(index) {
                let route = offer.routes[index]
                guard let label = route.durationSeconds.flatMap(RideTrip.time) ?? RideTrip.distance(route.distanceMeters) else { continue }
                result.append(MapBadge(place: place, kind: .route(index: index, time: label, isPicked: index == offer.pickedIndex)))
            }
        }
        if let destination = feed.scene.destination { result.append(MapBadge(place: destination, kind: .destination)) }
        return result
    }

    private func note(_ text: String, _ title: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 14) {
            Text(text).font(.subheadline).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
            Button(title, action: action).buttonStyle(PillStyle())
        }
        .padding(20)
        .frame(maxWidth: 300)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
    }
}
