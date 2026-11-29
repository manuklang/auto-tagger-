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
    /// Fields the review pane lists for this row: every field that was pending at some point since the
    /// proposal, so a row does not vanish while its value is typed back to the original.
    var reviewFields: Set<TagField> = []
    /// The status the row had before its pending change existed; "Änderungen verwerfen" (or unticking every
    /// cover-tool edit) shows it again.
    var statusBeforePending: RowStatus?
    /// Fields the user changed by hand (typed values, cover tools). Only these survive a re-tag; platform
    /// values (proposals, "Cover neu von Plattform holen") are not listed.
    var userEdited: Set<TagField> = []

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

    /// Remembers the current (or given) status as the one before the pending change, if none exists yet.
    mutating func notePendingStart(before: RowStatus? = nil) {
        if pending == nil { statusBeforePending = before ?? status }
    }

    /// Drops the pending change and shows the status from before it existed.
    mutating func dropPending() {
        guard pending != nil else { return }
        pending = nil
        reviewFields = []
        userEdited = []
        status = statusBeforePending ?? .waiting
        statusBeforePending = nil
    }

    /// Derives the status from the pending change after it was created or edited.
    mutating func refreshStatusFromPending() {
        guard let p = pending else { reviewFields = []; return }
        reviewFields.formUnion(p.fields)
        let n = p.fields.count
        if let platform = p.platform {
            status = n > 0 ? .proposed(platform, changes: n) : .noChanges(platform)
        } else if n > 0 {
            status = .edited(changes: n)
        } else if p.values == p.original {
            // Cover-tool edits taken back completely: there is nothing left to tick again.
            dropPending()
        } else {
            // Cover-tool edits unticked: the row shows its earlier status again.
            status = statusBeforePending ?? .waiting
        }
    }
}
