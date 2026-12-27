import SwiftUI
import BlueBandMapCore

/// "Hướng dẫn kết nối": the steps in their order, each with the place where it is done.
struct HelpPage: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter

    var body: some View {
        PageScroll {
            step(1, "Lưu khóa vòng (AuthKey)", "Ghép vòng trong Mi Fitness trước, rồi nhập khóa từ thư mục Mi Fitness.",
                 isDone: model.hasSavedKey, button: "Mở khóa vòng") { router.open(.authKey) }
            step(2, "Lưu hai khóa Vietmap", "TileMap key để vẽ bản đồ, Service key để tìm địa điểm và tìm đường.",
                 isDone: model.hasTileMapKey && model.hasServiceKey, button: "Mở khóa Vietmap") { router.open(.vietmapKeys) }
            step(3, "Cài app lên vòng", "Dùng AstroBox để cài file bluebandmap-band9 .rpk, rồi đóng hẳn AstroBox và Mi Fitness.",
                 isDone: model.bandPage != nil)
            step(4, "Kết nối", "Để iPhone sát vòng, mở thẻ Đồng hồ và bấm Kết nối. Chờ tới khi thấy “Đã xác thực”.",
                 isDone: model.rpkState == .ready, button: "Mở thẻ Đồng hồ") { router.watchPath = []; router.tab = .watch }
            step(5, "Chọn điểm đến và bắt đầu", "Ở thẻ Dẫn đường, tìm điểm đến, chọn tuyến rồi bấm Bắt đầu dẫn đường.",
                 isDone: false, button: "Mở thẻ Dẫn đường") { router.tab = .navigate }
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Khi trục trặc").font(.headline).foregroundStyle(Theme.ink)
                    hint("Vòng không mở được app", "Ở thẻ Đồng hồ, bấm nút ba chấm rồi chọn Kích hoạt app trên vòng.")
                    hint("Báo “Fingerprint RPK đã thay đổi”", "Vừa cài file .rpk mới thì chọn Đặt lại vân tay app rồi kết nối lại.")
                    hint("Vòng chỉ hiện chữ, không có bản đồ", "Mở Giao diện vòng và chọn Bản đồ.")
                    hint("Màn hình vòng vẫn tắt", "Trên vòng, đặt thời gian sáng màn hình dài hơn và tắt Che ngủ. Tắt cả chế độ tiết kiệm pin vì nó ngắt Bluetooth.")
                }
            }
        }
        .navigationTitle("Hướng dẫn kết nối")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func step(
        _ number: Int, _ title: String, _ text: String, isDone: Bool, button: String? = nil, action: @escaping () -> Void = {}
    ) -> some View {
        Card {
            HStack(alignment: .top, spacing: 12) {
                Group {
                    if isDone { Image(.done).font(.system(size: 26)).foregroundStyle(Theme.greenTile) }
                    else { Text("\(number)").font(.callout.weight(.bold)).foregroundStyle(.white).frame(width: 28, height: 28).background(Theme.fill, in: Circle()) }
                }
                .frame(width: 30)
                .accessibilityLabel(isDone ? "Bước \(number), đã xong" : "Bước \(number)")
                VStack(alignment: .leading, spacing: 8) {
                    RowText(title: title, detail: text)
                    if let button {
                        Button(button, action: action).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent).frame(minHeight: 32)
                    }
                }
            }
        }
    }

    private func hint(_ title: String, _ text: String) -> some View { RowText(title: title, detail: text) }
}

/// Every turn of the route that is ridden.
struct RouteStepsView: View {
    let steps: [RouteInstruction]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(steps.enumerated()), id: \.offset) { _, step in
                    HStack(spacing: 14) {
                        ManeuverSign(maneuver: step.maneuver, exit: step.roundaboutExit, direction: step.roundaboutDirection)
                            .foregroundStyle(Theme.ink).frame(width: 30, height: 30)
                        RowText(title: GuidanceText.action(step.maneuver, roundaboutExit: step.roundaboutExit),
                                detail: GuidanceText.street(step.streetName, after: step.maneuver))
                        Spacer()
                        if let distance = RideTrip.distance(step.distanceMeters) {
                            Text(distance).font(.footnote).foregroundStyle(Theme.sub)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .navigationTitle("Các bước chỉ dẫn")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } } }
        }
    }
}
