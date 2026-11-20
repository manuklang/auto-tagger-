import Foundation
import Observation
import SwiftUI
import TaggerCore

struct FileRow: Identifiable, Sendable {
    let id: URL
    var fileName: String
    var artist: String
    var title: String
    var status: FileStatus
    /// The row was in flight when the user pressed "Stopp" (status is back to `.pending`).
    var stopped = false

    init(url: URL) {
        id = url
        fileName = url.lastPathComponent
        let tags = (try? AudioFile(url: url).readTags()) ?? TrackTags()
        artist = tags.artist ?? ""
        title = tags.title ?? ""
        status = .pending
    }

    /// Re-reads artist and title from disk (after tagging or stopping).
    mutating func reloadTags() {
        let tags = (try? AudioFile(url: id).readTags()) ?? TrackTags()
        artist = tags.artist ?? ""
        title = tags.title ?? ""
    }
}

@Observable @MainActor
final class LibraryModel {
    var rows: [FileRow] = []
    var isRunning = false
    var isAdding = false
    /// Files in the current (or last) run; 0 when nothing ran yet.
    var runTotal = 0
    var counts: (done: Int, found: Int, notFound: Int, failed: Int) = (0, 0, 0, 0)
    /// Whether the floating progress bar is shown (running, or shortly after finishing).
    var showsProgress = false
    /// Last error per platform from the most recent run ("blocked" = bot protection).
    var platformErrors: [PlatformID: String] = [:]

    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var hideTask: Task<Void, Never>?
    @ObservationIgnored private var index: [URL: Int] = [:]

    // MARK: - Files

    /// Adds audio files from files and folders (recursive). Tags are read off the main thread.
    func add(_ urls: [URL]) {
        guard !isRunning, !urls.isEmpty else { return }
        isAdding = true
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

    func clear() {
        guard !isRunning else { return }
        rows = []
        index = [:]
        runTotal = 0
        counts = (0, 0, 0, 0)
        platformErrors = [:]
        withAnimation { showsProgress = false }
    }

    // MARK: - Run

    func start(settings: AppSettings) {
        guard !isRunning, !rows.isEmpty else { return }
        let options = settings.runOptions
        // Build every source once per run: each one owns its own rate limiter.
        let sources = options.platforms.compactMap { PlatformRegistry.make($0, credentials: settings.credentials) }
        guard !sources.isEmpty else { return }

        // Files already tagged in this session are skipped; if all are tagged, tag everything again.
        var targets = rows.indices.filter { if case .tagged = rows[$0].status { false } else { true } }
        if targets.isEmpty { targets = Array(rows.indices) }
        for i in targets {
            rows[i].status = .pending
            rows[i].stopped = false
        }
        let files = targets.map { rows[$0].id }

        hideTask?.cancel()
        runTotal = files.count
        counts = (0, 0, 0, 0)
        platformErrors = [:]
        isRunning = true
        withAnimation(.smooth) { showsProgress = true }

        let engine = TaggingEngine(sources: sources, options: options, coverLoader: Self.loadCover)
        runTask = Task { [weak self] in
            for await event in engine.run(files: files) {
                self?.apply(event)
            }
            self?.finish(cancelled: Task.isCancelled)
        }
    }

    func stop() {
        runTask?.cancel()
    }

    private func apply(_ event: TaggingEvent) {
        for (id, message) in event.platformErrors where platformErrors[id] != "blocked" {
            platformErrors[id] = message.contains("blocked") ? "blocked" : message
        }
        guard let i = index[event.file] else { return }
        rows[i].status = event.status
        switch event.status {
        case .pending, .running:
            return
        case .tagged:
            counts.found += 1
            rows[i].reloadTags()
        case .notFound:
            counts.notFound += 1
        case .failed:
            counts.failed += 1
        }
        counts.done += 1
    }

    private func finish(cancelled: Bool) {
        if cancelled {
            // Files in flight emit nothing after cancellation: mark them as stopped and untouched.
            for i in rows.indices where rows[i].status == .running {
                rows[i].status = .pending
                rows[i].stopped = true
                rows[i].reloadTags()
            }
        }
        isRunning = false
        runTask = nil
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.smooth) { self?.showsProgress = false }
        }
    }

    // MARK: - Cover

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
