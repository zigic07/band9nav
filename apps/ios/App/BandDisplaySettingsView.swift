import SwiftUI
import BlueBandMapCore

/// "Giao diện vòng": what the Band shows and when it vibrates. A change is saved and sent at once (ADR 0027).
struct BandDisplayPage: View {
    @ObservedObject var model: AppModel

    private var settings: BandDisplaySettings { model.bandDisplay }

    var body: some View {
        PageScroll {
            if model.bandPage?.showsRide == false {
                Card(color: Theme.amberTint) {
                    Text("App trên vòng là bản cũ nên chưa dùng được các mục này. Hãy cài file .rpk mới bằng AstroBox.")
                        .font(.subheadline).foregroundStyle(Theme.ink)
                }
            }
            Card(padding: 12) {
                HStack(alignment: .top, spacing: 0) {
                    choice(.map, "Bản đồ", "Có bản đồ và chỗ rẽ")
                    choice(.text, "Chữ", "Không có bản đồ")
                }
                .padding(.vertical, 4)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 11), GridItem(.flexible())], spacing: 11) {
                option(.mapTheme, .map, Theme.blueTile, "Nền bản đồ", settings.mapTheme.title)
                option(.signs, .limit, Theme.redTile, "Biển báo", signs)
                option(.speed, .speed, Theme.orangeTile, "Tốc độ", speed)
                option(.vibration, .vibration, Theme.roseTile, "Rung", settings.vibratesBeforeTurns ? "Trước chỗ rẽ \(settings.turnDistanceMeters) m" : "Không báo rẽ")
            }
            RowGroup {
                SwitchRow(title: "Màn hình vòng luôn sáng", detail: "Trong lúc dẫn đường, hao pin hơn", isOn: $model.bandDisplay.keepsScreenOn)
                RowLine(indent: 14)
                SwitchRow(title: "Tự mở lại app trên vòng", detail: "Khi vòng thoát về mặt đồng hồ", isOn: $model.bandDisplay.reopensApplication)
                    .disabled(!settings.keepsScreenOn)
                RowLine(indent: 14)
                SwitchRow(title: "Thời gian và quãng đường còn lại", detail: "Dòng nhỏ dưới tên đường", isOn: $model.bandDisplay.showsTrip)
            }
            Text("Thay đổi được lưu và gửi sang vòng ngay.").font(.footnote).foregroundStyle(Theme.sub).padding(.horizontal, 6)
        }
        .navigationTitle("Giao diện vòng")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var signs: String {
        guard settings.showsLimit else { return "Ẩn giới hạn" }
        return (settings.signSize == .large ? "Cỡ to" : "Cỡ vừa") + (settings.showsRoadSign ? " · viền đỏ" : " · viền xám")
    }

    private var speed: String {
        "Giới hạn \(settings.speedLimit)" + (settings.warnsOverLimit ? " · báo từ \(settings.speedLimit + settings.speedTolerance)" : " · không báo")
    }

    private func choice(_ view: BandHUD.View, _ title: String, _ detail: String) -> some View {
        var shown = settings
        shown.view = view
        let isOn = settings.view == view
        return Button { model.bandDisplay.view = view } label: {
            VStack(spacing: 9) {
                BandFaceView(face: BandFace.sample(shown), isLight: model.showsLightMap, width: 104)
                    .padding(6)
                    .overlay(Capsule().strokeBorder(isOn ? Theme.accent : .clear, lineWidth: 4))
                VStack(spacing: 1) {
                    Text(title).font(.headline).foregroundStyle(isOn ? Theme.accent : Theme.ink)
                    Text(detail).font(.footnote).foregroundStyle(Theme.sub)
                }
                .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title). \(detail)")
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : [.isButton])
        .accessibilityIdentifier("display.\(view.rawValue)")
    }

    private func option(_ page: AppRouter.Page, _ symbol: Symbol, _ color: Color, _ title: String, _ value: String) -> some View {
        NavigationLink(value: page) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 9) {
                    Tile(symbol: symbol, color: color)
                    Text(title).font(.subheadline.weight(.bold)).foregroundStyle(Theme.ink).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Image(.next).font(.footnote.weight(.semibold)).foregroundStyle(Theme.sub).accessibilityHidden(true)
                }
                Text(value).font(.footnote).foregroundStyle(Theme.sub).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension BandDisplaySettings.MapTheme {
    var title: String {
        switch self {
        case .dark: "Tối"
        case .light: "Sáng"
        case .automatic: "Theo ngày đêm"
        }
    }
}

