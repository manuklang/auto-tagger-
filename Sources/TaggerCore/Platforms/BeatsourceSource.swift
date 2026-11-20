import Foundation

/// Beatsource: same Next.js structure as Beatport.
/// Note: as of late 2026 beatsource.com serves only a "Beatsource joined Beatport" notice, so live searches fail
/// with `unexpectedFormat`; the source is kept for catalogs still reachable through the old structure.
public struct BeatsourceSource: PlatformSource {
    public let id = PlatformID.beatsource
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let term = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        let url = PlatformSupport.url("https://www.beatsource.com/search/tracks", [("q", term)])
        return try Self.parseSearch(try await PlatformSupport.fetch(http, URLRequest(url: url)))
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        try BeatportFamily.parseSearch(data, platform: .beatsource, baseURL: "https://www.beatsource.com")
    }
}
