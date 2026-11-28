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
    /// Last error per platform from the most recent run ("blocked" = bot protection).
    var platformErrors: [PlatformID: String] = [:]

    @ObservationIgnored let writer = TagWriter()
    @ObservationIgnored var runTask: Task<Void, Never>?
    @ObservationIgnored var index: [URL: Int] = [:]
    /// Status of each run target before the run started (restored for rows a cancelled run never reached).
    @ObservationIgnored var statusBeforeRun: [URL: RowStatus] = [:]
    /// The pending changes of the last save that reached the disk, given back to the rows on undo.
    @ObservationIgnored var lastSavedPending: [URL: PendingChange] = [:]

    /// Rows with at least one pending field.
    var pendingCount: Int { rows.reduce(0) { $0 + ($1.hasPending ? 1 : 0) } }
    var selectedPendingCount: Int { rows.reduce(0) { $0 + ($1.hasPending && selection.contains($1.id) ? 1 : 0) } }
    /// Taggen, Speichern, Rückgängig and the cover tools are disabled while this is true.
    var isBusy: Bool { isRunning || isSaving || isAdding }

    func row(_ id: URL) -> FileRow? { index[id].map { rows[$0] } }

    func mutateRow(_ id: URL, _ body: (inout FileRow) -> Void) {
        guard let i = index[id] else { return }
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
            mutateRow(id) { row in
                guard let p = row.pending else { return }
                row.pending = nil
                if let platform = p.platform {
                    row.status = .noChanges(platform)
                } else if case .edited = row.status {
                    row.status = row.statusBeforeEdit ?? .waiting
                }
                row.statusBeforeEdit = nil
            }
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

    func hideProgress() {
        writeSummary = nil
        withAnimation(.smooth) { showsProgress = false }
    }

    // MARK: - Run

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
            row.statusBeforeEdit = nil
            guard let proposal = event.proposal else {
                row.pending = nil
                row.status = .noChanges(platform)
                return
            }
            guard let original else {
                row.status = .failed("Datei nicht lesbar")
                return
            }
            row.setOriginal(original)
            row.pending = PendingChange(original: original, proposal: proposal)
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

    // MARK: - Helpers

    func clearNotes() {
        for i in rows.indices where rows[i].note != nil { rows[i].note = nil }
    }

    private func scheduleNoteClearing() {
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
