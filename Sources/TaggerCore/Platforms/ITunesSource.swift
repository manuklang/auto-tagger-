import Foundation

public struct ITunesSource: PlatformSource {
    public let id = PlatformID.itunes
    private let http: HTTPClient

    public init(http: HTTPClient) { self.http = http }

    public func search(_ q: TrackQuery) async throws -> [TrackCandidate] {
        let term = [PlatformSupport.searchArtist(q), PlatformSupport.searchTitle(q)].compactMap { $0 }.joined(separator: " ")
        let url = PlatformSupport.url("https://itunes.apple.com/search",
                                      [("term", term), ("entity", "song"), ("limit", "25")])
        return try Self.parseSearch(try await http.data(URLRequest(url: url)))
    }

    private struct Response: Decodable { let results: [Item] }
    private struct Item: Decodable {
        let trackId: Int?
        let trackName: String?
        let artistName: String?
        let collectionName: String?
        let trackTimeMillis: Int?
        let artworkUrl100: String?
        let releaseDate: String?
        let primaryGenreName: String?
        let trackNumber: Int?
        let trackViewUrl: String?
    }

    public static func parseSearch(_ data: Data) throws -> [TrackCandidate] {
        let resp = try PlatformSupport.decode(Response.self, from: data)
        return resp.results.compactMap { it in
            guard let trackID = it.trackId, let name = PlatformSupport.nonEmpty(it.trackName) else { return nil }
            let artists = PlatformSupport.nonEmpty(it.artistName).map { [$0] } ?? []
            var tags = TrackTags()
            tags.title = name
            tags.artist = artists.first
            tags.album = PlatformSupport.nonEmpty(it.collectionName)
            tags.genre = PlatformSupport.nonEmpty(it.primaryGenreName)
            tags.releaseDate = PlatformSupport.date(it.releaseDate)
            tags.trackNumber = it.trackNumber.map(String.init)
            tags.url = it.trackViewUrl
            let cover = it.artworkUrl100
                .map { $0.replacingOccurrences(of: "100x100", with: "1000x1000") }
                .flatMap(URL.init(string:))
            return TrackCandidate(
                platform: .itunes, id: String(trackID), tags: tags, title: name, mix: nil, artists: artists,
                duration: it.trackTimeMillis.map { TimeInterval($0) / 1000 },
                coverURL: cover, detailURL: it.trackViewUrl.flatMap(URL.init(string:)))
        }
    }
}
