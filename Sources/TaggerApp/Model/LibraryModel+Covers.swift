import Foundation
import TaggerCore

/// Cover tools: they only create pending changes; "Speichern" writes them.
extension LibraryModel {
    /// Proposes the image as the cover of every given row. Throws `PendingChangeError.notAnImage` if the
    /// data does not decode as an image; large images are taken unchanged (no re-encoding).
    func setCover(imageData: Data, for ids: Set<URL>) throws {
        guard !isBusy, !ids.isEmpty else { return }
        let cover = try PendingChange.cover(from: imageData)
        editCovers(ids) { $0.setCover(cover); return nil }
    }

    /// Proposes "no cover" (the front cover is deleted on save) for every given row.
    func removeCover(for ids: Set<URL>) {
        guard !isBusy, !ids.isEmpty else { return }
        editCovers(ids) { p in
            let effective = p.fields.contains(.cover) ? p.values.cover : p.original.cover
            guard effective != nil else { return "kein Front-Cover vorhanden" }
            p.setCover(nil)
            return nil
        }
    }

    /// Runs the engine for the cover only, without the size rule, and merges each hit into the row's
    /// pending change (other pending fields stay as they are).
    func refetchCovers(for ids: Set<URL>, settings: AppSettings) {
        guard !isBusy else { return }
        var options = settings.runOptions
        options.fields = [.cover]
        options.onlyFillEmpty = false
        options.ignoreCoverSizeRule = true
        let files = rows.filter { ids.contains($0.id) }.map(\.id)
        run(files: files, options: options, credentials: settings.credentials, kind: .cover)
    }

    /// Reads a row's tags and front cover (off the main actor) if they were not read yet, e.g. to show the
    /// current cover in the review pane.
    func loadOriginal(_ id: URL) async {
        guard let row = row(id), row.original == nil, row.pending == nil else { return }
        guard let tags = await Self.readFromDisk(id) else { return }
        mutateRow(id) { if $0.original == nil, $0.pending == nil { $0.setOriginal(tags) } }
    }

    /// Engine result of a cover run with `.proposed` status.
    func applyCover(_ event: TaggingEvent, original: TrackTags?) {
        mutateRow(event.file) { row in
            guard let proposal = event.proposal, proposal.fields.contains(.cover),
                  let tags = original ?? row.original else {
                restoreAfterCoverMiss(&row, alreadyCurrent: event.coverAlreadyCurrent)
                counts.notFound += 1
                return
            }
            counts.found += 1
            if let before = statusBeforeRun[row.id] { row.status = before }
            if row.pending == nil { row.setOriginal(tags) }
            row.notePendingStart()
            var p = row.pending ?? PendingChange(original: tags)
            if row.pending == nil { p.platform = proposal.platform }
            p.setCover(proposal.found.cover)
            row.userEdited.remove(.cover) // a fetched cover is a platform value
            row.pending = p
            row.refreshStatusFromPending()
        }
    }

    /// No cover for this row: it keeps its status and shows a short hint.
    func restoreAfterCoverMiss(_ row: inout FileRow, alreadyCurrent: Bool = false) {
        if let before = statusBeforeRun[row.id] { row.status = before }
        row.note = alreadyCurrent ? "Cover ist schon aktuell" : "kein Cover gefunden"
    }

    /// Applies `edit` to each row's pending change, creating an empty one first where needed. Rows whose
    /// tags were not read yet are read off the main actor first.
    private func editCovers(_ ids: Set<URL>, _ edit: @escaping (inout PendingChange) -> String?) {
        clearNotes()
        let missing = rows.filter { ids.contains($0.id) && $0.original == nil && $0.pending == nil }.map(\.id)
        guard !missing.isEmpty else {
            applyCoverEdit(ids, edit)
            return
        }
        isAdding = true // blocks the other actions while the tags are read
        Task {
            let loaded = await Task.detached(priority: .userInitiated) {
                missing.reduce(into: [URL: TrackTags]()) { out, url in out[url] = try? TagWriter.readFromDisk(url) }
            }.value
            for (url, tags) in loaded { mutateRow(url) { $0.setOriginal(tags) } }
            isAdding = false
            applyCoverEdit(ids, edit)
        }
    }

    /// `edit` returns a note instead of changing anything when the tool does not apply to the row.
    private func applyCoverEdit(_ ids: Set<URL>, _ edit: (inout PendingChange) -> String?) {
        defer { if rows.contains(where: { ids.contains($0.id) && $0.note != nil }) { scheduleNoteClearing() } }
        for id in ids {
            mutateRow(id) { row in
                guard var p = row.pending ?? row.original.map(PendingChange.init(original:)) else {
                    row.note = "Datei nicht lesbar"
                    return
                }
                if let note = edit(&p) {
                    row.note = note
                    return
                }
                row.notePendingStart()
                row.pending = p
                row.userEdited.insert(.cover)
                row.refreshStatusFromPending()
            }
        }
    }
}
