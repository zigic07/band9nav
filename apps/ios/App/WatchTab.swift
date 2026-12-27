import SwiftUI
import UIKit
import BlueBandCore
import BlueBandMapCore

/// The first tab: is the Band connected, what does it show, and what can be done with it.
struct WatchTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        NavigationStack(path: $router.watchPath) {
            PageScroll {
                header
                bandRow
                ErrorCard(model: model, router: router)
                Card(padding: 0) {
                    SwitchRow(title: "HUD khi không dẫn đường", detail: "Vẫn hiện bản đồ và tốc độ, hao pin hơn",
                              isOn: $model.bandDisplay.showsWithoutRoute)
                }
                HStack(alignment: .top, spacing: 12) {
                    LiveBandPicture(model: model, feed: model.feed)
                    VStack(spacing: 11) {
                        tiles
                        RideCard(model: model, feed: model.feed, router: router)
                    }
                }
                links
                Text("Vòng chỉ nhận một app mỗi lúc. Đóng hẳn Mi Fitness trước khi kết nối.")
                    .font(.footnote).foregroundStyle(Theme.sub).padding(.horizontal, 6)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppRouter.Page.self) { PageView(page: $0, model: model, router: router) }
        }
    }

    private var header: some View {
        HStack {
            Text("Đồng hồ").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink).accessibilityAddTraits(.isHeader)
            Spacer()
            LinkPill(link: model.bandLink)
        }
        .padding(.top, 4)
    }

    // MARK: - The Band and its buttons

    private var bandRow: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(model.rememberedBand?.name ?? "Xiaomi Smart Band 9").font(.headline).foregroundStyle(Theme.ink).lineLimit(1)
                Text(model.bandLinkText).font(.footnote).foregroundStyle(isRefused ? Theme.red : Theme.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            connectButton
            menu
        }
    }

    private var isRefused: Bool {
        if case .failed = model.rpkState { return true }
        return false
    }

    @ViewBuilder
    private var connectButton: some View {
        switch model.bandLink {
        case .off:
            Button("Kết nối") {
                if model.rememberedBand == nil { router.sheet = .bandPicker } else { Task { await model.connectToRememberedBand() } }
            }
            .buttonStyle(PillStyle())
        case .lost:
            Button("Nối lại") { Task { await model.reconnect() } }.buttonStyle(PillStyle())
        case .scanning, .closing:
            ProgressView().frame(width: 44, height: 44)
        case .connecting:
            Button("Hủy") { Task { await model.disconnect() } }.buttonStyle(PillStyle(kind: .quiet))
        case .on:
            Button("Ngắt") { router.stop(model, thenDisconnect: true) }.buttonStyle(PillStyle(kind: .quiet))
        }
    }

    private var isBusy: Bool {
        model.isOpeningBandApplication || model.isStartingNavigation || model.bandActivationStatus != nil
    }

    private var menu: some View {
        Menu {
            Button { Task { await model.openBandApplication() } } label: {
                Text("Mở app trên vòng"); Text("Khi vòng đang ở mặt đồng hồ"); Image(.app)
            }
            .disabled(model.bandLink != .on || isBusy)
            .accessibilityIdentifier("band.launch")
            Button { Task { await model.activateBandApplication() } } label: {
                Text("Kích hoạt app trên vòng"); Text("Cần một lần sau khi cài app mới"); Image(.awake)
            }
            .disabled(model.bandLink != .on || isBusy || model.isNavigationRunning)
            .accessibilityIdentifier("band.activate")
            Button { router.askToResetFingerprint(model) } label: {
                Text("Đặt lại vân tay app"); Text("Sau khi cài RPK mới, trước khi kết nối"); Image(.lock)
            }
            .disabled(model.isNavigationRunning || isBusy)
            Button { router.watchPath = [.bandInfo] } label: {
                Text("Thông tin vòng"); Text("Model, firmware, lần kết nối gần nhất"); Image(.info)
            }
            if model.bandLink == .off {
                Button { router.sheet = .bandPicker } label: {
                    Text("Tìm vòng"); Text("Quét các vòng ở gần"); Image(.search)
                }
            }
            if model.rememberedBand != nil {
                Button(role: .destructive) {
                    router.ask("Quên vòng này?", "Lần sau bạn cần chọn lại vòng khi kết nối. Khóa đã lưu vẫn còn.", button: "Quên vòng") {
                        model.forgetBand()
                    }
                } label: {
                    Text("Quên vòng này"); Text("Không xóa khóa đã lưu"); Image(.trash)
                }
            }
        } label: {
            Image(.more).font(.system(size: 18, weight: .bold)).foregroundStyle(Theme.ink)
                .frame(width: 44, height: 44).background(Theme.card, in: Circle())
        }
        .accessibilityLabel("Thêm lựa chọn cho vòng")
    }

    // MARK: - Facts and links

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible())], spacing: 11) {
            FactCard(symbol: .battery, color: Theme.greenTile, title: "Pin lúc kết nối",
                     value: model.snapshot.batteryLevel.map { "\($0)%" } ?? "—")
            Button { router.watchPath = [.display] } label: {
                FactCard(symbol: .sliders, color: Theme.orangeTile, title: "Giao diện", value: "Tùy chỉnh", isLink: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("band.display")
            FactCard(symbol: .app, color: Theme.blueTile, title: "App vòng", value: model.bandPageText)
            FactCard(symbol: .info, color: Theme.violetTile, title: "Phiên bản", value: BlueBandProduct.versionAndBuild)
        }
    }

    private var links: some View {
        RowGroup {
            Button { router.watchPath = [.vibration] } label: {
                RowLabel(symbol: .vibration, color: Theme.roseTile, title: "Rung thử")
            }
            RowLine()
            Button { router.watchPath = [.help] } label: {
                RowLabel(symbol: .help, color: Theme.slateTile, title: "Hướng dẫn kết nối")
            }
        }
        .buttonStyle(.plain)
    }
}