/// The Band with the present settings, above the controls that change them.
private struct PreviewSection: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Section {
            BandFaceView(face: BandFace.sample(shown), isLight: model.showsLightMap, width: 96)
                .frame(maxWidth: .infinity)
        }
        .listRowBackground(Color.clear)
    }

    private var shown: BandDisplaySettings {
        var settings = model.bandDisplay
        settings.view = .map
        return settings
    }
}

struct MapThemePage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            PreviewSection(model: model)
            Section {
                Picker("Nền bản đồ", selection: $model.bandDisplay.mapTheme) {
                    ForEach([BandDisplaySettings.MapTheme.light, .dark, .automatic], id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline).labelsHidden()
            } footer: {
                Text("Theo ngày đêm: sáng từ 6 giờ đến 18 giờ. Bản đồ trên iPhone đổi theo cùng lúc.")
            }
        }
        .formPage("Nền bản đồ")
    }
}

struct SignsPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            PreviewSection(model: model)
            Section {
                Picker("Cỡ biển báo", selection: $model.bandDisplay.signSize) {
                    Text("Vừa").tag(BandDisplaySettings.SignSize.medium)
                    Text("To").tag(BandDisplaySettings.SignSize.large)
                }
                .pickerStyle(.segmented)
                Toggle("Hiện giới hạn tốc độ", isOn: $model.bandDisplay.showsLimit)
                Toggle("Viền đỏ như biển báo thật", isOn: $model.bandDisplay.showsRoadSign).disabled(!model.bandDisplay.showsLimit)
                Toggle("Hiện tốc độ đang chạy", isOn: $model.bandDisplay.showsSpeed)
            } footer: {
                Text("Số trên biển là mức bạn tự đặt, app chưa biết giới hạn của từng đường.")
            }
        }
        .formPage("Biển báo")
    }
}

struct SpeedPage: View {
    @ObservedObject var model: AppModel

    private var settings: BandDisplaySettings { model.bandDisplay }

    var body: some View {
        Form {
            Section {
                Stepper(value: $model.bandDisplay.speedLimit, in: BandDisplaySettings.speedLimits, step: 5) {
                    RowText(title: "Mức giới hạn tự đặt", detail: "\(settings.speedLimit) km/h")
                }
            } footer: {
                Text("App chưa biết giới hạn của từng đường nên chỉ báo theo mức bạn tự đặt. Hãy luôn theo biển báo thật.")
            }
            Section {
                Toggle("Cảnh báo vượt tốc độ", isOn: $model.bandDisplay.warnsOverLimit)
                Stepper(value: $model.bandDisplay.speedTolerance, in: BandDisplaySettings.speedTolerances) {
                    RowText(title: "Ngưỡng cảnh báo", detail: "Vượt \(settings.speedTolerance) km/h: báo từ \(settings.speedLimit + settings.speedTolerance) km/h")
                }
                .disabled(!settings.warnsOverLimit)
                Toggle("Rung khi vượt tốc độ", isOn: $model.bandDisplay.vibratesOverLimit).disabled(!settings.warnsOverLimit)
            }
            Section {
                Stepper(value: $model.bandDisplay.speedCorrection, in: BandDisplaySettings.speedCorrections) {
                    RowText(title: "Hiệu chỉnh tốc độ GPS", detail: "Cho khớp công-tơ-mét của xe, đang là "
                        + (settings.speedCorrection > 0 ? "+" : "") + "\(settings.speedCorrection) km/h")
                }
            }
        }
        .formPage("Tốc độ")
    }
}

struct VibrationPage: View {
    @ObservedObject var model: AppModel

    private var settings: BandDisplaySettings { model.bandDisplay }

    var body: some View {
        Form {
            Section {
                Toggle("Rung trước chỗ rẽ", isOn: $model.bandDisplay.vibratesBeforeTurns)
                Stepper(value: $model.bandDisplay.turnDistanceMeters, in: BandDisplaySettings.turnDistances, step: 50) {
                    RowText(title: "Khoảng cách báo rẽ", detail: "Trước chỗ rẽ \(settings.turnDistanceMeters) m")
                }
                .disabled(!settings.vibratesBeforeTurns)
                Toggle("Rung khi vượt tốc độ", isOn: $model.bandDisplay.vibratesOverLimit).disabled(!settings.warnsOverLimit)
            }
            Section {
                Button("Sắp rẽ: hai nhịp") { Task { await model.testBandVibration(.turn) } }
                Button("Vượt tốc độ: ba nhịp") { Task { await model.testBandVibration(.speed) } }
                if let message = model.vibrationTestMessage {
                    Text(message).font(.footnote).foregroundStyle(Theme.sub)
                }
            } header: {
                Text("Rung thử")
            } footer: {
                Text("Vòng phải đang kết nối và đang mở BlueBandMap.")
            }
        }
        .formPage("Rung")
    }
}
