import Foundation
import SwiftUI
import TaggerCore

/// Tagging runs: the engine only proposes; each proposal becomes the row's pending change.
extension LibraryModel {
    /// Rows a "Taggen" click would tag: the selection if there is one; otherwise rows that were not
    /// tagged yet (or failed/stopped), never rows with pending changes.
    var tagTargets: [URL] {
        if !selection.isEmpty { return rows.filter { selection.contains($0.id) }.map(\.id) }
        let untagged = rows.filter { row in
            guard !row.hasPending else { return false }
            switch row.status {
            case .waiting, .notFound, .failed, .stopped: return true
            default: return false
            }
        }
        if !untagged.isEmpty { return untagged.map(\.id) }
        // Everything was tagged: tag again, still leaving rows with pending changes alone.
        return rows.filter { !$0.hasPending }.map(\.id)
    }

    func start(settings: AppSettings) {
        guard !isBusy else { return }
        run(files: tagTargets, options: settings.runOptions, credentials: settings.credentials, kind: .tag)
    }

    func stop() {
        runTask?.cancel()
    }

    func run(files: [URL], options: TaggingOptions, credentials: Credentials, kind: RunKind) {
        guard !isBusy, !files.isEmpty else { return }
        // Build every source once per run: each one owns its own rate limiter.
        let sources = options.platforms.compactMap { PlatformRegistry.make($0, credentials: credentials) }
        guard !sources.isEmpty else { return }

        clearNotes()
        statusBeforeRun = [:]
        for id in files {
            mutateRow(id) { row in
                statusBeforeRun[row.id] = row.status
                if kind == .tag { row.status = .waiting }
            }
        }
        runKind = kind
        runTotal = files.count
        counts = (0, 0, 0, 0)
        platformErrors = [:]
        writeSummary = nil
        isRunning = true
        withAnimation(.smooth) { showsProgress = true }

        let engine = TaggingEngine(sources: sources, options: options, coverLoader: Self.loadCover)
        runTask = Task { [weak self] in
            for await event in engine.run(files: files) {
                // The proposal is based on the file as it is now; keep that as the row's original.
                let original = event.proposal == nil ? nil : await Self.readFromDisk(event.file)
                self?.apply(event, original: original)
            }
            self?.finish(cancelled: Task.isCancelled)
        }
    }

    private func apply(_ event: TaggingEvent, original: TrackTags?) {
        for (id, message) in event.platformErrors where platformErrors[id] != "blocked" {
            platformErrors[id] = message.contains("blocked") ? "blocked" : message
        }
        guard index[event.file] != nil else { return }
        switch event.status {
        case .pending:
            return
        case .running:
            mutateRow(event.file) { $0.status = .running }
            return
        case let .proposed(platform):
            switch runKind {
            case .tag: applyProposal(event, platform: platform, original: original)
            case .cover: applyCover(event, original: original)
            }
        case .notFound:
            counts.notFound += 1
            mutateRow(event.file) { row in
                if runKind == .tag { row.status = .notFound } else { restoreAfterCoverMiss(&row) }
            }
        case let .failed(message):
            counts.failed += 1
            mutateRow(event.file) { row in
                if runKind == .tag { row.status = .failed(message) } else { restoreAfterCoverMiss(&row) }
            }
        }
        counts.done += 1
    }

    private func applyProposal(_ event: TaggingEvent, platform: PlatformID, original: TrackTags?) {
        counts.found += 1
        mutateRow(event.file) { row in
            guard let proposal = event.proposal else {
                // A match without news: of an existing change only the user's own edits remain.
                if let old = row.pending,
                   let kept = PendingChange.rebuild(old: old, userEdited: row.userEdited,
                                                    original: original ?? old.original, proposal: nil) {
                    if let original { row.setOriginal(original) }
                    row.pending = kept
                    row.userEdited.formIntersection(kept.fields)
                    row.reviewFields = []
                    row.note = "keine weitere Änderung gefunden"
                    row.refreshStatusFromPending()
                    return
                }
                row.pending = nil
                row.reviewFields = []
                row.userEdited = []
                row.statusBeforePending = nil
                row.status = .noChanges(platform)
                return
            }
            guard let original else {
                row.status = .failed("Datei nicht lesbar")
                return
            }
            row.setOriginal(original)
            row.notePendingStart(before: statusBeforeRun[row.id])
            // The new proposal replaces the old change; only what the user edited by hand is laid back on top.
            let kept = row.userEdited.intersection(row.pending?.fields ?? [])
            row.pending = PendingChange.rebuild(old: row.pending, userEdited: row.userEdited, original: original,
                                                proposal: proposal)
            row.userEdited = kept.intersection(row.pending?.fields ?? [])
            row.reviewFields = []
            row.refreshStatusFromPending()
        }
    }

    private func finish(cancelled: Bool) {
        if cancelled {
            for i in rows.indices {
                guard let before = statusBeforeRun[rows[i].id] else { continue }
                switch rows[i].status {
                case .running:
                    // In flight when stopped: untouched. A tag run marks it stopped; a cover run restores it.
                    rows[i].status = runKind == .tag ? .stopped : before
                case .waiting where runKind == .tag:
                    rows[i].status = before // never started
                default:
                    break
                }
            }
        }
        statusBeforeRun = [:]
        isRunning = false
        runTask = nil
        if runKind == .cover { scheduleNoteClearing() }
    }
}
