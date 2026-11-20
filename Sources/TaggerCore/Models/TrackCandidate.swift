import Foundation

public struct TrackQuery: Sendable, Equatable {
    public var artist: String?
    public var title: String
    public var duration: TimeInterval?

    public init(artist: String?, title: String, duration: TimeInterval?) {
        self.artist = artist; self.title = title; self.duration = duration
    }
}

public struct TrackCandidate: Sendable {
    public var platform: PlatformID
    public var id: String
    public var tags: TrackTags
    /// Plain track name as delivered by the platform.
    public var title: String
    /// Mix name as delivered by the platform (may be nil).
    public var mix: String?
    public var artists: [String]
    public var duration: TimeInterval?
    public var coverURL: URL?
    public var detailURL: URL?

    public init(platform: PlatformID, id: String, tags: TrackTags, title: String, mix: String?,
                artists: [String], duration: TimeInterval?, coverURL: URL?, detailURL: URL?) {
        self.platform = platform; self.id = id; self.tags = tags; self.title = title; self.mix = mix
        self.artists = artists; self.duration = duration; self.coverURL = coverURL; self.detailURL = detailURL
    }
}
