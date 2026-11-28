import Foundation

/// The only place that writes tags to music files.
///
/// `save` writes each change atomically (`AudioFile.write`), re-reads the file and compares every written field
/// (`VerifyRules`; the cover byte for byte). Before writing, it snapshots the file's current values of exactly
/// those fields, so `undoLast` can put them back (fields that were empty are removed again). One undo level,
/// in memory only. Files are processed one after another, in the given order.
public actor TagWriter {
    public typealias ReadBack = @Sendable (URL) throws -> TrackTags

    private let readBack: ReadBack
    /// What each written file held before the last save, in save order.
    private var undoSnapshot: [FileChange] = []

    /// `readBack` re-reads a file for verification; replaceable only to test the verification itself.
    public init(readBack: @escaping ReadBack = TagWriter.readFromDisk) {
        self.readBack = readBack
    }

    public var canUndo: Bool { !undoSnapshot.isEmpty }

    public func save(_ changes: [FileChange]) -> [SaveResult] {
        var results: [SaveResult] = []
        var snapshot: [FileChange] = []
        for change in changes {
            let change = Self.trimmed(change)
            guard !change.fields.isEmpty else {
                results.append(SaveResult(file: change.file, status: .saved))
                continue
            }
            do {
                let previous = try Self.currentValues(of: change)
                try AudioFile(url: change.file).write(change.values, fields: change.fields)
                snapshot.append(previous)
            } catch {
                results.append(SaveResult(file: change.file, status: .failed(Self.message(for: error))))
                continue
            }
            results.append(SaveResult(file: change.file, status: verify(change)))
        }
        if !snapshot.isEmpty { undoSnapshot = snapshot }
        return results
    }

    public func undoLast() -> [SaveResult] {
        let snapshot = undoSnapshot
        undoSnapshot = []
        // Newest first, so a file that appears twice in one save ends at its state before the first write.
        var results: [SaveResult] = []
        for previous in snapshot.reversed() {
            do {
                try AudioFile(url: previous.file).write(previous.values, fields: previous.fields)
                results.append(SaveResult(file: previous.file, status: verify(previous)))
            } catch {
                results.append(SaveResult(file: previous.file, status: .failed(Self.message(for: error))))
            }
        }
        return results.reversed()
    }

    /// Re-reads the file and lists every written field that differs, in `TagField.allCases` order.
    private func verify(_ change: FileChange) -> SaveStatus {
        let written = TagField.allCases.filter { change.fields.contains($0) }
        guard let back = try? readBack(change.file) else { return .verifyFailed(written) }
        let mismatches = written.filter { field in
            field == .cover
                ? change.values.cover != back.cover
                : !VerifyRules.equal(field, written: change.values[text: field], readBack: back[text: field])
        }
        return mismatches.isEmpty ? .saved : .verifyFailed(mismatches)
    }

    /// The file's values right now for exactly `change.fields` (the cover: front cover only).
    private static func currentValues(of change: FileChange) throws -> FileChange {
        let audio = try AudioFile(url: change.file)
        let current = try audio.readTags()
        var values = TrackTags()
        for field in change.fields where field != .cover {
            values[text: field] = current[text: field]
        }
        if change.fields.contains(.cover) { values.cover = try audio.frontCover() }
        return FileChange(file: change.file, values: values, fields: change.fields)
    }

    /// Trims every text value; a value that is empty after trimming means "remove the field".
    private static func trimmed(_ change: FileChange) -> FileChange {
        var values = change.values
        for field in TagField.allCases where field != .cover {
            let t = values[text: field]?.trimmingCharacters(in: .whitespacesAndNewlines)
            values[text: field] = (t?.isEmpty ?? true) ? nil : t
        }
        return FileChange(file: change.file, values: values, fields: change.fields)
    }

    /// Text fields as read, the cover as the front cover only (what `.cover` writes replace or remove).
    public static let readFromDisk: ReadBack = { url in
        let audio = try AudioFile(url: url)
        var tags = try audio.readTags()
        tags.cover = try audio.frontCover()
        return tags
    }

    private static func message(for error: Error) -> String {
        switch error {
        case AudioFileError.cannotOpen: "Datei kann nicht geöffnet werden"
        case AudioFileError.cannotSave: "Datei kann nicht gespeichert werden (schreibgeschützt?)"
        default: error.localizedDescription
        }
    }
}
