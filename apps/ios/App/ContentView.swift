import SwiftUI
import UIKit
import UniformTypeIdentifiers
import BlueBandCore
import BlueBandMapCore

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject var model: AppModel
    @State private var isConfigPresented = false
    @State private var isBandPickerPresented = false
    @State private var isPlaceSearchPresented = false
    @State private var isDebugExportPresented = false
    @State private var isTraceExportPresented = false
    @State private var traceData = Data()
    @State private var traceExportError: String?
    @State private var isPreparingTrace = false

    var body: some View {
        NavigationStack {
            traceExportForm
            .navigationTitle(BlueBandProduct.displayName)
            .toolbar {
                if model.isNavigationRunning {
                    Button("Dừng", role: .destructive) { model.stopNavigation() }
                        .accessibilityIdentifier("navigation.stop")
                }
                Button("Cấu hình") { isConfigPresented = true }
            }
            .sheet(isPresented: $isConfigPresented) { ConfigView(model: model) }
            .sheet(isPresented: $isBandPickerPresented) { BandPickerView(model: model) }
            .sheet(isPresented: $isPlaceSearchPresented) { PlaceSearchView(model: model) }
            .onAppear { model.navigationScreenActive(true) }
            .onDisappear { model.navigationScreenActive(false) }
            .onChange(of: scenePhase, initial: true) { _, phase in
                model.applicationStateChanged(phase == .active ? "active" : phase == .background ? "background" : "inactive")
            }
            .onChange(of: model.preparedTraceID) { _, id in
                guard id != nil, let data = model.preparedPerformanceTrace else { return }
                traceData = data
                isTraceExportPresented = true
            }
        }
    }

    private var debugExportForm: some View {
        mainForm.fileExporter(
            isPresented: $isDebugExportPresented,
            document: NavigationDebugDocument(text: model.navigationDebugExport),
            contentType: UTType.plainText,
            defaultFilename: "BlueBandMap-navigation-debug.txt"
        ) { (_: Result<URL, Swift.Error>) in }
    }

    private var traceExportForm: some View {
        debugExportForm.fileExporter(
            isPresented: $isTraceExportPresented,
            document: PerformanceTraceDocument(data: traceData),
            contentType: UTType.performanceTrace,
            defaultFilename: "navigation.jsonl"
        ) { (result: Result<URL, Swift.Error>) in
            if case .failure(_) = result { traceExportError = "Không lưu được trace. Hãy thử export lại." }
            traceData = Data()
        }
    }

    private var mainForm: some View {
        Form {
            Section("Xiaomi Smart Band 9") {
                Button("Kết nối") { isBandPickerPresented = true }.disabled(model.sessionState != .idle)
                LabeledContent("Phiên", value: model.sessionState.rawValue)
                if model.sessionState != .idle && model.sessionState != .scanning {
                    Button("Ngắt kết nối", role: .destructive) { Task { await model.disconnect() } }
                }
            }
            Section("Device proof") {
                LabeledContent("Battery", value: model.snapshot.batteryLevel.map { "\($0)%" } ?? "—")
                LabeledContent("Model", value: model.snapshot.model ?? "—")
                LabeledContent("Firmware", value: model.snapshot.firmware ?? "—")
            }
            Section("RPK trust") {
                LabeledContent("Handshake", value: rpkLabel)
                LabeledContent("Bản Band đã báo", value: model.observedRPK)
                if model.sessionState == .waitingForRpk || model.sessionState == .applicationReady {
                    Button(model.isOpeningBandApplication ? "Đang mở app trên vòng…" : "Mở app trên vòng") {
                        Task { await model.openBandApplication() }
                    }
                    .disabled(model.isOpeningBandApplication || model.bandActivationStatus != nil)
                    .accessibilityIdentifier("band.launch")
                }
                bandActivationControls
                Button("Reset trusted fingerprint", role: .destructive) { Task { await model.resetTrustedRPK() } }
            }
            destinationSection
            navigationSection
            Section("system.echo") {
                TextField("Payload", text: $model.echoInput)
                Button("Gửi echo") { Task { await model.sendEcho() } }.disabled(model.rpkState != .ready)
                ForEach(model.events) { item in
                    HStack { Text(item.source.rawValue.uppercased()).font(.caption.bold()); Text(item.text); Spacer(); Text(item.delivery.rawValue).font(.caption2) }
                }
            }
            if let error = model.errorMessage { Section("Lỗi an toàn") { Text(error).foregroundStyle(.red) } }
            Section("Build") {
                LabeledContent("iOS", value: BlueBandProduct.version)
                Text("Active background navigation • motorcycle • raster route-card")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    // Stays visible while it runs, because the session goes through "connecting" twice meanwhile.
    @ViewBuilder
    private var bandActivationControls: some View {
        if model.bandActivationStatus != nil || model.sessionState == .waitingForRpk || model.sessionState == .applicationReady {
            Button(model.bandActivationStatus ?? "Kích hoạt app trên vòng") {
                Task { await model.activateBandApplication() }
            }
            .disabled(model.bandActivationStatus != nil || model.isOpeningBandApplication
                || model.isStartingNavigation || model.isNavigationRunning)
            .accessibilityIdentifier("band.activate")
            Text("Dùng một lần sau khi cài RPK, nếu vòng không mở được BlueBandMap. App ngắt rồi nối lại vòng hai lần, mất khoảng 10–15 giây.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    // Band 9 fork: the destination is picked by name; coordinates stay editable in Cấu hình.
    private var destinationSection: some View {
        Section("Điểm đến") {
            if let label = model.destinationLabel {
                Text(label)
            } else {
                Text("Chưa chọn điểm đến").foregroundStyle(.secondary)
            }
            Button {
                isPlaceSearchPresented = true
            } label: {
                Label("Tìm địa điểm", systemImage: "magnifyingglass")
            }
            .disabled(model.isNavigationRunning)
            .accessibilityIdentifier("destination.search")
        }
    }

    private var navigationSection: some View {
        Section("Live Route Card") {
            LabeledContent("Trạng thái", value: navigationLabel)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(model.liveLocationHealth).font(.caption)
            }
            if model.locationNeedsSettings {
                Button("Mở Cài đặt vị trí") {
                    guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                    UIApplication.shared.open(url)
                }
            }
            if let age = model.lastMapFixAgeMilliseconds {
                LabeledContent("GPS → Band", value: "\(age) ms • \(model.latencyViolations) lần ≥1s")
            }
            LabeledContent("Điểm bắt đầu", value: model.navigationStartText)
            LabeledContent("Điểm đến", value: model.navigationDestinationText)
            LabeledContent("Chỉ dẫn", value: instructionLabel)
            LabeledContent("Khoảng cách tới lượt", value: instructionDistanceLabel)
            if !model.navigationStreet.isEmpty { Text(model.navigationStreet) }
            if let distance = model.navigationRouteDistanceMeters {
                LabeledContent(
                    "Tổng tuyến",
                    value: "\(distance) m • \(model.navigationInstructions.count) bước • \(model.navigationAlternativePathCount ?? 1) tuyến nhận được"
                )
            }
            if !model.navigationInstructions.isEmpty {
                DisclosureGroup("Các bước chỉ dẫn") {
                    ForEach(Array(model.navigationInstructions.enumerated()), id: \.offset) { index, instruction in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(index + 1). \(instruction.maneuver.rawValue) • \(Int(instruction.distanceMeters.rounded())) m")
                                .font(.subheadline)
                            if !instruction.streetName.isEmpty {
                                Text(instruction.streetName)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let preview = model.routePreviewTiles {
                CorridorPreviewView(viewport: preview.viewport, images: preview.images)
                    .allowsHitTesting(false)
            } else if let data = model.routePreviewPNG, let image = UIImage(data: data) {
                Image(uiImage: image)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: 192).accessibilityLabel("Bản đồ điều hướng đang hiển thị trên band")
                    .allowsHitTesting(false)
            }
            if navigationIsActive {
                Button("Dừng điều hướng", role: .destructive) { model.stopNavigation() }
            } else {
                Button(model.isStartingNavigation ? "Đang mở app trên vòng…" : "Bắt đầu điều hướng") {
                    Task { await model.startNavigationOpeningBandApplication() }
                }
                .disabled(model.isStartingNavigation || (model.rpkState != .ready
                    && model.sessionState != .waitingForRpk && model.sessionState != .applicationReady))
            }
            performanceControls
            if !model.bandLog.isEmpty {
                DisclosureGroup("Debug log vòng (\(model.bandLog.count))") {
                    ForEach(model.bandLog, id: \.sequence) { entry in
                        Text(NavigationDebugFormatter.bandLine(entry))
                            .font(.caption2)
                            .textSelection(.enabled)
                    }
                }
            }
            if !model.navigationDebugEntries.isEmpty {
                DisclosureGroup("Debug log (\(model.navigationDebugEntries.count))") {
                    ForEach(model.navigationDebugEntries, id: \.sequence) { entry in
                        Text("[\(entry.elapsedMilliseconds)ms] #\(entry.sequence) \(entry.stage) \(entry.detail)")
                            .font(.caption2)
                            .textSelection(.enabled)
                    }
                }
            }
            Text("Preview dùng cùng ảnh và vị trí map đã xác nhận trên Band.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var performanceControls: some View {
        Button("Chạy test full luồng (~5 phút)") { model.startAutomaticNavigationTest(fullFlow: true) }
            .disabled(navigationIsActive || model.rpkState != .ready)
            .accessibilityIdentifier("navigation.automatic")
        Text("Tuyến giả lập cố định: di chuyển, qua vùng mới, rẽ, đổi zoom và dừng đo callback. Tự dừng và mở lưu log sau khoảng 5 phút. Giữ app iPhone và Band mở; không cần di chuyển.")
            .font(.caption).foregroundStyle(.secondary)
        if !model.automaticTestStatus.isEmpty {
            Text(model.automaticTestStatus).font(.caption)
        }
        if let data = model.preparedPerformanceTrace {
            Button("Lưu kết quả test (.jsonl)") {
                traceData = data; isTraceExportPresented = true
            }
        }
        Toggle("Đo hiệu năng", isOn: $model.performanceEnabled).disabled(navigationIsActive)
        Toggle("Hiện số khung khi quay video", isOn: $model.performanceVisualMarker).disabled(navigationIsActive)
        MeasurementControls(model: model, navigationIsActive: navigationIsActive)
        Menu {
            Button("Log tóm tắt (.txt)") { isDebugExportPresented = true }
                .disabled(model.navigationDebugEntries.isEmpty && model.bandLog.isEmpty)
            Button("Performance trace (.jsonl)") {
                isPreparingTrace = true
                Task {
                    do {
                        traceData = try await model.performanceTrace.export()
                        if traceData.isEmpty { traceExportError = "Chưa có phiên đo được lưu." }
                        else { traceExportError = nil; isTraceExportPresented = true }
                    } catch { traceExportError = "Không đọc được trace đầy đủ. Không dùng log này để kết luận đạt." }
                    isPreparingTrace = false
                }
            }
        } label: { Label("Export debug log", systemImage: "square.and.arrow.up") }
            .disabled(isPreparingTrace)
        if isPreparingTrace { ProgressView("Đang chuẩn bị trace…") }
        if let traceExportError { Text(traceExportError).foregroundStyle(.red) }
    }

    private var instructionLabel: String {
        model.navigationRouteDistanceMeters == nil ? "—" : model.navigationManeuver.rawValue
    }

    private var instructionDistanceLabel: String {
        model.navigationRouteDistanceMeters == nil ? "—" : "\(model.navigationDistanceMeters) m"
    }

    private var navigationIsActive: Bool {
        model.isNavigationRunning
    }

    private var navigationLabel: String {
        switch model.navigationState {
        case .idle: "Sẵn sàng"
        case .waitingForGPS: "Chờ GPS ≤25 m"
        case .routing: "Đang lấy tuyến"
        case .transferring: "Đang gửi bản đồ"
        case .navigating: "Đang điều hướng"
        case .gpsLow: "GPS LOW"
        case .limitedMap: "LIMITED MAP"
        case .rerouting: "Đang tính lại tuyến"
        case .arrived: "Đã đến nơi"
        case let .failed(code): code
        }
    }

    private var rpkLabel: String {
        switch model.rpkState {
        case .locked: "Chưa có phiên"
        case .waiting: "Đang mở app trên vòng"
        case .ready: "Đã xác thực"
        case let .failed(message): message
        }
    }
}

struct CorridorPreviewView: View {
    let viewport: CorridorViewport
    let images: [CorridorCell: UIImage]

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
                .foregroundStyle(Color(red: 244 / 255, green: 243 / 255, blue: 229 / 255))
                .position(x: 96, y: 460)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bản đồ điều hướng đang hiển thị trên band")
    }
}

private struct NavigationDebugDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText]
    let text: String

    init(text: String) { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}

private extension UTType {
    static let performanceTrace = UTType(filenameExtension: "jsonl", conformingTo: .plainText) ?? .plainText
}

private struct PerformanceTraceDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.performanceTrace]
    let data: Data
    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