// MARK: - The state of the connection in plain words

extension AppModel {
    enum BandLink: Equatable { case off, scanning, connecting, on, lost, closing }

    /// `sessionState` alone does not say it: after the Band ended the link it stays as it was.
    var bandLink: BandLink {
        if isLinkLost { return .lost }
        return switch sessionState {
        case .idle: .off
        case .scanning: .scanning
        case .connecting, .discoveringGatt, .configuringSpp, .authenticating, .readingDeviceProof: .connecting
        case .waitingForRpk, .applicationReady: .on
        case .disconnecting: bandActivationStatus == nil ? .closing : .connecting
        }
    }

    var bandLinkText: String {
        if let bandActivationStatus { return bandActivationStatus }
        switch bandLink {
        case .off: return rememberedBand == nil ? "Chưa có vòng nào được lưu" : "Đồng hồ đã lưu"
        case .scanning: return "Đang tìm vòng ở gần…"
        case .connecting: return "Để iPhone gần vòng"
        case .lost: return "Vòng đã ngắt kết nối"
        case .closing: return "Đang ngắt kết nối…"
        case .on:
            if isOpeningBandApplication || isStartingNavigation { return "Đang mở app trên vòng…" }
            return switch rpkState {
            case .ready: "App trên vòng: Đã xác thực"
            case .waiting, .locked: "App trên vòng chưa mở"
            case let .failed(message): message
            }
        }
    }

    var bandPageText: String {
        guard let bandPage else { return "—" }
        return bandPage.build.map { "Bản v\($0)" } ?? "Bản cũ"
    }
}

private struct LinkPill: View {
    let link: AppModel.BandLink

    private var look: (text: String, ink: Color, ground: Color) {
        switch link {
        case .on: ("Đã kết nối", Theme.green, Theme.greenTint)
        case .off: ("Chưa kết nối", Theme.sub, Theme.card)
        case .lost: ("Mất kết nối", Theme.red, Theme.redTint)
        case .scanning: ("Đang tìm", Theme.amber, Theme.amberTint)
        case .connecting: ("Đang kết nối", Theme.amber, Theme.amberTint)
        case .closing: ("Đang ngắt", Theme.amber, Theme.amberTint)
        }
    }

    var body: some View {
        HStack(spacing: 7) {
            Circle().fill(look.ink).frame(width: 8, height: 8)
            Text(look.text).font(.footnote.weight(.semibold)).lineLimit(1)
        }
        .foregroundStyle(look.ink)
        .padding(.horizontal, 13)
        .frame(minHeight: 32)
        .background(look.ground, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("band.link")
    }
}

private struct FactCard: View {
    let symbol: Symbol
    let color: Color
    let title: String
    let value: String
    var isLink = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                Tile(symbol: symbol, color: color)
                Spacer(minLength: 0)
                if isLink {
                    Image(.next).font(.footnote.weight(.semibold)).foregroundStyle(Theme.sub).accessibilityHidden(true)
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundStyle(Theme.sub)
                Text(value).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink)
            }
            .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - What the Band shows now

struct LiveBandPicture: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed
    var width: CGFloat = 122

