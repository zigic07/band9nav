import Foundation
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// What is open. It lives above the tabs, because a page that is left loses its own state, and because
/// a message on one tab may have to lead to another one.
@MainActor
final class AppRouter: ObservableObject {
    enum Tab: String, CaseIterable {
        case watch, navigate, settings

        var title: String {
            switch self {
            case .watch: "Đồng hồ"
            case .navigate: "Dẫn đường"
            case .settings: "Cài đặt"
            }
        }

        var symbol: Symbol {
            switch self {
            case .watch: .watch
            case .navigate: .navigate
            case .settings: .settings
            }
        }
    }

    enum Page: Hashable {
        case display, mapTheme, signs, speed, vibration, vehicle, vietmapKeys, authKey, help, bandInfo, tools, about
    }

    enum Sheet: String, Identifiable {
        case bandPicker, placeSearch, steps
        var id: String { rawValue }
    }

    /// What ends a ride or cannot be undone is asked first.
    struct Question {
        let title: String
        let text: String
        let button: String
        let action: @MainActor () -> Void
    }

    @Published var tab = Tab.watch
    @Published var watchPath: [Page] = []
    @Published var settingsPath: [Page] = []
    @Published var sheet: Sheet?
    @Published var question: Question?

    // Saving a file. The dialog belongs to the root: it can come up long after the page was left.
    @Published var exportedFile: ExportedFile?
    @Published var isExportPresented = false
    @Published var exportError: String?
    @Published var isPreparingTrace = false

    /// A tap in the bar. On the tab that is open already it leads back to its first page.
    func choose(_ next: Tab) {
        if next == tab {
            watchPath = []
            settingsPath = []
        }
        tab = next
    }

    /// Opens a page of the settings, from wherever the owner is.
    func open(_ page: Page) {
        sheet = nil
        settingsPath = [page]
        tab = .settings
    }

    func ask(_ title: String, _ text: String, button: String, action: @escaping @MainActor () -> Void) {
        question = Question(title: title, text: text, button: button, action: action)
    }

    func save(_ file: ExportedFile) {
        exportError = nil
        exportedFile = file
        isExportPresented = true
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

extension UTType {
    static let performanceTrace = UTType(filenameExtension: "jsonl", conformingTo: .plainText) ?? .plainText
}

struct ExportedFile: FileDocument {
    static let readableContentTypes: [UTType] = [.plainText, .performanceTrace]
    let data: Data
    let contentType: UTType
    let name: String

    static func debugLog(_ text: String) -> ExportedFile {
        ExportedFile(data: Data(text.utf8), contentType: .plainText, name: "BlueBandMap-navigation-debug.txt")
    }

    static func trace(_ data: Data) -> ExportedFile {
        ExportedFile(data: data, contentType: .performanceTrace, name: "navigation.jsonl")
    }

    private init(data: Data, contentType: UTType, name: String) {
        self.data = data
        self.contentType = contentType
        self.name = name
    }

    init(configuration: ReadConfiguration) throws {
        self.init(
            data: configuration.file.regularFileContents ?? Data(),
            contentType: configuration.contentType,
            name: configuration.file.filename ?? "export"
        )
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}
