import SwiftUI
import TaggerCore

/// The file list (content layer: plain table, no glass).
struct FileTable: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        Table(library.rows) {
            TableColumn("Datei", value: \.fileName)
                .width(min: 160, ideal: 260)
            TableColumn("Artist", value: \.artist)
                .width(min: 100, ideal: 180)
            TableColumn("Titel", value: \.title)
                .width(min: 120, ideal: 220)
            TableColumn("Status") { row in
                StatusCell(row: row)
            }
            .width(min: 130, ideal: 170)
        }
    }
}

private struct StatusCell: View {
    let row: FileRow

    var body: some View {
        switch row.status {
        case .waiting:
            Text("wartet").foregroundStyle(.secondary)
        case .stopped:
            Text("gestoppt").foregroundStyle(.secondary)
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("läuft")
            }
        case let .proposed(platform, changes):
            Text("Vorschlag (\(changes) Änderungen)").help(platform.displayName)
        case let .edited(changes):
            Text("Vorschlag (\(changes) Änderungen)")
        case let .noChanges(platform):
            Text("keine Änderung").foregroundStyle(.secondary).help(platform.displayName)
        case .notFound:
            Text("nicht gefunden").foregroundStyle(.secondary)
        case .saved:
            Text("gespeichert ✓").foregroundStyle(.green)
        case let .verifyFailed(fields):
            Text("Prüfung fehlgeschlagen").foregroundStyle(.red)
                .help(fields.map(\.germanName).joined(separator: ", "))
        case let .failed(message):
            Text("Fehler: \(message)").foregroundStyle(.red).help(message)
        }
    }
}
