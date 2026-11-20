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
    /// Each source gets its own `HTTPClient` and `RateLimiter`.
    public static func make(_ id: PlatformID, credentials: Credentials) -> PlatformSource? {
        func present(_ s: String?) -> Bool { !(s ?? "").isEmpty }
        switch id {
        case .discogs where !present(credentials.discogsToken): return nil
        case .spotify where !present(credentials.spotifyClientID) || !present(credentials.spotifySecret): return nil
        default: break
        }
        func http() -> HTTPClient { HTTPClient(limiter: RateLimiter(minInterval: id.defaultMinInterval)) }
        switch id {
        case .musicbrainz: return MusicBrainzSource(http: http())
        case .deezer: return DeezerSource(http: http())
        case .itunes: return ITunesSource(http: http())
        case .discogs:
            return DiscogsSource(token: credentials.discogsToken ?? "", limiter: RateLimiter(minInterval: id.defaultMinInterval))
        case .spotify:
            return SpotifySource(clientID: credentials.spotifyClientID ?? "", secret: credentials.spotifySecret ?? "",
                                 limiter: RateLimiter(minInterval: id.defaultMinInterval))
        case .beatport: return BeatportSource(http: http())
        case .beatsource: return BeatsourceSource(http: http())
        case .traxsource: return TraxsourceSource(http: http())
        case .juno: return JunoSource(http: http())
        case .bandcamp: return BandcampSource(http: http())
        }
    }
}
