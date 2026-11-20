import Foundation

public enum PlatformID: String, CaseIterable, Codable, Sendable {
    case beatport, beatsource, traxsource, juno, bandcamp, musicbrainz, deezer, itunes, discogs, spotify

    public var displayName: String {
        switch self {
        case .beatport: "Beatport"
        case .beatsource: "Beatsource"
        case .traxsource: "Traxsource"
        case .juno: "Juno Download"
        case .bandcamp: "Bandcamp"
        case .musicbrainz: "MusicBrainz"
        case .deezer: "Deezer"
        case .itunes: "iTunes"
        case .discogs: "Discogs"
        case .spotify: "Spotify"
        }
    }

    public var needsCredentials: Bool {
        self == .discogs || self == .spotify
    }
}
