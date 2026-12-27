import SwiftUI
import BlueBandCore
import BlueBandMapCore

struct SettingsTab: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        NavigationStack(path: $router.settingsPath) {
            PageScroll {
                Text("Cài đặt").font(.largeTitle.weight(.heavy)).foregroundStyle(Theme.ink)
                    .accessibilityAddTraits(.isHeader).padding(.top, 4)
                if model.isNavigationRunning { RideCard(model: model, feed: model.feed, router: router) }
                ErrorCard(model: model, router: router)
                ride
                keys
                RowGroup {
                    link(.help, .help, Theme.slateTile, "Hướng dẫn kết nối")
                    RowLine()
                    link(.tools, .log, Theme.slateTile, "Nhật ký và kiểm tra")
                }
                RowGroup { link(.about, .info, Theme.slateTile, "Phiên bản", BlueBandProduct.versionAndBuild) }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: AppRouter.Page.self) { PageView(page: $0, model: model, router: router) }
        }
    }

    private var ride: some View {
        let settings = model.bandDisplay
        return RowGroup {
            link(.vehicle, .navigate, Theme.blueTile, "Phương tiện", model.routeVehicle.title)
            RowLine()
            link(.speed, .speed, Theme.orangeTile, "Giới hạn tốc độ", "\(settings.speedLimit) km/h")
            RowLine()
            link(.vibration, .turn, Theme.violetTile, "Báo trước chỗ rẽ", settings.vibratesBeforeTurns ? "\(settings.turnDistanceMeters) m" : "Tắt")
        }
    }

    private var keys: some View {
        RowGroup {
            link(.vietmapKeys, .key, Theme.greenTile, "Khóa bản đồ Vietmap", vietmapKeys)
            RowLine()
            link(.authKey, .lock, Theme.greenTile, "Khóa vòng (AuthKey)", model.hasSavedKey ? "Đã lưu" : "Chưa có")
            RowLine()
            Button { router.openSystemSettings() } label: {
                RowLabel(symbol: .here, color: Theme.roseTile, title: "Quyền vị trí", value: model.locationPermissionText)
            }
            .buttonStyle(.plain)
        }
    }

    private var vietmapKeys: String {
        switch (model.hasTileMapKey, model.hasServiceKey) {
        case (true, true): "Đã lưu"
        case (false, false): "Chưa có"
        default: "Thiếu một khóa"
        }
    }

    private func link(_ page: AppRouter.Page, _ symbol: Symbol, _ color: Color, _ title: String, _ value: String = "") -> some View {
        NavigationLink(value: page) { RowLabel(symbol: symbol, color: color, title: title, value: value) }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.\(page)")
    }
}

extension RouteVehicle {
    var title: String { self == .motorcycle ? "Xe máy" : "Ô tô" }
}

/// Every page that a tab can open. The same page serves both tabs.
struct PageView: View {
    let page: AppRouter.Page
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        switch page {
        case .display: BandDisplayPage(model: model)
        case .mapTheme: MapThemePage(model: model)
        case .signs: SignsPage(model: model)
        case .speed: SpeedPage(model: model)
        case .vibration: VibrationPage(model: model)
        case .vehicle: VehiclePage(model: model)
        case .vietmapKeys: VietmapKeysPage(model: model)
        case .authKey: AuthKeyPage(model: model)
        case .help: HelpPage(model: model, router: router)
        case .bandInfo: BandInfoPage(model: model)
        case .tools: ToolsPage(model: model, router: router)
        case .about: AboutPage(model: model)
        }
    }
}

struct VehiclePage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                Picker("Phương tiện", selection: $model.routeVehicle) {
                    ForEach(RouteVehicle.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
                .disabled(model.isNavigationRunning)
            } footer: {
                Text("Dùng khi tìm đường. Vietmap chưa có tuyến cho người đi bộ và xe đạp.")
            }
        }
        .formPage("Phương tiện")
    }
}

/// What the iPhone knows about the Band.
struct BandInfoPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                LabeledContent("Tên", value: model.rememberedBand?.name ?? "Chưa có")
                LabeledContent("Model", value: model.snapshot.model ?? "—")
                LabeledContent("Firmware", value: model.snapshot.firmware ?? "—")
                LabeledContent("App trên vòng", value: model.bandPageText)
            }
            Section {
                LabeledContent("Kết nối gần nhất", value: Self.moment(model.rememberedBand?.lastConnectedAt))
                LabeledContent("Pin", value: model.snapshot.batteryLevel.map { "\($0)%" } ?? "—")
                LabeledContent("Mã thiết bị", value: model.rememberedBand.map { Self.short($0.id) } ?? "—")
            } footer: {
                Text("Pin, model và firmware chỉ được đọc một lần mỗi khi kết nối"
                    + (model.proofReadAt.map { ", gần nhất lúc \($0.formatted(date: .omitted, time: .shortened))." } ?? "."))
            }
        }
        .formPage("Thông tin vòng")
    }

    private static func moment(_ date: Date?) -> String { date?.formatted(date: .abbreviated, time: .shortened) ?? "—" }

    private static func short(_ id: UUID) -> String { "\(id.uuidString.prefix(4))…\(id.uuidString.suffix(4))" }
}

struct AboutPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section(BlueBandProduct.displayName) {
                LabeledContent("App iPhone", value: BlueBandProduct.versionAndBuild)
                LabeledContent("App trên vòng", value: model.bandPageText)
            }
            Section("Bản đồ") {
                Text("Bản đồ, tìm kiếm và chỉ đường: © Vietmap")
                Text("Dữ liệu bản đồ: © OpenStreetMap và cộng đồng đóng góp (ODbL)")
                Text("Bản đồ được vẽ bằng thư viện nguồn mở MapLibre (giấy phép BSD)")
            }
            .font(.subheadline)
            Section {
                Text("App cộng đồng, không phải sản phẩm của Xiaomi hay Vietmap. Hãy luôn theo biển báo và tình hình thật trên đường.")
                    .font(.footnote).foregroundStyle(Theme.sub)
            }
        }
        .formPage("Phiên bản")
    }
}
