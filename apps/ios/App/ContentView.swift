import SwiftUI
import UIKit
import UniformTypeIdentifiers
import BlueBandMapCore

/// Three tabs under one bar, and everything that can open over any of them.
struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var model: AppModel
    @StateObject private var router: AppRouter

    init(model: AppModel, router: AppRouter? = nil) {
        self.model = model
        _router = StateObject(wrappedValue: router ?? AppRouter())
    }

    var body: some View {
        questioned
            .onChange(of: router.tab, initial: true) { _, tab in model.navigationScreenActive(tab == .navigate) }
            .onChange(of: scenePhase, initial: true) { _, phase in changed(to: phase) }
            .onChange(of: model.preparedTraceID) { _, _ in offerTrace() }
            .tint(Theme.accent)
    }

    private func changed(to phase: ScenePhase) {
        switch phase {
        case .active: model.applicationStateChanged("active")
        case .background: model.applicationStateChanged("background")
        default: model.applicationStateChanged("inactive")
        }
    }

    /// After an automatic test. While something else is open, "Lưu kết quả test" still offers it.
    private func offerTrace() {
        guard let data = model.preparedPerformanceTrace, model.preparedTraceID != nil,
              !router.isExportPresented, router.sheet == nil, router.question == nil else { return }
        router.save(.trace(data))
    }

    private var tabs: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $router.tab) {
                WatchTab(model: model, router: router)
                    .toolbar(.hidden, for: .tabBar).tag(AppRouter.Tab.watch)
                NavigateTab(model: model, feed: model.feed, router: router)
                    .toolbar(.hidden, for: .tabBar).tag(AppRouter.Tab.navigate)
                SettingsTab(model: model, router: router)
                    .toolbar(.hidden, for: .tabBar).tag(AppRouter.Tab.settings)
            }
            if showsTabBar {
                // It stays where it is behind the keyboard, while the pages make room for the field that is filled in.
                AppTabBar(selection: router.tab) { router.choose($0) }
                    .frame(maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.keyboard, edges: .bottom)
            }
        }
    }

    /// During a ride the map gets its place. A button on the map leads back to the other tabs.
    private var showsTabBar: Bool {
        router.tab != .navigate || (!model.isNavigationRunning && model.navigationState != .arrived)
    }

    private var sheeted: some View {
        tabs.sheet(item: $router.sheet) { sheet in
            switch sheet {
            case .bandPicker: BandPickerView(model: model)
            case .placeSearch: PlaceSearchView(model: model, router: router)
            case .steps: RouteStepsView(steps: model.navigationInstructions)
            }
        }
    }

    /// One dialog for both files: SwiftUI does not support two chained `fileExporter` modifiers.
    private var exporting: some View {
        sheeted.fileExporter(
            isPresented: $router.isExportPresented,
            document: router.exportedFile,
            contentType: router.exportedFile?.contentType ?? UTType.plainText,
            defaultFilename: router.exportedFile?.name
        ) { (result: Result<URL, Swift.Error>) in
            if case .failure(_) = result { router.exportError = "Không lưu được file. Hãy thử export lại." }
            router.exportedFile = nil
        }
    }

    private var questioned: some View {
        exporting.alert(
            router.question?.title ?? "",
            isPresented: Binding(get: { router.question != nil }, set: { if !$0 { router.question = nil } }),
            presenting: router.question
        ) { question in
            Button(question.button, role: .destructive) { question.action() }
            Button("Thôi", role: .cancel) {}
        } message: { question in
            Text(question.text)
        }
    }
}

/// The map of the Band, put together from the cells that the Band shows.
struct CorridorPreviewView: View {
    let viewport: CorridorViewport
    let images: [CorridorCell: UIImage]
    var isLight = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(viewport.visibleCells, id: \.key) { cell in
                if let image = images[cell] {
                    Image(uiImage: image).resizable().interpolation(.high)
                        .frame(width: 128, height: 128)
                        .offset(x: CGFloat(cell.column * 128 + viewport.x), y: CGFloat(cell.row * 128 + viewport.y))
                }
            }
        }
        .frame(width: 192, height: 490, alignment: .topLeading).clipped()
        .overlay {
            Text("© Vietmap").font(.system(size: 9))
                .foregroundStyle(isLight ? Color(red: 58 / 255, green: 63 / 255, blue: 69 / 255)
                    : Color(red: 244 / 255, green: 243 / 255, blue: 229 / 255))
                .position(x: 96, y: 460)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bản đồ điều hướng đang hiển thị trên band")
    }
}

/// A message about something that went wrong, where the owner is, with the way to solve it.
struct ErrorCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    /// Found by the words that the messages use.
    enum Remedy: Equatable {
        case page(AppRouter.Page), systemSettings, resetFingerprint

        init?(for message: String) {
            if message.contains("Fingerprint") { self = .resetFingerprint }
            else if message.contains("AuthKey") { self = .page(.authKey) }
            else if message.contains("API key") || message.contains("Vietmap trong Keychain") { self = .page(.vietmapKeys) }
            else if message.contains("Cài đặt của iPhone") { self = .systemSettings }
            else if message.contains("Debug log") || message.contains("Export debug log") { self = .page(.tools) }
            else { return nil }
        }

        var title: String {
            switch self {
            case .page(.authKey): "Mở khóa vòng"
            case .page(.vietmapKeys): "Mở khóa Vietmap"
            case .page: "Mở nhật ký"
            case .systemSettings: "Mở Cài đặt iPhone"
            case .resetFingerprint: "Đặt lại vân tay app"
            }
        }
    }

    var body: some View {
        if let message = model.errorMessage {
            Card(color: Theme.redTint) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(.warning).foregroundStyle(Theme.red).accessibilityHidden(true)
                        Text(message).font(.subheadline).foregroundStyle(Theme.ink)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                        Button { model.dismissError() } label: {
                            Image(.close).font(.footnote.weight(.bold)).foregroundStyle(Theme.sub)
                                .frame(width: 32, height: 32).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Đóng thông báo")
                    }
                    if let remedy = Remedy(for: message) {
                        Button(remedy.title) { apply(remedy) }.buttonStyle(PillStyle(kind: .quiet))
                    }
                }
            }
        }
    }

    private func apply(_ remedy: Remedy) {
        switch remedy {
        case let .page(page): router.open(page)
        case .systemSettings: router.openSystemSettings()
        case .resetFingerprint: router.askToResetFingerprint(model)
        }
    }
}

extension AppRouter {
    func askToResetFingerprint(_ model: AppModel) {
        ask("Đặt lại vân tay app?", "Chỉ làm khi bạn vừa cài file .rpk mới lên vòng. iPhone sẽ tin app đang có trên vòng ở lần kết nối tới.",
            button: "Đặt lại") { Task { await model.resetTrustedRPK() } }
    }

    /// Only a ride makes a question of it.
    func stop(_ model: AppModel, thenDisconnect: Bool = false) {
        guard thenDisconnect else { model.stopNavigation(); return }
        guard model.isNavigationRunning else { Task { await model.disconnect() }; return }
        ask("Ngắt kết nối và dừng dẫn đường?", "Vòng sẽ không còn hiện bản đồ và không rung báo rẽ nữa.", button: "Ngắt") {
            Task { await model.disconnect() }
        }
    }
}
