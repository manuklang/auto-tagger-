import Foundation

/// What the engine found for one file: nothing is written until the user saves.
public struct TagProposal: Sendable, Equatable {
    public let file: URL
    /// Sanitized values the platform returned (cover only if it decoded as an image).
    public let found: TrackTags
    /// The fields that would change the file; never empty in an emitted proposal.
    public let fields: Set<TagField>
    public let platform: PlatformID?

    public init(file: URL, found: TrackTags, fields: Set<TagField>, platform: PlatformID?) {
        self.file = file; self.found = found; self.fields = fields; self.platform = platform
    }
}
