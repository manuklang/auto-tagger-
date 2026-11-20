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

    public init(platforms: [PlatformID], fields: Set<TagField>, onlyFillEmpty: Bool = false,
                threshold: Double = 0.85, durationTolerance: TimeInterval? = nil,
                keyFormat: KeyFormat = .original, concurrency: Int = 4) {
        self.platforms = platforms; self.fields = fields; self.onlyFillEmpty = onlyFillEmpty
        self.threshold = threshold; self.durationTolerance = durationTolerance
        self.keyFormat = keyFormat; self.concurrency = concurrency
    }
}

public enum FileStatus: Sendable, Equatable {
    case pending, running, tagged(PlatformID), notFound, failed(String)
}

public struct TaggingEvent: Sendable {
    public let file: URL
    public let status: FileStatus
    /// Errors met while processing this file, per platform (e.g. "HTTP 429"). A platform error
    /// never makes the file fail; "cover: ..." entries mean the cover download failed.
    public let platformErrors: [PlatformID: String]

    public init(file: URL, status: FileStatus, platformErrors: [PlatformID: String] = [:]) {
        self.file = file; self.status = status; self.platformErrors = platformErrors
    }
}
