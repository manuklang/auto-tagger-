import Foundation

/// The only place that writes tags to music files.
///
/// `save` writes each change atomically (`AudioFile.write`), re-reads the file and compares every written field
/// (`VerifyRules`; the cover byte for byte). Before writing, it snapshots the file's current values of exactly
/// those fields, so `undoLast` can put them back (fields that were empty are removed again). One undo level,
/// in memory only. Files are processed one after another, in the given order.
public actor TagWriter {
    public typealias ReadBack = @Sendable (URL) throws -> TrackTags
    public typealias ReadValues = @Sendable (URL, TagField) throws -> [String]

    /// What one written file held before the last save: every value of each written text field
    /// ([] = the field was empty) and the front cover.
    private struct Snapshot {
        let file: URL
        let fields: Set<TagField>
        let lists: [TagField: [String]]
        let cover: Data?
    }

    private let readBack: ReadBack
    private let readValues: ReadValues
    /// What each written file held before the last save, in save order.
    private var undoSnapshot: [Snapshot] = []

    /// `readBack` re-reads a file to verify a save, `readValues` re-reads full value lists to verify an undo;
    /// both are replaceable only to test the verification itself.
    public init(readBack: @escaping ReadBack = TagWriter.readFromDisk,
                readValues: @escaping ReadValues = TagWriter.readValuesFromDisk) {
        self.readBack = readBack
        self.readValues = readValues
    }

    public var canUndo: Bool { !undoSnapshot.isEmpty }

    public func save(_ changes: [FileChange]) -> [SaveResult] {
        var results: [SaveResult] = []
        var snapshot: [Snapshot] = []
        for change in changes {
            let change = Self.normalized(change)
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
        var failed: [Snapshot] = []
        for previous in snapshot.reversed() {
            do {
                try AudioFile(url: previous.file).write(lists: previous.lists, cover: previous.cover, fields: previous.fields)
                results.append(SaveResult(file: previous.file, status: verifyUndo(previous)))
            } catch {
                // Not restored: keep its snapshot, so the next undo retries exactly this file.
                failed.append(previous)
                results.append(SaveResult(file: previous.file, status: .failed(Self.message(for: error))))
            }
        }
        undoSnapshot = failed.reversed() // original save order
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

    /// Undo verification: each restored text field must re-read as the same list (same length, same order,
    /// each element equal under `VerifyRules`); the cover byte for byte.
    private func verifyUndo(_ previous: Snapshot) -> SaveStatus {
        let written = TagField.allCases.filter { previous.fields.contains($0) }
        let mismatches = written.filter { field in
            if field == .cover {
                guard let back = try? readBack(previous.file) else { return true }
                return previous.cover != back.cover
            }
            let expected = previous.lists[field] ?? []
            guard let actual = try? readValues(previous.file, field), actual.count == expected.count else { return true }
            return zip(expected, actual).contains { !VerifyRules.equal(field, written: $0, readBack: $1) }
        }
        return mismatches.isEmpty ? .saved : .verifyFailed(mismatches)
    }

    /// The file's values right now for exactly `change.fields`: full value lists, the front cover only.
    private static func currentValues(of change: FileChange) throws -> Snapshot {
        let audio = try AudioFile(url: change.file)
        var lists: [TagField: [String]] = [:]
        for field in change.fields where field != .cover {
            lists[field] = try audio.readValues(field)
        }
        let cover = change.fields.contains(.cover) ? try audio.frontCover() : nil
        return Snapshot(file: change.file, fields: change.fields, lists: lists, cover: cover)
    }

    private static let mp4Extensions: Set<String> = ["m4a", "mp4", "aac"]

    /// Trims every text value; a value that is empty after trimming means "remove the field".
    /// MP4 stores BPM as an integer atom, so there a numeric BPM is rounded half up ("124.5" → "125").
    private static func normalized(_ change: FileChange) -> FileChange {
        var values = change.values
        for field in TagField.allCases where field != .cover {
            let t = values[text: field]?.trimmingCharacters(in: .whitespacesAndNewlines)
            values[text: field] = (t?.isEmpty ?? true) ? nil : t
        }
        if mp4Extensions.contains(change.file.pathExtension.lowercased()),
           let bpm = values.bpm, let v = Double(bpm), v.isFinite, v > 0, v < Double(Int.max) {
            values.bpm = String(Int(v.rounded(.toNearestOrAwayFromZero)))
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

    public static let readValuesFromDisk: ReadValues = { url, field in
        try AudioFile(url: url).readValues(field)
    }

    private static func message(for error: Error) -> String {
        switch error {
        case AudioFileError.cannotOpen: "Datei kann nicht geöffnet werden"
        case AudioFileError.cannotSave: "Datei kann nicht gespeichert werden (schreibgeschützt?)"
        default: error.localizedDescription
        }
    }
}
