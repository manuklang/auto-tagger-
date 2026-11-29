import ImageIO
import SwiftUI
import TaggerCore

/// Review pane (inspector, content layer: no glass). One selected row: every proposed field as
/// "old → new" with a tick and an editable value, plus the cover. Several rows: a summary and the cover tools.
struct ChangesPane: View {
    @Environment(LibraryModel.self) private var library

    var body: some View {
        let ids = library.selection
        if ids.count == 1, let id = ids.first, let row = library.row(id) {
            RowChanges(row: row)
                .task(id: id) { await library.loadOriginal(id) }
        } else if ids.count > 1 {
            MultiSelection(ids: ids)
        } else {
            ContentUnavailableView("Keine Datei ausgewählt", systemImage: "music.note.list",
                                   description: Text("Wähle eine Datei aus, um ihre Änderungen zu prüfen."))
        }
    }
}

private struct RowChanges: View {
    @Environment(LibraryModel.self) private var library
    let row: FileRow

    var body: some View {
        Form {
            Section {
                LabeledContent("Datei", value: row.fileName)
                if !row.hasPending {
                    Text(row.pending == nil ? "Keine offenen Änderungen." : "Kein Feld ist zum Speichern angehakt.")
                        .foregroundStyle(.secondary)
                }
            }
            if let p = row.pending, !textFields(p).isEmpty {
                Section("Felder") {
                    ForEach(textFields(p), id: \.self) { field in
                        FieldRow(field: field,
                                 oldValue: p.original[text: field],
                                 newValue: p.values[text: field],
                                 isIncluded: p.fields.contains(field),
                                 setIncluded: { on in
                                     library.editPending(row.id) { on ? $0.include(field) : $0.exclude(field) }
                                 },
                                 setText: { text in library.editText(row.id, field, text) })
                    }
                }
            }
            Section("Cover") {
                coverPreview
                HStack {
                    Button("Bild wählen …") { CoverMenuItems.chooseImage(for: [row.id], library: library) }
                    Button("Entfernen") { library.removeCover(for: [row.id]) }
                        .disabled(effectiveCover == nil)
                }
            }
        }
        .formStyle(.grouped)
        .disabled(library.isBusy)
    }

    private func textFields(_ p: PendingChange) -> [TagField] {
        TagField.allCases.filter { $0 != .cover && (row.reviewFields.contains($0) || p.fields.contains($0)) }
    }

    /// The cover a save would leave on the file: the pending value only while the cover is ticked.
    private var effectiveCover: Data? {
        guard let p = row.pending else { return row.original?.cover }
        return p.fields.contains(.cover) ? p.values.cover : p.original.cover
    }

    @ViewBuilder
    private var coverPreview: some View {
        let p = row.pending
        let old = p?.original.cover ?? row.original?.cover
        let showsNew = p.map { $0.fields.contains(.cover) || row.reviewFields.contains(.cover) } ?? false
        HStack(spacing: 12) {
            CoverThumbnail(data: old, caption: "Alt", missing: row.original == nil && p == nil ? "…" : "kein Cover")
            if showsNew, let p {
                Image(systemName: "arrow.right")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                CoverThumbnail(data: p.values.cover, caption: "Neu", missing: "wird entfernt")
            }
        }
        if showsNew, let p {
            Toggle("Cover übernehmen", isOn: Binding {
                p.fields.contains(.cover)
            } set: { on in
                library.editPending(row.id) { on ? $0.include(.cover) : $0.exclude(.cover) }
            })
            .toggleStyle(.checkbox)
        }
    }
}

private struct MultiSelection: View {
    @Environment(LibraryModel.self) private var library
    let ids: Set<URL>

    var body: some View {
        let pending = library.rows.reduce(0) { $0 + (ids.contains($1.id) && $1.hasPending ? 1 : 0) }
        Form {
            Section {
                Text("\(ids.count) Dateien ausgewählt").font(.headline)
                Text(pending == 0 ? "Keine offenen Änderungen" : "\(pending) mit offenen Änderungen")
                    .foregroundStyle(.secondary)
            }
            Section("Cover für alle ausgewählten Dateien") {
                CoverMenuItems(targets: ids)
                    .buttonStyle(.link)
            }
        }
        .formStyle(.grouped)
    }
}

/// 64 pt cover preview; the thumbnail is decoded off the main actor.
private struct CoverThumbnail: View {
    let data: Data?
    let caption: String
    let missing: String
    @ViewState private var image: CGImage?

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let image {
                    Image(decorative: image, scale: 2)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text(data == nil ? missing : "…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
            }
            .frame(width: 64, height: 64)
            .background(.quaternary, in: .rect(cornerRadius: 6))
            .clipShape(.rect(cornerRadius: 6))
            Text(caption).font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(caption): \(data == nil ? missing : "Cover")")
        .task(id: data) {
            image = nil
            guard let data else { return }
            image = await Task.detached(priority: .userInitiated) { Self.thumbnail(data) }.value
        }
    }

    nonisolated private static func thumbnail(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: 128,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
