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
        case .pending:
            Text(row.stopped ? "gestoppt" : "wartet")
                .foregroundStyle(.secondary)
        case .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("läuft")
            }
        case let .proposed(platform):
            Label {
                Text(platform.displayName)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
        case .notFound:
            Label {
                Text("nicht gefunden")
            } icon: {
                Image(systemName: "xmark.circle").foregroundStyle(.secondary)
            }
        case let .failed(message):
            Label {
                Text(message)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .help(message)
        }
    }
}
