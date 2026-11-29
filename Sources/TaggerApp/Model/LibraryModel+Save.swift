import Foundation
import SwiftUI
import TaggerCore

/// Counts of the last save or undo, for the progress area.
struct WriteSummary: Equatable {
    var isUndo: Bool
    var saved = 0
    var verifyFailed = 0
    var failed = 0

    var text: String {
        var parts = [isUndo ? "\(saved) zurückgenommen" : "\(saved) gespeichert"]
        if verifyFailed > 0 { parts.append("\(verifyFailed) Prüfung fehlgeschlagen") }
        if failed > 0 { parts.append("\(failed) Fehler") }
        return parts.joined(separator: " · ")
    }
}

/// What a row looked like in review when the last save wrote it; undo gives it back.
struct SavedPending {
    var pending: PendingChange
    var reviewFields: Set<TagField>
    var statusBeforePending: RowStatus?
    var userEdited: Set<TagField>
}

extension LibraryModel {
    /// Text of the "Ungespeicherte Änderungen" alerts, e.g. `losing: "Beim Beenden"`.
    static func unsavedMessage(files: Int, losing: String) -> String {
        let files = files == 1 ? "1 Datei" : "\(files) Dateien"
        return "Es gibt Änderungen an \(files), die noch nicht gespeichert sind. \(losing) gehen sie verloren."
    }

    /// Writes the pending changes of every row (or only the selected rows) through `TagWriter`, then
    /// re-reads each written file so the table shows what is really stored.
    func save(onlySelection: Bool) {
        guard !isBusy else { return }
        let targets = rows.filter { $0.hasPending && (!onlySelection || selection.contains($0.id)) }
        guard !targets.isEmpty else { return }
        let pendings = Dictionary(uniqueKeysWithValues: targets.map {
            ($0.id, SavedPending(pending: $0.pending!, reviewFields: $0.reviewFields,
                                 statusBeforePending: $0.statusBeforePending, userEdited: $0.userEdited))
        })
        let changes = targets.map { $0.pending!.fileChange(for: $0.id) }

        beginWrite()
        Task {
            let results = await writer.save(changes)
            let reloaded = await Self.reload(results)
            var summary = WriteSummary(isUndo: false)
            var written: [URL: SavedPending] = [:]
            for result in results {
                switch result.status {
                case .saved: summary.saved += 1
                case .verifyFailed: summary.verifyFailed += 1
                case .failed: summary.failed += 1
                }
                if case .failed = result.status {} else { written[result.file] = pendings[result.file] }
                mutateRow(result.file) { row in
                    switch result.status {
                    case .saved:
                        // Written and verified: what is on disk now is the new original; nothing is pending.
                        row.pending = nil
                        row.reviewFields = []
                        row.userEdited = []
                        row.statusBeforePending = nil
                        if let tags = reloaded[result.file] { row.setOriginal(tags) } else { row.original = nil }
                        row.status = .saved
                    case let .verifyFailed(fields):
                        // Written, but some fields read back differently: those stay pending, re-based on
                        // what the file holds now, so they can be fixed and saved again.
                        if let tags = reloaded[result.file], let saved = pendings[result.file] {
                            row.setOriginal(tags)
                            row.pending = Self.rebase(saved.pending, onto: tags)
                            // Only the fields still pending stay the user's own.
                            row.userEdited = saved.userEdited.intersection(row.pending?.fields ?? [])
                        } else {
                            row.original = nil
                        }
                        row.statusBeforePending = .verifyFailed(fields)
                        row.status = .verifyFailed(fields)
                    case let .failed(message):
                        // Not written: the pending change stays for another try.
                        row.status = .failed(message)
                    }
                }
            }
            // TagWriter keeps its previous undo snapshot when nothing reached the disk; mirror that.
            if !written.isEmpty { lastSaved = written }
            await endWrite(summary)
        }
    }

    /// Writes back what the last save replaced; the rows get their pending changes again.
    func undo() {
        guard !isBusy, canUndo else { return }
        let restored = lastSaved
        beginWrite()
        Task {
            let results = await writer.undoLast()
            let reloaded = await Self.reload(results)
            // Files whose restore failed stay undoable (the writer kept their snapshots); the rest is done.
            lastSaved = restored.filter { entry in
                results.contains { r in
                    if r.file == entry.key, case .failed = r.status { return true }
                    return false
                }
            }
            var summary = WriteSummary(isUndo: true)
            for result in results {
                switch result.status {
                case .saved: summary.saved += 1
                case .verifyFailed: summary.verifyFailed += 1
                case .failed: summary.failed += 1
                }
                mutateRow(result.file) { row in
                    if case let .failed(message) = result.status {
                        row.status = .failed(message) // the file still holds the saved values
                        return
                    }
                    guard let tags = reloaded[result.file] else {
                        row.original = nil
                        row.status = .failed("Datei nicht lesbar")
                        return
                    }
                    row.setOriginal(tags)
                    if let saved = restored[result.file] {
                        // Keep what the review pane listed then (unticked fields included) and since.
                        row.reviewFields = saved.reviewFields.union(row.reviewFields)
                        let currentFields = row.pending?.fields ?? []
                        row.pending = Self.restore(saved.pending, onto: tags, keeping: row.pending)
                        row.statusBeforePending = saved.statusBeforePending
                        // Edits made since the save win over the saved ones for the fields they cover.
                        row.userEdited = saved.userEdited.subtracting(currentFields).union(row.userEdited)
                            .intersection(row.pending?.fields ?? [])
                        row.refreshStatusFromPending()
                    } else {
                        row.status = .waiting
                    }
                    if case let .verifyFailed(fields) = result.status { row.status = .verifyFailed(fields) }
                }
            }
            await endWrite(summary)
        }
    }

    private func beginWrite() {
        clearNotes()
        writeSummary = nil
        isSaving = true
        withAnimation(.smooth) { showsProgress = true }
    }

    private func endWrite(_ summary: WriteSummary) async {
        canUndo = await writer.canUndo
        writeSummary = summary
        isSaving = false
    }

    /// The saved pending change, re-based on what the file holds after undo; edits made to the row since
    /// the save (e.g. a cover tool) are laid on top.
    static func restore(_ old: PendingChange, onto tags: TrackTags, keeping current: PendingChange?) -> PendingChange {
        var p = rebase(old, onto: tags)
        if let current {
            if p.platform == nil { p.platform = current.platform }
            for field in TagField.allCases where current.fields.contains(field) {
                if field == .cover {
                    p.setCover(current.values.cover)
                } else {
                    p.setText(field, current.values[text: field])
                }
            }
        }
        return p
    }

    /// The pending change re-based on `tags`: its ticked fields are re-applied, so only those that differ
    /// from `tags` stay pending; unticked fields keep their remembered values (and stay unticked).
    private static func rebase(_ old: PendingChange, onto tags: TrackTags) -> PendingChange {
        var p = PendingChange(original: tags)
        p.platform = old.platform
        p.values = old.values
        for field in TagField.allCases where old.fields.contains(field) {
            if field == .cover { p.setCover(old.values.cover) } else { p.setText(field, old.values[text: field]) }
        }
        return p
    }

    /// Re-reads every file that may have changed (off the main actor).
    private static func reload(_ results: [SaveResult]) async -> [URL: TrackTags] {
        let files = results.compactMap { r -> URL? in if case .failed = r.status { nil } else { r.file } }
        return await Task.detached(priority: .userInitiated) {
            var out: [URL: TrackTags] = [:]
            for file in files { out[file] = try? TagWriter.readFromDisk(file) }
            return out
        }.value
    }
}
