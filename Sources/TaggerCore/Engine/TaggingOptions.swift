import Foundation

public struct TaggingOptions: Codable, Sendable {
    /// Priority order, enabled platforms only.
    public var platforms: [PlatformID]
    public var fields: Set<TagField>
    public var onlyFillEmpty: Bool
    public var threshold: Double
    public var durationTolerance: TimeInterval?
    public var keyFormat: KeyFormat
    public var concurrency: Int
    /// Runtime-only (never persisted): propose a decodable new cover even if it is not larger than the existing one.
    public var ignoreCoverSizeRule: Bool = false

    private enum CodingKeys: String, CodingKey {
        case platforms, fields, onlyFillEmpty, threshold, durationTolerance, keyFormat, concurrency
    }

    public init(platforms: [PlatformID], fields: Set<TagField>, onlyFillEmpty: Bool = false,
                threshold: Double = 0.85, durationTolerance: TimeInterval? = nil,
                keyFormat: KeyFormat = .original, concurrency: Int = 4,
                ignoreCoverSizeRule: Bool = false) {
        self.platforms = platforms; self.fields = fields; self.onlyFillEmpty = onlyFillEmpty
        self.threshold = threshold; self.durationTolerance = durationTolerance
        self.keyFormat = keyFormat; self.concurrency = concurrency
        self.ignoreCoverSizeRule = ignoreCoverSizeRule
    }
}

public enum FileStatus: Sendable, Equatable {
    case pending, running, proposed(PlatformID), notFound, failed(String)
}

public struct TaggingEvent: Sendable {
    public let file: URL
    public let status: FileStatus
    /// Errors met while processing this file, per platform (e.g. "HTTP 429"). A platform error
    /// never makes the file fail; "cover: ..." entries mean the cover download failed.
    public let platformErrors: [PlatformID: String]
    /// Non-nil exactly when `status` is `.proposed` and at least one field would change.
    public let proposal: TagProposal?
    /// The platform's cover was downloaded and is byte-identical to the file's current cover.
    public let coverAlreadyCurrent: Bool

    public init(file: URL, status: FileStatus, platformErrors: [PlatformID: String] = [:],
                proposal: TagProposal? = nil, coverAlreadyCurrent: Bool = false) {
        self.file = file; self.status = status; self.platformErrors = platformErrors; self.proposal = proposal
        self.coverAlreadyCurrent = coverAlreadyCurrent
    }
}
