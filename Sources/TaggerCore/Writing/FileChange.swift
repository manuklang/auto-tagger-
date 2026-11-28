import Foundation

/// One file's pending tag change: `values` for exactly the `fields` to write.
/// A field in `fields` whose value is nil (or `cover == nil` with `.cover` in `fields`) is removed.
public struct FileChange: Sendable {
    public let file: URL
    public let values: TrackTags
    public let fields: Set<TagField>

    public init(file: URL, values: TrackTags, fields: Set<TagField>) {
        self.file = file
        self.values = values
        self.fields = fields
    }
}

public enum SaveStatus: Sendable, Equatable {
    /// Written, and every written field (and the cover bytes) re-read equal.
    case saved
    /// Written, but these fields re-read differently (in `TagField.allCases` order).
    case verifyFailed([TagField])
    /// Not written; the file is unchanged.
    case failed(String)
}

public struct SaveResult: Sendable, Equatable {
    public let file: URL
    public let status: SaveStatus

    public init(file: URL, status: SaveStatus) {
        self.file = file
        self.status = status
    }
}
