import CoreTransferable
import SwiftUI
import TaggerCore
import UniformTypeIdentifiers

/// The file list (content layer: plain table, no glass). Multi-selection drives the review pane and the
/// cover tools; an image dropped on a row becomes the proposed cover of the selection (or of that row).
struct FileTable: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        @Bindable var library = library
        Table(of: FileRow.self, selection: $library.selection) {
            TableColumn("Datei", value: \.fileName)
                .width(min: 160, ideal: 260)
            TableColumn("Artist", value: \.artist)
                .width(min: 100, ideal: 170)
            TableColumn("Titel", value: \.title)
                .width(min: 120, ideal: 210)
            TableColumn("Änderungen") { row in
                Text(row.hasPending ? "\(row.pendingCount)" : "–")
                    .monospacedDigit()
                    .foregroundStyle(row.hasPending ? .primary : .secondary)
            }
            .width(min: 70, ideal: 90)
            TableColumn("Status") { row in
                StatusCell(row: row)
            }
            .width(min: 150, ideal: 210)
        } rows: {
            ForEach(library.rows) { row in
                TableRow(row)
                    .dropDestination(for: DroppedImage.self) { images in
                        drop(images, on: row.id)
                    }
            }
        }
        .contextMenu(forSelectionType: URL.self) { ids in
            if !ids.isEmpty {
                contextMenu(for: ids)
            }
        }
    }

    @ViewBuilder
    private func contextMenu(for ids: Set<URL>) -> some View {
        let pending = library.rows.contains { ids.contains($0.id) && $0.hasPending }
        Button(ids.count == 1 ? "Speichern" : "Auswahl speichern") {
            library.selection = ids
            library.save(onlySelection: true)
        }
        .disabled(library.isBusy || !pending)
        Button("Änderungen verwerfen") {
            library.discard(rows: ids)
        }
        .disabled(library.isBusy || !library.rows.contains { ids.contains($0.id) && $0.pending != nil })
        Divider()
        CoverMenuItems(targets: ids)
    }

    /// Cover for the whole selection when dropped on a selected row, otherwise for that row only.
    private func drop(_ images: [DroppedImage], on id: URL) {
        guard let image = images.first, !library.isBusy else { return }
        let targets = library.selection.contains(id) ? library.selection : [id]
        do {
            try library.setCover(imageData: image.data, for: targets)
        } catch {
            library.coverError = CoverMenuItems.notAnImageMessage
        }
    }
}

/// An image dragged in from Finder (file) or from another app (image data).
struct DroppedImage: Transferable {
    let data: Data

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            DroppedImage(data: try Data(contentsOf: received.file))
        }
        DataRepresentation(importedContentType: .image) { data in
            DroppedImage(data: data)
        }
    }
}

private struct StatusCell: View {
    let row: FileRow

    var body: some View {
        HStack(spacing: 6) {
            label
            if let note = row.note {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(note)
            }
        }
    }

    @ViewBuilder
    private var label: some View {
        switch row.status {
        case .waiting:
            Text("wartet").foregroundStyle(.secondary)
        case .stopped:
            Text("gestoppt").foregroundStyle(.secondary)
        case .running:
            ProgressView().controlSize(.small)
            Text("läuft")
        case let .proposed(platform, changes):
            Text(Self.proposal(changes))
                .help("Vorschlag von \(platform.displayName)")
        case let .edited(changes):
            Text(Self.proposal(changes))
                .help("Mit den Cover-Werkzeugen geändert")
        case let .noChanges(platform):
            Text("keine Änderung")
                .foregroundStyle(.secondary)
                .help("Treffer bei \(platform.displayName); die Datei hat schon diese Werte")
        case .notFound:
            Text("nicht gefunden").foregroundStyle(.secondary)
        case .saved:
            Text("gespeichert ✓").foregroundStyle(.green)
        case let .verifyFailed(fields):
            let names = fields.map(\.germanName).joined(separator: ", ")
            Text("Prüfung fehlgeschlagen: \(names)")
                .foregroundStyle(.red)
                .help("Diese Felder stehen nach dem Schreiben anders in der Datei: \(names)")
        case let .failed(message):
            Text("Fehler: \(message)")
                .foregroundStyle(.red)
                .help(message)
        }
    }

    private static func proposal(_ changes: Int) -> String {
        changes == 1 ? "Vorschlag (1 Änderung)" : "Vorschlag (\(changes) Änderungen)"
    }
}