    var body: some View {
        VStack(spacing: 6) {
            if let shown = feed.shown {
                BandFaceView(face: BandFace(shown), ground: ground, isLight: isLight, destination: Self.destination(of: shown), width: width)
                Text("Vòng đang hiện").font(.caption).foregroundStyle(Theme.sub)
            } else {
                BandFaceView(face: BandFace.sample(model.bandDisplay), isLight: model.showsLightMap, width: width)
                Text("Xem trước").font(.caption).foregroundStyle(Theme.sub)
            }
        }
        .accessibilityIdentifier("band.picture")
    }

    private var isLight: Bool { model.routePreviewTiles?.isLight ?? model.showsLightMap }

    private var ground: BandFaceView.Ground {
        if let tiles = model.routePreviewTiles { return .tiles(tiles.viewport, tiles.images) }
        if let data = model.routePreviewPNG, let image = UIImage(data: data) { return .picture(image) }
        return .waiting
    }

    private static func destination(of update: NavigationUpdate) -> BandFaceView.Destination? {
        switch update.destinationMode {
        case .visible: .pin(x: update.destinationX, y: update.destinationY)
        case .edge: .edge(x: update.destinationX, y: update.destinationY)
        case .hidden: nil
        }
    }
}

extension AppModel {
    /// The large map follows the choice for the Band, so that both look alike.
    var showsLightMap: Bool { bandDisplay.mapTheme.isLight(hour: Calendar.current.component(.hour, from: Date())) }
}

// MARK: - The ride

/// What the ride is doing, with the button that ends it. During a ride every tab has one.
struct RideCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var feed: RideFeed
    @ObservedObject var router: AppRouter

    private struct Words { var small = "", large = "", detail = "" }

    private var words: Words {
        if model.isTestRunning { return Words(small: "Đang test tự động", large: "Tuyến giả lập", detail: "Giữ iPhone và vòng mở") }
        if model.isNavigationRunning {
            guard let update = feed.update, model.navigationState != .waitingForGPS, model.navigationState != .routing else {
                return Words(small: "Đang dẫn đường", large: model.rideStateText)
            }
            return Words(small: "Đang dẫn đường", large: GuidanceText.summary(update),
                         detail: GuidanceText.street(update.street, after: update.maneuver))
        }
        if model.navigationState == .arrived { return Words(small: "Chuyến đi", large: "Đã đến nơi", detail: model.destinationTitle?.name ?? "") }
        if model.isFreeDriving { return Words(small: "HUD đang bật", large: "Bản đồ và tốc độ", detail: "Không dẫn đường") }
        return Words(small: "Chưa dẫn đường", large: model.destinationTitle?.name ?? "Chưa có điểm đến")
    }

    var body: some View {
        let words = words, isRiding = model.isNavigationRunning
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(words.small).font(.caption).foregroundStyle(Theme.sub)
                Text(words.large).font(.callout.weight(.bold)).foregroundStyle(isRiding ? Theme.accent : Theme.ink).lineLimit(2)
                if !words.detail.isEmpty { Text(words.detail).font(.footnote).foregroundStyle(Theme.sub).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .minimumScaleFactor(0.8)
            if isRiding {
                Button("Dừng") { model.stopNavigation() }
                    .buttonStyle(PillStyle(kind: .stop)).accessibilityIdentifier("navigation.stop")
            } else {
                Button { router.tab = .navigate } label: { Image(.navigate).font(.system(size: 17, weight: .semibold)) }
                    .buttonStyle(PillStyle()).accessibilityLabel("Mở thẻ Dẫn đường")
            }
        }
        .padding(.vertical, 10)
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .background(isRiding ? Theme.tint : Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

extension AppModel {
    /// The state of a ride in plain words.
    var rideStateText: String {
        switch navigationState {
        case .idle: "Sẵn sàng"
        case .waitingForGPS: "Đang tìm vị trí GPS…"
        case .routing: "Đang lấy tuyến đường…"
        case .transferring: "Đang gửi bản đồ sang vòng…"
        case .navigating: "Đang dẫn đường"
        case .gpsLow: "GPS yếu"
        case .limitedMap: "Vòng đang thiếu bản đồ"
        case .rerouting: "Đang tìm lại đường…"
        case .arrived: "Đã đến nơi"
        case .failed: "Không dẫn đường được"
        }
    }
}
