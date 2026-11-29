import Foundation
import Observation
import SwiftUI
import TaggerCore

/// The file list and everything that happens to it: tagging runs produce pending changes, which only
/// `save` writes (through the one shared `TagWriter`); `undo` takes the last save back.
@Observable @MainActor
final class LibraryModel {
    enum RunKind { case tag, cover }

    var rows: [FileRow] = []
    var selection: Set<URL> = []
    var isRunning = false
    var isSaving = false
    var isAdding = false
    var canUndo = false
    /// What the current (or last) engine run does: tag all selected fields, or fetch covers only.
    var runKind: RunKind = .tag
    /// Files in the current (or last) run; 0 when nothing ran yet.
    var runTotal = 0
    var counts: (done: Int, found: Int, notFound: Int, failed: Int) = (0, 0, 0, 0)
    /// Whether the floating progress bar is shown (while running or saving, and afterwards until the next action).
    var showsProgress = false
    /// Result of the last save or undo, shown in the progress area instead of the run summary.
    var writeSummary: WriteSummary?
    /// Message for the "image can't be used" alert of the cover tools.
    var coverError: String?
    /// Last error per platform from the most recent run ("blocked" = bot protection).
    var platformErrors: [PlatformID: String] = [:]

    @ObservationIgnored let writer = TagWriter()
    @ObservationIgnored var runTask: Task<Void, Never>?
    @ObservationIgnored var index: [URL: Int] = [:]
    /// Status of each run target before the run started (restored for rows a cancelled run never reached).
    @ObservationIgnored var statusBeforeRun: [URL: RowStatus] = [:]
    /// The pending changes of the last save that reached the disk, given back to the rows on undo.
    @ObservationIgnored var lastSaved: [URL: SavedPending] = [:]
    /// Bumped on every row mutation; lets the quit confirmation notice changes made after it was given.
    @ObservationIgnored private(set) var revision = 0

    /// Rows with at least one pending field.
    var pendingCount: Int { rows.reduce(0) { $0 + ($1.hasPending ? 1 : 0) } }
    var selectedPendingCount: Int { rows.reduce(0) { $0 + ($1.hasPending && selection.contains($1.id) ? 1 : 0) } }
    /// Taggen, Speichern, Rückgängig and the cover tools are disabled while this is true.
    var isBusy: Bool { isRunning || isSaving || isAdding }

    func row(_ id: URL) -> FileRow? { index[id].map { rows[$0] } }

    func mutateRow(_ id: URL, _ body: (inout FileRow) -> Void) {
        guard let i = index[id] else { return }
        revision &+= 1
        body(&rows[i])
    }

    // MARK: - Files

    /// Adds audio files from files and folders (recursive). Tags are read off the main thread.
    func add(_ urls: [URL]) {
        guard !isBusy, !urls.isEmpty else { return }
        isAdding = true
        hideProgress()
        let known = Set(index.keys)
        Task {
            let newRows = await Task.detached(priority: .userInitiated) { () -> [FileRow] in
                let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
                defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
                return FileScanner.audioFiles(in: urls).filter { !known.contains($0) }.map(FileRow.init(url:))
            }.value
            for row in newRows where index[row.id] == nil {
                index[row.id] = rows.count
                rows.append(row)
            }
            isAdding = false
        }
    }

    /// Removes every row; pending changes are dropped (the UI asks first). The undo of the last save stays.
    func clear() {
        guard !isBusy else { return }
        rows = []
        index = [:]
        selection = []
        runTotal = 0
        counts = (0, 0, 0, 0)
        platformErrors = [:]
        hideProgress()
    }

    /// Drops the pending changes of these rows.
    func discard(rows ids: Set<URL>) {
        guard !isBusy else { return }
        for id in ids {
            mutateRow(id) { $0.dropPending() }
        }
    }

    /// Edits one row's pending change (review pane) and keeps the status in step.
    func editPending(_ id: URL, _ body: (inout PendingChange) -> Void) {
        guard !isBusy else { return }
        mutateRow(id) { row in
            guard var p = row.pending else { return }
            body(&p)
            row.pending = p
            row.refreshStatusFromPending()
        }
    }

    /// A text value typed in the review pane: the field counts as the user's own from now on.
    func editText(_ id: URL, _ field: TagField, _ text: String) {
        guard !isBusy else { return }
        mutateRow(id) { row in
            guard var p = row.pending else { return }
            // The TextField setter also fires without a change (commit, focus) and sends "" for nil.
            guard !VerifyRules.equal(field, written: text, readBack: p.values[text: field]) else { return }
            p.setText(field, text)
            row.pending = p
            row.userEdited.insert(field)
            row.refreshStatusFromPending()
        }
    }

    func hideProgress() {
        writeSummary = nil
        withAnimation(.smooth) { showsProgress = false }
    }

    // MARK: - Helpers

    func clearNotes() {
        for i in rows.indices where rows[i].note != nil { rows[i].note = nil }
    }

    func scheduleNoteClearing() {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard let self, !self.isRunning else { return }
            self.clearNotes()
        }
    }

    /// Text fields as read and the front cover, read off the main actor; `nil` if the file can't be read.
    nonisolated static func readFromDisk(_ url: URL) async -> TrackTags? {
        await Task.detached(priority: .userInitiated) { try? TagWriter.readFromDisk(url) }.value
    }

    /// Cover download for the engine: plain request, 20 s timeout, generic User-Agent.
    nonisolated static let loadCover: @Sendable (URL) async throws -> Data = { url in
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.setValue("AutoTagger/1.0", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
