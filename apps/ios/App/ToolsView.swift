import SwiftUI
import BlueBandCore
import BlueBandMapCore

/// "Nhật ký và kiểm tra": files for support, the automatic test and measuring.
struct ToolsPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        Form {
            logs
            automaticTest
            facts
            measuring
            echo
        }
        .formPage("Nhật ký và kiểm tra")
    }

    // MARK: - Files

    private var logs: some View {
        Section {
            Menu {
                Button("Log tóm tắt (.txt)") { router.save(.debugLog(model.navigationDebugExport)) }
                    .disabled(model.navigationDebugEntries.isEmpty && model.bandLog.isEmpty)
                Button("Performance trace (.jsonl)") { exportTrace() }
            } label: {
                Label("Export debug log", systemImage: Symbol.export.rawValue)
            }
            .disabled(router.isPreparingTrace)
            if router.isPreparingTrace { ProgressView("Đang chuẩn bị trace…") }
            if let error = router.exportError { Text(error).foregroundStyle(Theme.red) }
            if let data = model.preparedPerformanceTrace {
                Button("Lưu kết quả test (.jsonl)") { router.save(.trace(data)) }
            }
            if !model.bandLog.isEmpty {
                DisclosureGroup("Debug log vòng (\(model.bandLog.count))") {
                    ForEach(model.bandLog, id: \.sequence) { entry in
                        Text(NavigationDebugFormatter.bandLine(entry)).font(.caption2).textSelection(.enabled)
                    }
                }
            }
            RideLog(model: model)
        } footer: {
            Text("Gửi file để được hỗ trợ: nén thành .zip ngay trên iPhone trước khi gửi. Log không chứa khóa nào, nhưng có vị trí và tên đường của chuyến đi.")
        }
    }

    private func exportTrace() {
        router.isPreparingTrace = true
        router.exportError = nil
        Task {
            do {
                let data = try await model.performanceTrace.export()
                if data.isEmpty { router.exportError = "Chưa có phiên đo được lưu." } else { router.save(.trace(data)) }
            } catch { router.exportError = "Không đọc được trace đầy đủ. Không dùng log này để kết luận đạt." }
            router.isPreparingTrace = false
        }
    }

    // MARK: - The automatic test

    private var automaticTest: some View {
        Section {
            Button("Chạy test full luồng (~5 phút)") { model.startAutomaticNavigationTest(fullFlow: true) }
                .disabled(model.isNavigationRunning || model.rpkState != .ready)
                .accessibilityIdentifier("navigation.automatic")
            if model.isTestRunning { Button("Dừng test", role: .destructive) { model.stopNavigation() } }
            if !model.automaticTestStatus.isEmpty { Text(model.automaticTestStatus).font(.footnote) }
        } footer: {
            Text("Tuyến giả lập cố định, không cần di chuyển. Giữ app iPhone và app trên vòng mở; test tự dừng và mở lưu log sau khoảng 5 phút.")
        }
    }

    // MARK: - Facts for support

    private var facts: some View {
        Section("Trạng thái chi tiết") {
            LabeledContent("Phiên", value: model.sessionState.rawValue)
            LabeledContent("Bản vòng đã báo", value: model.observedRPK)
            LabeledContent("Dẫn đường", value: model.navigationStateCode)
            TimelineView(.periodic(from: .now, by: 1)) { _ in Text(model.liveLocationHealth).font(.footnote) }
            if let age = model.lastMapFixAgeMilliseconds {
                LabeledContent("GPS → vòng", value: "\(age) ms • \(model.latencyViolations) lần ≥1s")
            }
            LabeledContent("Điểm bắt đầu", value: model.navigationStartText)
            LabeledContent("Điểm đến", value: model.navigationDestinationText)
            if let distance = model.navigationRouteDistanceMeters {
                LabeledContent("Tổng tuyến",
                               value: "\(distance) m • \(model.navigationInstructions.count) bước • \(model.navigationAlternativePathCount ?? 1) tuyến")
            }
        }
    }

    private var measuring: some View {
        Section("Đo hiệu năng") {
            Toggle("Đo hiệu năng", isOn: $model.performanceEnabled).disabled(model.isNavigationRunning)
            Toggle("Hiện số khung khi quay video", isOn: $model.performanceVisualMarker).disabled(model.isNavigationRunning)
            MeasurementControls(model: model, navigationIsActive: model.isNavigationRunning)
        }
    }

    private var echo: some View {
        Section("Thử đường truyền") {
            TextField("Nội dung", text: $model.echoInput)
            Button("Gửi echo") { Task { await model.sendEcho() } }.disabled(model.rpkState != .ready)
            ForEach(model.events) { item in
                HStack {
                    Text(item.source.rawValue.uppercased()).font(.caption.bold())
                    Text(item.text)
                    Spacer()
                    Text(item.delivery.rawValue).font(.caption2)
                }
            }
        }
    }
}

/// The log is not published with every line, so this looks at it once a second while it is open.
private struct RideLog: View {
    @ObservedObject var model: AppModel
    @State private var isOpen = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: isOpen ? 1 : 5)) { _ in
            let entries = model.navigationDebugEntries
            DisclosureGroup("Debug log (\(entries.count))", isExpanded: $isOpen) {
                // Only the end: hundreds of selectable lines would be laid out again every second.
                ForEach(entries.suffix(60), id: \.sequence) { entry in
                    Text("[\(entry.elapsedMilliseconds)ms] #\(entry.sequence) \(entry.stage) \(entry.detail)")
                        .font(.caption2)
                        .textSelection(.enabled)
                }
            }
        }
    }
}
