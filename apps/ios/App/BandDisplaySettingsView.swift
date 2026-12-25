import SwiftUI
import BlueBandMapCore

/// What the Band shows and when it vibrates. A change is saved and sent to the Band at once (ADR 0027).
struct BandDisplaySettingsView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        displaySection
        speedSection
        vibrationSection
    }

    private var settings: BandDisplaySettings { model.bandDisplay }

    private var displaySection: some View {
        Section {
            Picker("Kiểu hiển thị", selection: $model.bandDisplay.view) {
                Text("Bản đồ").tag(BandHUD.View.map)
                Text("Chữ").tag(BandHUD.View.text)
            }
            Picker("Nền bản đồ", selection: $model.bandDisplay.mapTheme) {
                Text("Tối").tag(BandDisplaySettings.MapTheme.dark)
                Text("Sáng").tag(BandDisplaySettings.MapTheme.light)
                Text("Theo ngày đêm").tag(BandDisplaySettings.MapTheme.automatic)
            }
            .disabled(settings.view == .text)
            Picker("Cỡ biển báo", selection: $model.bandDisplay.signSize) {
                Text("Vừa").tag(BandDisplaySettings.SignSize.medium)
                Text("To").tag(BandDisplaySettings.SignSize.large)
            }
            .disabled(settings.view == .text)
            Toggle("Thời gian và quãng đường còn lại", isOn: $model.bandDisplay.showsTrip)
            Toggle("Giữ sáng khi dẫn đường", isOn: $model.bandDisplay.keepsScreenOn)
            Toggle("Tự mở lại app khi vòng thoát ra", isOn: $model.bandDisplay.reopensApplication)
                .disabled(!settings.keepsScreenOn)
        } header: {
            Text("Giao diện vòng")
        } footer: {
            Text(bandPageNote)
        }
    }

    private var speedSection: some View {
        Section {
            Toggle("Hiện giới hạn tốc độ", isOn: $model.bandDisplay.showsLimit)
            Toggle("Hiện tốc độ đang chạy", isOn: $model.bandDisplay.showsSpeed)
            Toggle("Cảnh báo vượt tốc độ", isOn: $model.bandDisplay.warnsOverLimit)
            Stepper(value: $model.bandDisplay.speedLimit, in: BandDisplaySettings.speedLimits, step: 5) {
                row("Mức giới hạn tự đặt", "\(settings.speedLimit) km/h")
            }
            Stepper(value: $model.bandDisplay.speedTolerance, in: BandDisplaySettings.speedTolerances) {
                row("Ngưỡng cảnh báo", "Vượt \(settings.speedTolerance) km/h: giới hạn \(settings.speedLimit), "
                    + "báo ở \(settings.speedLimit + settings.speedTolerance)")
            }
            .disabled(!settings.warnsOverLimit)
            Stepper(value: $model.bandDisplay.speedCorrection, in: BandDisplaySettings.speedCorrections) {
                row("Hiệu chỉnh tốc độ GPS", "Cho khớp đồng hồ xe, đang là "
                    + (settings.speedCorrection > 0 ? "+" : "") + "\(settings.speedCorrection) km/h")
            }
        } header: {
            Text("Tốc độ")
        } footer: {
            Text("App chưa biết giới hạn của từng đường nên chỉ báo theo mức bạn tự đặt. Hãy luôn theo biển báo thật.")
        }
    }

    private var vibrationSection: some View {
        Section("Rung") {
            Toggle("Rung trước chỗ rẽ", isOn: $model.bandDisplay.vibratesBeforeTurns)
            Stepper(value: $model.bandDisplay.turnDistanceMeters, in: BandDisplaySettings.turnDistances, step: 50) {
                row("Khoảng cách báo rẽ", "Trước chỗ rẽ \(settings.turnDistanceMeters) m")
            }
            .disabled(!settings.vibratesBeforeTurns)
            Toggle("Rung khi vượt tốc độ", isOn: $model.bandDisplay.vibratesOverLimit)
                .disabled(!settings.warnsOverLimit)
            Button("Rung thử: sắp rẽ, hai nhịp") { Task { await model.testBandVibration(.turn) } }
            Button("Rung thử: vượt tốc độ, ba nhịp") { Task { await model.testBandVibration(.speed) } }
            if let message = model.vibrationTestMessage {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var bandPageNote: String {
        guard let page = model.bandPage else {
            return "Thay đổi được lưu ngay. Giữ sáng làm vòng hao pin nhanh hơn."
        }
        guard page.showsRide else {
            return "App trên vòng là bản cũ nên chưa dùng được các mục này. Hãy cài file .rpk mới bằng AstroBox."
        }
        let build = page.build.map { "bản \($0)" } ?? "bản mới"
        return "App trên vòng: \(build). Thay đổi có tác dụng ngay. Giữ sáng làm vòng hao pin nhanh hơn."
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }
}
