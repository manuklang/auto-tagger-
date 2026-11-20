import Foundation

public struct Credentials: Codable, Sendable {
    public var discogsToken: String?
    public var spotifyClientID: String?
    public var spotifySecret: String?

    public init(discogsToken: String? = nil, spotifyClientID: String? = nil, spotifySecret: String? = nil) {
        self.discogsToken = discogsToken; self.spotifyClientID = spotifyClientID; self.spotifySecret = spotifySecret
    }
}

public enum PlatformRegistry {
    /// Returns nil if the platform needs credentials that are missing, or has no source yet.
    public static func make(_ id: PlatformID, credentials: Credentials) -> PlatformSource? {
        func present(_ s: String?) -> Bool { !(s ?? "").isEmpty }
        switch id {
        case .discogs where !present(credentials.discogsToken): return nil
        case .spotify where !present(credentials.spotifyClientID) || !present(credentials.spotifySecret): return nil
        default: break
        }
        // Sources are added per platform in later tasks.
        return nil
    }
}
