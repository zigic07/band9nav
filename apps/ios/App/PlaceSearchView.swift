import Foundation
import SwiftUI
import BlueBandMapCore

// Band 9 fork: pick the destination by name or address instead of typing coordinates.
// Suggestions come from Vietmap Autocomplete v4; the chosen one is resolved by Place v4.
struct PlaceSearchView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    /// A draft: half of a number is not a destination.
    @State private var coordinates = ""
    @State private var coordinatesAreWrong = false

    var body: some View {
        NavigationStack {
            List {
                if let message = model.placeSearchMessage {
                    Section {
                        Text(message).font(.callout).foregroundStyle(.secondary)
                        if message.contains("API key") { Button("Mở khóa Vietmap") { router.open(.vietmapKeys) } }
                    }
                }
                Section {
                    ForEach(model.placeSuggestions) { suggestion in
                        Button {
                            Task { if await model.selectPlace(suggestion) { showRoutes() } }
                        } label: {
                            suggestionRow(suggestion)
                        }
                        .buttonStyle(.plain)
                        .disabled(model.resolvingPlaceID != nil)
                    }
                    if model.placeSuggestions.isEmpty, model.placeSearchMessage == nil {
                        Text(model.isSearchingPlaces ? "Đang tìm…" : "Gõ ít nhất 2 ký tự, ví dụ “chợ Bến Thành” hoặc “197 Trần Phú”.")
                            .foregroundStyle(.secondary)
                    }
                } footer: {
                    Text("Kết quả từ Vietmap, ưu tiên nơi gần bạn khi đã có GPS. Chạm một kết quả để đặt làm điểm đến.")
                }
                Section {
                    TextField("Ví dụ 10.7725, 106.6980", text: $coordinates)
                        .keyboardType(.numbersAndPunctuation)
                        .accessibilityIdentifier("destination.coordinates")
                    Button("Đặt làm điểm đến") {
                        coordinatesAreWrong = !model.setDestination(coordinates: coordinates)
                        if !coordinatesAreWrong { showRoutes() }
                    }
                    .disabled(coordinates.isEmpty)
                    if coordinatesAreWrong { Text("Tọa độ không hợp lệ.").font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Nhập tọa độ")
                } footer: {
                    Text("Vĩ độ trước, kinh độ sau, như khi sao chép từ một app bản đồ khác.")
                }
            }
            .navigationTitle("Tìm điểm đến")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $model.placeQuery,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Tên địa điểm hoặc địa chỉ"
            )
            .autocorrectionDisabled()
            .onChange(of: model.placeQuery) { _, _ in model.placeQueryChanged() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Đóng") { dismiss() }
                }
            }
            .onAppear { model.placeSearchActive(true) }
            .onDisappear { model.placeSearchActive(false) }
        }
    }

    private func showRoutes() {
        dismiss()
        router.tab = .navigate
        model.findRoutes()
    }

    private func suggestionRow(_ suggestion: PlaceSuggestion) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(suggestion.name.isEmpty ? suggestion.display : suggestion.name)
                if !suggestion.address.isEmpty {
                    Text(suggestion.address).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.resolvingPlaceID == suggestion.id {
                ProgressView()
            } else if let meters = suggestion.distanceMeters {
                Text(placeDistanceText(meters)).font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
    }
}

/// "850 m" below one kilometre, otherwise "2,5 km".
func placeDistanceText(_ meters: Double) -> String {
    guard meters.isFinite, meters >= 0 else { return "" }
    if meters < 1_000 { return "\(Int(meters.rounded())) m" }
    return String(format: "%.1f km", locale: Locale(identifier: "vi_VN"), meters / 1_000)
}
