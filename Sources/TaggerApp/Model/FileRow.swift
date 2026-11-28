import Foundation
import TaggerCore

enum RowStatus: Equatable, Sendable {
    case waiting
    case running
    /// A platform match with `changes` pending fields.
    case proposed(PlatformID, changes: Int)
    /// A platform match whose values already equal the file (or every proposed field was unticked).
    case noChanges(PlatformID)
    case notFound
    case saved
    case verifyFailed([TagField])
    case failed(String)
    case stopped
    /// Pending changes that came from the cover tools only (no platform proposal).
    case edited(changes: Int)
}

struct FileRow: Identifiable, Sendable {
    let id: URL
    var fileName: String
    var artist: String
    var title: String
    var status: RowStatus
    /// Reviewed-but-unsaved edits; `nil` when nothing was proposed or edited.
    var pending: PendingChange?
    /// The file's tags (front cover only) as last read from disk; loaded on demand, `nil` until then.
    var original: TrackTags?
    /// Short hint shown next to the status (e.g. "kein Cover gefunden"); cleared by the next action.
    var note: String?
    /// The status before cover tools turned the row into `.edited`, restored when those edits are undone.
    var statusBeforeEdit: RowStatus?

    /// Reads artist and title only (off the main actor; covers are loaded on demand to keep memory low).
    init(url: URL) {
        id = url
        fileName = url.lastPathComponent
        let tags = (try? AudioFile(url: url).readTags()) ?? TrackTags()
        artist = tags.artist ?? ""
        title = tags.title ?? ""
        status = .waiting
    }

    var pendingCount: Int { pending?.fields.count ?? 0 }
    var hasPending: Bool { pendingCount > 0 }

    /// Sets `original` and shows what is now stored on disk.
    mutating func setOriginal(_ tags: TrackTags) {
        original = tags
        artist = tags.artist ?? ""
        title = tags.title ?? ""
    }

    /// Derives the status from the pending change after it was created or edited.
    mutating func refreshStatusFromPending() {
        guard let p = pending else { return }
        let n = p.fields.count
        if let platform = p.platform {
            status = n > 0 ? .proposed(platform, changes: n) : .noChanges(platform)
        } else if n > 0 {
            if case .edited = status {} else { statusBeforeEdit = status }
            status = .edited(changes: n)
        } else {
            // Cover-tool edits taken back completely: nothing is pending any more.
            pending = nil
            if case .edited = status { status = statusBeforeEdit ?? .waiting }
            statusBeforeEdit = nil
        }
    }
}
