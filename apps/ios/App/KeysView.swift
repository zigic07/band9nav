import SwiftUI
import UniformTypeIdentifiers

/// The two keys of the map provider.
struct VietmapKeysPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                KeyRows(hint: "Nhập TileMap key", text: $model.tileMapKeyInput, isSaved: model.hasTileMapKey,
                        save: { model.saveVietmapKey(.tileMap) }, delete: { model.deleteVietmapKey(.tileMap) })
            } header: {
                Text("TileMap key")
            } footer: {
                Text("Để vẽ bản đồ trên iPhone và trên vòng.")
            }
            Section {
                KeyRows(hint: "Nhập Service/API key", text: $model.serviceKeyInput, isSaved: model.hasServiceKey,
                        save: { model.saveVietmapKey(.service) }, delete: { model.deleteVietmapKey(.service) })
            } header: {
                Text("Service/API key")
            } footer: {
                Text("Để tìm địa điểm và tìm đường. Hai khóa khác nhau, lấy ở trang tài khoản Vietmap Maps API. Khóa chỉ lưu trong Keychain của iPhone này.")
            }
            KeyError(model: model)
        }
        .formPage("Khóa bản đồ Vietmap")
    }
}

/// The key of the Band.
struct AuthKeyPage: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Form {
            Section {
                KeyRows(hint: "32 ký tự hex", text: $model.authKeyInput, isSaved: model.hasSavedKey,
                        save: { model.saveKey() }, delete: { model.deleteKey() })
            } footer: {
                Text("Không có khóa này thì vòng không cho kết nối. Khóa chỉ lưu trong Keychain của iPhone này.")
            }
            Section {
                MiFitnessImportButton(model: model)
                ForEach(model.importedKeyCandidates) { candidate in
                    Button(candidate.label) { model.useImportedKey(candidate) }
                }
                if let message = model.keyImportMessage {
                    Text(message).font(.footnote).foregroundStyle(Theme.sub)
                }
            } header: {
                Text("Lấy khóa từ Mi Fitness")
            } footer: {
                Text("Ghép vòng trong Mi Fitness trước, rồi chọn: Tệp → Trên iPhone → Mi Fitness.")
            }
            KeyError(model: model)
        }
        .formPage("Khóa vòng (AuthKey)")
    }
}

private struct KeyRows: View {
    let hint: String
    @Binding var text: String
    let isSaved: Bool
    let save: () -> Void
    let delete: () -> Void
    @State private var asksToDelete = false

    var body: some View {
        SecureField(hint, text: $text)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
        // Without the style a tap anywhere in the row would press both buttons.
        HStack {
            Button("Lưu", action: save).disabled(text.isEmpty)
            Spacer()
            Button("Xóa", role: .destructive) { asksToDelete = true }.disabled(!isSaved)
        }
        .buttonStyle(.borderless)
        .confirmationDialog("Xóa khóa đã lưu?", isPresented: $asksToDelete, titleVisibility: .visible) {
            Button("Xóa khóa", role: .destructive, action: delete)
            Button("Thôi", role: .cancel) {}
        }
        if isSaved {
            Label("Đã lưu trong Keychain", systemImage: Symbol.done.rawValue).font(.subheadline).foregroundStyle(Theme.green)
        }
    }
}

private struct KeyError: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if let message = model.errorMessage {
            Section { Text(message).font(.subheadline).foregroundStyle(Theme.red) }
        }
    }
}

/// On a view of its own, because the root already holds the dialog that saves files.
private struct MiFitnessImportButton: View {
    @ObservedObject var model: AppModel
    @State private var isPresented = false

    var body: some View {
        Button("Nhập từ thư mục Mi Fitness") { isPresented = true }
            .fileImporter(isPresented: $isPresented, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let url = urls.first { model.importMiFitnessKeys(from: url) }
            }
    }
}
