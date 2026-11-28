import AppKit
import SwiftUI
import TaggerCore
import UniformTypeIdentifiers

/// The three cover tools for the given rows; used in the toolbar menu, the context menu and the review pane.
struct CoverMenuItems: View {
    static let notAnImageMessage = "Die Datei ist kein lesbares Bild. Verwende ein JPEG- oder PNG-Bild."

    @Environment(AppSettings.self) private var settings
    @Environment(LibraryModel.self) private var library
    let targets: Set<URL>

    var body: some View {
        Button("Bild wählen …", systemImage: "photo.badge.plus") {
            Self.chooseImage(for: targets, library: library)
        }
        .disabled(disabled)
        Button("Cover entfernen", systemImage: "rectangle.slash") {
            library.removeCover(for: targets)
        }
        .disabled(disabled)
        Button("Cover neu von Plattform holen", systemImage: "arrow.down.circle") {
            library.refetchCovers(for: targets, settings: settings)
        }
        .disabled(disabled || settings.activePlatforms.isEmpty)
    }

    private var disabled: Bool { targets.isEmpty || library.isBusy }

    /// Open panel for one image; it becomes the proposed cover of every target row.
    static func chooseImage(for targets: Set<URL>, library: LibraryModel) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = targets.count == 1
            ? "Bild als Cover für die ausgewählte Datei wählen"
            : "Bild als Cover für \(targets.count) Dateien wählen"
        panel.prompt = "Als Cover verwenden"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
                do {
                    try library.setCover(imageData: data ?? Data(), for: targets)
                } catch {
                    library.coverError = notAnImageMessage
                }
            }
        }
    }
}

/// Toolbar menu "Cover" for the selected rows.
struct CoverMenu: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Menu("Cover", systemImage: "photo") {
            CoverMenuItems(targets: library.selection)
        }
        .disabled(library.selection.isEmpty || library.isBusy)
        .help(library.selection.isEmpty ? "Erst Dateien auswählen" : "Cover der ausgewählten Dateien ändern")
    }
}
